import Foundation

/// Smart Audio Engine 2.0 policy layer.
///
/// The player and the line resolver stay in charge of their own
/// work; this type only decides how hard to try before giving
/// up: which quality to fall back to, how deep to buffer, when
/// a stall becomes a recovery, and which line has earned the
/// first try lately. Every decision is a pure function of its
/// inputs (plus the persisted line-health table) so the policy
/// is unit-testable without a player or a network.
enum SmartAudioEngine {
    /// Quality ladder from the picked tier down. The picked
    /// tier is a ceiling: the engine never asks above it, and
    /// a lower tier that plays always beats a higher tier that
    /// does not.
    static func qualityLadder(from picked: Quality) -> [Quality] {
        guard let start = Quality.allCases.firstIndex(of: picked)
        else { return [picked] }
        return Array(Quality.allCases[start...])
    }

    /// Fallback ladder with duplicate requests removed: the
    /// master / Hi-Res / lossless tiers ask the lines for the
    /// same stream, so re-running the whole resolve at each of
    /// them only repeats the same failing requests. One
    /// lossless-group attempt, then 320k, then 128k.
    static func fallbackLadder(from picked: Quality) -> [Quality] {
        switch picked {
        case .master, .hires, .lossless:
            return [picked, .high, .standard]
        case .high:
            return [.high, .standard]
        case .standard:
            return [.standard]
        }
    }

    /// The tier to use on recovery attempt `attempt` (1-based).
    /// Attempt one keeps the picked tier (the address may just
    /// be stale); later attempts step down so a stream that
    /// cannot sustain lossless still plays.
    static func recoveryQuality(picked: Quality, attempt: Int) -> Quality {
        // Attempt one keeps the picked tier (the address may
        // just be stale); the second recovery jumps straight
        // to 320k — stepping master -> Hi-Res -> lossless
        // re-asks for the same stream three times while the
        // song sits silent — and the third drops to 128k.
        let ladder = fallbackLadder(from: picked)
        let step = max(attempt - 1, 0)
        return ladder[min(step, ladder.count - 1)]
    }

    /// Forward buffer target in seconds. Lossless tiers get a
    /// deeper buffer because their byte rate is several times
    /// the lossy tiers; each recovery deepens it a little.
    /// Capped so the buffer itself cannot invite a background
    /// kill.
    static func bufferSeconds(quality: Quality, recoveryAttempts: Int) -> Double {
        let base: Double
        switch quality {
        case .master, .hires: base = 10
        case .lossless: base = 8
        case .high: base = 6
        case .standard: base = 4
        }
        return min(base + Double(max(recoveryAttempts, 0)) * 2, 16)
    }

    /// Stall policy: nudge early, recover before the listener
    /// gives up, and recover sooner once a song has already
    /// proven flaky.
    static func stallThresholds(recoveryAttempts: Int)
        -> (nudge: TimeInterval, recover: TimeInterval) {
        recoveryAttempts > 0 ? (2, 6) : (2.5, 8)
    }

    /// How far ahead of the seam the next song is worth
    /// resolving. Lossless staging moves tens of megabytes, so
    /// it starts earlier; a thin current buffer always wins
    /// over prefetch traffic.
    static func prefetchLeadSeconds(quality: Quality) -> Double {
        switch quality {
        case .master, .hires, .lossless: return 90
        case .high, .standard: return 60
        }
    }

    static func shouldPrefetch(
        remainingSeconds: Double,
        bufferedAheadSeconds: Double,
        quality: Quality
    ) -> Bool {
        remainingSeconds > 0
            && remainingSeconds <= prefetchLeadSeconds(quality: quality)
            && bufferedAheadSeconds >= 12
    }

    /// Per-line loudness trim, applied on top of user volume.
    /// Lines master at slightly different levels; without the
    /// trim every switch jumps.
    static func loudnessGain(platform: Platform) -> Float {
        switch platform {
        case .netease: return 0.92
        case .qq: return 1.0
        case .kugou: return 0.95
        case .qishui: return 0.90
        case .bodian, .kuwo, .migu: return 0.95
        case .spotify, .youtube, .local: return 1.0
        }
    }
}

/// Persisted line-health table: an exponentially weighted
/// success rate and latency per line, so a line that has been
/// failing lately stops winning the first try, and recovers
/// its place as soon as it works again. Scores decay toward
/// neutral with age so yesterday's outage does not blacklist
/// a line forever.
final class LineHealthStore: @unchecked Sendable {
    static let shared = LineHealthStore()

    struct Entry: Codable {
        var successRate: Double = 0.5
        var latencyMS: Double = 1500
        var samples: Int = 0
        var updatedAt: TimeInterval = 0
    }

    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private let defaultsKey = "smartAudioLineHealthV2"

    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let decoded = try? JSONDecoder().decode(
               [String: Entry].self, from: data) {
            entries = decoded
        }
    }

    func record(line: String, success: Bool, latencyMS: Double?) {
        lock.lock()
        defer { lock.unlock() }
        var entry = entries[line] ?? Entry()
        let alpha = entry.samples < 5 ? 0.4 : 0.2
        entry.successRate += alpha * ((success ? 1 : 0) - entry.successRate)
        if success, let latencyMS, latencyMS > 0 {
            entry.latencyMS += alpha * (latencyMS - entry.latencyMS)
        }
        entry.samples += 1
        entry.updatedAt = Date().timeIntervalSince1970
        entries[line] = entry
        if let data = try? JSONEncoder().encode(entries) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }

    /// Higher is healthier. Unknown lines score neutral so a
    /// new line still gets tried; stale scores drift back to
    /// neutral over a day.
    func score(line: String) -> Double {
        lock.lock()
        defer { lock.unlock() }
        guard let entry = entries[line], entry.samples > 0 else { return 0.5 }
        let ageHours = max(
            (Date().timeIntervalSince1970 - entry.updatedAt) / 3600, 0)
        let freshness = pow(0.5, ageHours / 24)
        let latencyPenalty = min(entry.latencyMS / 10000, 0.3)
        let raw = entry.successRate - latencyPenalty
        return 0.5 + (raw - 0.5) * freshness
    }

    /// Stable sort by health, keeping the configured order as
    /// the tie-breaker.
    func ordered(_ lines: [String]) -> [String] {
        lines.enumerated()
            .sorted { lhs, rhs in
                let left = score(line: lhs.element)
                let right = score(line: rhs.element)
                if abs(left - right) > 0.01 { return left > right }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        entries = [:]
        UserDefaults.standard.removeObject(forKey: defaultsKey)
    }
}
