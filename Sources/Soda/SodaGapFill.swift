import Foundation
import SwiftUI
import Photos

// Soda 3.0-6.0 gap-fill layer. Pure logic first, then the
// small stores and views that use it. Everything reads records
// already on this device (stats, playDays, playHistory, the
// event stream); nothing here invents plays, durations or
// genres. Where a record cannot answer, the result is empty
// and the view says so.

// MARK: - Report / DNA time ranges

enum SodaReportRange: String, CaseIterable, Identifiable {
    case day, week, month, year, all
    var id: String { rawValue }
    var title: String {
        switch self {
        case .day: return "今日"
        case .week: return "近 7 天"
        case .month: return "本月"
        case .year: return "今年"
        case .all: return "全部"
        }
    }
    /// Inclusive day-key bounds; nil start means unbounded.
    func bounds(now: Date) -> (start: String?, end: String) {
        let calendar = Calendar.current
        let end = Soda30Logic.dayKey(now)
        switch self {
        case .day:
            return (end, end)
        case .week:
            let start = calendar.date(byAdding: .day, value: -6, to: now) ?? now
            return (Soda30Logic.dayKey(start), end)
        case .month:
            return (String(end.prefix(7)) + "-01", end)
        case .year:
            return (String(end.prefix(4)) + "-01-01", end)
        case .all:
            return (nil, end)
        }
    }
}

struct SodaRangeSummary {
    var plays: Int = 0
    /// Minutes from songs whose duration is actually known;
    /// unknown durations contribute nothing, never a guess.
    var knownMinutes: Int = 0
    var unknownDurationPlays: Int = 0
    var topSongs: [(song: Song, plays: Int)] = []
    var topArtists: [(String, Int)] = []
    var distinctSongs: Int = 0
    var hasData: Bool { return plays > 0 }
}

enum SodaRangeLogic {
    /// Summary from dated history entries inside the range.
    /// Lifetime stats cannot answer a range question, so they
    /// are only used for the all-time range by callers.
    static func summary(history: [PlayHistoryEntry],
                        range: SodaReportRange, now: Date) -> SodaRangeSummary {
        let bounds = range.bounds(now: now)
        var result = SodaRangeSummary()
        var songCounts: [String: (song: Song, plays: Int)] = [:]
        var artistCounts: [String: Int] = [:]
        var knownMS = 0
        for entry in history {
            if let start = bounds.start, entry.day < start { continue }
            if entry.day > bounds.end { continue }
            result.plays += 1
            if entry.song.durationMS > 0 {
                knownMS += entry.song.durationMS
            } else {
                result.unknownDurationPlays += 1
            }
            var slot = songCounts[entry.song.id] ?? (song: entry.song, plays: 0)
            slot.plays += 1
            songCounts[entry.song.id] = slot
            let artist = Soda30Logic.primaryArtist(entry.song.artist)
            if !artist.isEmpty { artistCounts[artist, default: 0] += 1 }
        }
        result.knownMinutes = knownMS / 60000
        result.distinctSongs = songCounts.count
        result.topSongs = Array(songCounts.values
            .sorted { $0.plays > $1.plays }.prefix(5))
        result.topArtists = Array(artistCounts
            .sorted { $0.value > $1.value }.prefix(5))
            .map { ($0.key, $0.value) }
        return result
    }

    /// Plays per bucket for the trend strip: 7 days for week,
    /// 4 weeks for month, 12 months for year, 14 days otherwise.
    static func trend(playDays: [String: Int], range: SodaReportRange,
                      now: Date) -> [(label: String, plays: Int)] {
        let calendar = Calendar.current
        switch range {
        case .year:
            let year = String(Soda30Logic.dayKey(now).prefix(4))
            return (1...12).map { month in
                let prefix = year + "-" + String(format: "%02d", month)
                let plays = playDays.reduce(0) { sum, entry in
                    return entry.key.hasPrefix(prefix) ? sum + entry.value : sum
                }
                return (label: "\(month)月", plays: plays)
            }
        case .month:
            return (0..<4).reversed().map { back in
                let anchor = calendar.date(byAdding: .day, value: -back * 7,
                                           to: now) ?? now
                let plays = SodaStats.plays(playDays: playDays, daysBack: 7,
                                            now: anchor)
                return (label: back == 0 ? "本周" : "\(back)周前", plays: plays)
            }
        case .day, .week, .all:
            let count = range == .week ? 7 : 14
            return SodaStats.lastDays(playDays: playDays, count: count, now: now)
                .map { (label: String($0.day.suffix(2)), plays: $0.plays) }
        }
    }
}

// MARK: - DNA extras (completion, scene/style picks, freshness)

enum SodaDNAExtras {
    /// Finished share of finished+skipped from the event
    /// stream; nil until either signal exists.
    static func completionRate(events: [SodaEvent]) -> Double? {
        var completed = 0
        var skipped = 0
        for event in events {
            if event.type == .trackCompleted { completed += 1 }
            if event.type == .trackSkipped { skipped += 1 }
        }
        guard completed + skipped > 0 else { return nil }
        return Double(completed) / Double(completed + skipped)
    }

    /// Scene / style stations the listener actually picked:
    /// mood selections plus radio stations started. Song
    /// records carry no genre field, so this is labelled as
    /// picks, never dressed up as a genre analysis.
    static func scenePicks(events: [SodaEvent]) -> [(String, Int)] {
        var counts: [String: Int] = [:]
        for event in events {
            switch event.type {
            case .moodSelected:
                if let raw = event.detail,
                   let mood = SodaMood(rawValue: raw) {
                    counts[mood.title + "心情", default: 0] += 1
                } else if let detail = event.detail, !detail.isEmpty {
                    counts[detail, default: 0] += 1
                }
            case .recommendationAccepted:
                if event.source == "radio", let detail = event.detail,
                   detail.hasSuffix("电台") {
                    counts[detail, default: 0] += 1
                }
            default:
                continue
            }
        }
        return Array(counts.sorted { $0.value > $1.value }.prefix(5))
            .map { ($0.key, $0.value) }
    }

    /// Last recorded play, for the DNA "updated" line.
    static func lastPlayDate(stats: [PlayStat]) -> Date? {
        guard let last = stats.map(\.lastMS).max(), last > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(last) / 1000)
    }
}

// MARK: - AutoMix compatibility

enum SodaAutoMixLogic {
    /// Why AutoMix can or cannot engage for the current song,
    /// mirroring the player's own guards so the lab page never
    /// promises a mix the player would refuse. When it cannot,
    /// playback falls back to the plain end-of-song advance.
    static func verdict(enabled: Bool, duration: Double,
                        repeatOne: Bool, sleepAfterCurrent: Bool,
                        hasNext: Bool) -> String {
        if !enabled { return "AutoMix 已关，切歌走普通衔接。" }
        if repeatOne { return "单曲循环开着，AutoMix 不介入。" }
        if sleepAfterCurrent { return "播完这首就睡，AutoMix 不介入。" }
        if !hasNext { return "队列里没有下一首，没有可衔接的歌。" }
        if duration <= 20 { return "这首太短（20 秒内），不做交叉淡化。" }
        return "条件满足：下一首准备好后，尾部等功率交叉淡化；没准备好就普通切歌，不会停住等。"
    }

    static func canMix(enabled: Bool, duration: Double,
                       repeatOne: Bool, sleepAfterCurrent: Bool,
                       hasNext: Bool) -> Bool {
        return enabled && !repeatOne && !sleepAfterCurrent
            && hasNext && duration > 20
    }
}

// MARK: - Smart playlist rules

struct SodaSmartRule: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String = "我的智能歌单"
    var artistContains: String = ""
    var albumContains: String = ""
    var titleContains: String = ""
    var likedOnly: Bool = false
    var downloadedOnly: Bool = false
    var neverPlayed: Bool = false
    var minPlays: Int = 0
    /// 0 = any time; otherwise played within this many days.
    var playedWithinDays: Int = 0
    var limit: Int = 100

    enum CodingKeys: String, CodingKey {
        case id, name, artistContains, albumContains, titleContains
        case likedOnly, downloadedOnly, neverPlayed, minPlays
        case playedWithinDays, limit
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "我的智能歌单"
        artistContains = try c.decodeIfPresent(String.self, forKey: .artistContains) ?? ""
        albumContains = try c.decodeIfPresent(String.self, forKey: .albumContains) ?? ""
        titleContains = try c.decodeIfPresent(String.self, forKey: .titleContains) ?? ""
        likedOnly = try c.decodeIfPresent(Bool.self, forKey: .likedOnly) ?? false
        downloadedOnly = try c.decodeIfPresent(Bool.self, forKey: .downloadedOnly) ?? false
        neverPlayed = try c.decodeIfPresent(Bool.self, forKey: .neverPlayed) ?? false
        minPlays = try c.decodeIfPresent(Int.self, forKey: .minPlays) ?? 0
        playedWithinDays = try c.decodeIfPresent(Int.self, forKey: .playedWithinDays) ?? 0
        limit = try c.decodeIfPresent(Int.self, forKey: .limit) ?? 100
    }

    var ruleSummary: String {
        var parts: [String] = []
        if !artistContains.isEmpty { parts.append("歌手含「\(artistContains)」") }
        if !albumContains.isEmpty { parts.append("专辑含「\(albumContains)」") }
        if !titleContains.isEmpty { parts.append("歌名含「\(titleContains)」") }
        if likedOnly { parts.append("只看收藏") }
        if downloadedOnly { parts.append("只看本机") }
        if neverPlayed { parts.append("从未播放") }
        if minPlays > 0 { parts.append("至少播 \(minPlays) 次") }
        if playedWithinDays > 0 { parts.append("近 \(playedWithinDays) 天播过") }
        return parts.isEmpty ? "全部歌曲" : parts.joined(separator: " · ")
    }

    /// Live evaluation over the current library, so the list
    /// updates itself as plays / likes / downloads change.
    /// Same recording on two lines appears once.
    func evaluate(liked: [Song], recent: [Song], downloads: [Song],
                  playlists: [Playlist], stats: [PlayStat],
                  now: Date) -> [Song] {
        let all = SodaLibraryLogic.allSongs(
            liked: liked, recent: recent, downloads: downloads,
            playlists: playlists, stats: stats)
        let likedIDs = Set(liked.map(\.id))
        var playCount: [String: Int] = [:]
        var lastMS: [String: Int] = [:]
        for stat in stats {
            playCount[stat.song.id] = stat.count
            lastMS[stat.song.id] = stat.lastMS
        }
        let cutoff = now.addingTimeInterval(
            -Double(playedWithinDays) * 24 * 3600).timeIntervalSince1970 * 1000
        let matched = all.filter { song in
            if !artistContains.isEmpty,
               !song.artist.localizedCaseInsensitiveContains(artistContains) {
                return false
            }
            if !albumContains.isEmpty,
               !song.album.localizedCaseInsensitiveContains(albumContains) {
                return false
            }
            if !titleContains.isEmpty,
               !song.name.localizedCaseInsensitiveContains(titleContains) {
                return false
            }
            if likedOnly && !likedIDs.contains(song.id) { return false }
            if downloadedOnly && !song.hasLocalFile { return false }
            let count = playCount[song.id] ?? 0
            if neverPlayed && count > 0 { return false }
            if count < minPlays { return false }
            if playedWithinDays > 0 {
                guard let last = lastMS[song.id], Double(last) >= cutoff
                else { return false }
            }
            return true
        }
        var kept: [Song] = []
        for song in matched {
            if kept.contains(where: {
                SodaSongIdentity.sameIdentity($0, song)
            }) { continue }
            kept.append(song)
            if kept.count >= max(limit, 1) { break }
        }
        return kept
    }
}

@MainActor
final class SodaSmartRuleStore: ObservableObject {
    static let shared = SodaSmartRuleStore()
    @Published private(set) var rules: [SodaSmartRule] = []
    private let defaults: UserDefaults
    private let key = "soda30.smartRules"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([SodaSmartRule].self,
                                                   from: data) {
            rules = decoded
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: key)
        }
    }

    func save(_ rule: SodaSmartRule) {
        if let index = rules.firstIndex(where: { $0.id == rule.id }) {
            rules[index] = rule
        } else {
            rules.insert(rule, at: 0)
        }
        persist()
    }

    func delete(_ rule: SodaSmartRule) {
        rules.removeAll { $0.id == rule.id }
        persist()
    }

    func mergeRestored(_ incoming: [SodaSmartRule]) {
        var known = Set(rules.map(\.id))
        var added = false
        for rule in incoming where known.insert(rule.id).inserted {
            rules.append(rule)
            added = true
        }
        if added { persist() }
    }
}

// MARK: - Mood preferences (favourites, history, custom moods)

struct SodaCustomMood: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var keyword: String
    enum CodingKeys: String, CodingKey { case id, name, keyword }
    init(id: String = UUID().uuidString, name: String, keyword: String) {
        self.id = id
        self.name = name
        self.keyword = keyword
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义心情"
        keyword = try c.decodeIfPresent(String.self, forKey: .keyword) ?? ""
    }
    func localMatches(in songs: [Song]) -> [Song] {
        let term = keyword.trimmingCharacters(in: .whitespaces)
        guard !term.isEmpty else { return [] }
        return songs.filter {
            ($0.name + " " + $0.album + " " + $0.artist)
                .localizedCaseInsensitiveContains(term)
        }
    }
}

struct SodaMoodPrefs: Codable, Equatable {
    var favouriteRawValues: [String] = []
    /// Most recent first, raw values for built-in moods and
    /// "custom:<id>" for custom ones.
    var historyKeys: [String] = []
    var customMoods: [SodaCustomMood] = []
    enum CodingKeys: String, CodingKey {
        case favouriteRawValues, historyKeys, customMoods
    }
    init() {}
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        favouriteRawValues = try c.decodeIfPresent([String].self,
                                                   forKey: .favouriteRawValues) ?? []
        historyKeys = try c.decodeIfPresent([String].self,
                                            forKey: .historyKeys) ?? []
        customMoods = try c.decodeIfPresent([SodaCustomMood].self,
                                            forKey: .customMoods) ?? []
    }
}

@MainActor
final class SodaMoodPrefsStore: ObservableObject {
    static let shared = SodaMoodPrefsStore()
    @Published private(set) var prefs = SodaMoodPrefs()
    private let defaults: UserDefaults
    private let key = "soda30.moodPrefs"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode(SodaMoodPrefs.self,
                                                   from: data) {
            prefs = decoded
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(prefs) {
            defaults.set(data, forKey: key)
        }
    }

    func isFavourite(_ mood: SodaMood) -> Bool {
        return prefs.favouriteRawValues.contains(mood.rawValue)
    }

    func toggleFavourite(_ mood: SodaMood) {
        if isFavourite(mood) {
            prefs.favouriteRawValues.removeAll { $0 == mood.rawValue }
        } else {
            prefs.favouriteRawValues.insert(mood.rawValue, at: 0)
        }
        persist()
    }

    func recordHistory(key: String) {
        prefs.historyKeys.removeAll { $0 == key }
        prefs.historyKeys.insert(key, at: 0)
        prefs.historyKeys = Array(prefs.historyKeys.prefix(8))
        persist()
    }

    func addCustom(name: String, keyword: String) -> SodaCustomMood? {
        let trimmedName = name.trimmingCharacters(in: .whitespaces)
        let trimmedKeyword = keyword.trimmingCharacters(in: .whitespaces)
        guard !trimmedName.isEmpty, !trimmedKeyword.isEmpty else { return nil }
        let mood = SodaCustomMood(name: trimmedName, keyword: trimmedKeyword)
        prefs.customMoods.insert(mood, at: 0)
        persist()
        return mood
    }

    func deleteCustom(_ mood: SodaCustomMood) {
        prefs.customMoods.removeAll { $0.id == mood.id }
        prefs.historyKeys.removeAll { $0 == "custom:" + mood.id }
        persist()
    }

    func mergeRestored(_ incoming: SodaMoodPrefs) {
        for raw in incoming.favouriteRawValues
        where !prefs.favouriteRawValues.contains(raw) {
            prefs.favouriteRawValues.append(raw)
        }
        let knownCustom = Set(prefs.customMoods.map(\.id))
        prefs.customMoods += incoming.customMoods
            .filter { !knownCustom.contains($0.id) }
        if prefs.historyKeys.isEmpty {
            prefs.historyKeys = incoming.historyKeys
        }
        persist()
    }
}

// MARK: - Radio history

struct SodaRadioHistoryEntry: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var stationName: String
    var startedAtMS: Int
    enum CodingKeys: String, CodingKey { case id, stationName, startedAtMS }
    init(id: String = UUID().uuidString, stationName: String,
         startedAtMS: Int) {
        self.id = id
        self.stationName = stationName
        self.startedAtMS = startedAtMS
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        stationName = try c.decodeIfPresent(String.self, forKey: .stationName) ?? ""
        startedAtMS = try c.decodeIfPresent(Int.self, forKey: .startedAtMS) ?? 0
    }
}

@MainActor
final class SodaRadioHistoryStore: ObservableObject {
    static let shared = SodaRadioHistoryStore()
    @Published private(set) var entries: [SodaRadioHistoryEntry] = []
    private let defaults: UserDefaults
    private let key = "soda30.radioHistory"

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder()
               .decode([SodaRadioHistoryEntry].self, from: data) {
            entries = decoded
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(entries) {
            defaults.set(data, forKey: key)
        }
    }

    func record(stationName: String, now: Date = Date()) {
        entries.insert(SodaRadioHistoryEntry(
            stationName: stationName,
            startedAtMS: Int(now.timeIntervalSince1970 * 1000)), at: 0)
        entries = Array(entries.prefix(20))
        persist()
    }

    func clear() {
        entries = []
        defaults.removeObject(forKey: key)
    }

    func mergeRestored(_ incoming: [SodaRadioHistoryEntry]) {
        var known = Set(entries.map(\.id))
        var added = false
        for entry in incoming where known.insert(entry.id).inserted {
            entries.append(entry)
            added = true
        }
        guard added else { return }
        entries.sort { $0.startedAtMS > $1.startedAtMS }
        entries = Array(entries.prefix(20))
        persist()
    }
}

// MARK: - Discovery cache

struct SodaCachedDiscovery: Codable {
    var day: String
    var savedAtMS: Int
    var daily: [Song]
    var roam: [Song]
    var reasons: [String: String]
    enum CodingKeys: String, CodingKey {
        case day, savedAtMS, daily, roam, reasons
    }
    init(day: String, savedAtMS: Int, daily: [Song], roam: [Song],
         reasons: [String: String]) {
        self.day = day
        self.savedAtMS = savedAtMS
        self.daily = daily
        self.roam = roam
        self.reasons = reasons
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? ""
        savedAtMS = try c.decodeIfPresent(Int.self, forKey: .savedAtMS) ?? 0
        daily = try c.decodeIfPresent([Song].self, forKey: .daily) ?? []
        roam = try c.decodeIfPresent([Song].self, forKey: .roam) ?? []
        reasons = try c.decodeIfPresent([String: String].self,
                                        forKey: .reasons) ?? [:]
    }
    /// Same-day cache only: yesterday's daily pick is not
    /// passed off as today's.
    func isFresh(now: Date) -> Bool {
        return day == Soda30Logic.dayKey(now)
            && (!daily.isEmpty || !roam.isEmpty)
    }
}

enum SodaDiscoveryCache {
    private static let key = "soda30.discoveryCache"

    static func save(daily: [RoamItem], roam: [RoamItem], now: Date) {
        var reasons: [String: String] = [:]
        for item in daily + roam where reasons[item.song.id] == nil {
            reasons[item.song.id] = item.reason
        }
        let cached = SodaCachedDiscovery(
            day: Soda30Logic.dayKey(now),
            savedAtMS: Int(now.timeIntervalSince1970 * 1000),
            daily: daily.map(\.song), roam: roam.map(\.song),
            reasons: reasons)
        if let data = try? JSONEncoder().encode(cached) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    static func load(now: Date) -> SodaCachedDiscovery? {
        guard let data = UserDefaults.standard.data(forKey: key),
              let decoded = try? JSONDecoder()
                  .decode(SodaCachedDiscovery.self, from: data),
              decoded.isFresh(now: now) else { return nil }
        return decoded
    }
}

// MARK: - Library reference snapshot (delete protection / undo)

struct SodaReferenceSnapshot {
    var liked: [Song]
    var playlists: [Playlist]
}

// MARK: - Save a generated image to Photos

enum SodaPhotoSaver {
    /// One-tap save of a real rendered card. Returns a plain
    /// result message; denial is reported, never hidden.
    @MainActor
    static func save(_ image: UIImage) async -> String {
        let status = await PHPhotoLibrary
            .requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            return "没有相册权限，图片没有保存。可以改用分享保存。"
        }
        do {
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetChangeRequest.creationRequestForAsset(from: image)
            }
            return "图片已保存到相册。"
        } catch {
            return "保存失败：\(error.localizedDescription)"
        }
    }
}

// MARK: - Soda home dynamic strip (5.0)

/// Live summary at the top of the Soda tab: today's plays,
/// current mood, top artist and the latest plays, all from
/// the same records the detail pages read.
struct SodaHomeDynamicStrip: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var eventStore = SodaEventStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            HStack(spacing: SodaSpacing.sm) {
                statChip(title: "今日播放", value: "\(library.todayCount) 首")
                statChip(title: "累计", value: "\(library.totalPlays) 首")
                if let mood = eventStore.currentMood {
                    statChip(title: "当前心情", value: mood.title)
                }
            }
            if let top = library.topArtists.first {
                Text("常听歌手：\(top.0)（\(top.1) 次）")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            if !library.recent.isEmpty {
                Text("最近播放").font(.headline)
                VStack(spacing: SodaSpacing.sm) {
                    ForEach(Array(library.recent.prefix(3))) { song in
                        SongRow(song: song, list: library.recent)
                    }
                }
            } else {
                Text("还没有播放记录，播一首歌这里就会动起来。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(SodaSpacing.lg)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                         style: .continuous))
    }

    private func statChip(title: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
                .lineLimit(1).minimumScaleFactor(0.8)
            Text(value).font(.headline).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.72)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Rule smart playlists (3.0)

struct SodaRulePlaylistsSection: View {
    @EnvironmentObject var library: Library
    @ObservedObject private var store = SodaSmartRuleStore.shared
    @State private var editing: SodaSmartRule?
    @State private var creating = false

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "我的智能歌单",
                              subtitle: "按规则自动更新，资料库一变列表就变")
            if store.rules.isEmpty {
                SodaEmptyState(title: "还没有规则歌单", icon: "slider.horizontal.3",
                               message: "建一条规则，比如只看收藏里某位歌手的歌。")
            }
            ForEach(store.rules) { rule in
                let songs = rule.evaluate(
                    liked: library.liked, recent: library.recent,
                    downloads: library.downloads,
                    playlists: library.playlists,
                    stats: library.stats, now: Date())
                HStack(spacing: 12) {
                    NavigationLink {
                        Soda30SongListPage(title: rule.name,
                                           subtitle: rule.ruleSummary,
                                           songs: songs)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(.headline)
                                .foregroundStyle(.primary).lineLimit(1)
                            Text("\(rule.ruleSummary) · \(songs.count) 首")
                                .font(.caption).foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Button { editing = rule } label: {
                        Image(systemName: "pencil")
                    }
                    .accessibilityLabel("编辑 \(rule.name)")
                    Button(role: .destructive) { store.delete(rule) } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("删除 \(rule.name)")
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
            }
            SodaButton(title: "新建规则歌单", icon: "plus", kind: .secondary) {
                creating = true
            }
        }
        .sheet(isPresented: $creating) {
            SodaSmartRuleEditor(rule: SodaSmartRule()) { saved in
                store.save(saved)
                creating = false
            }
            .sodaBottomSheet(.large)
        }
        .sheet(item: $editing) { rule in
            SodaSmartRuleEditor(rule: rule) { saved in
                store.save(saved)
                editing = nil
            }
            .sodaBottomSheet(.large)
        }
    }
}

struct SodaSmartRuleEditor: View {
    @State var rule: SodaSmartRule
    var onSave: (SodaSmartRule) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("歌单名", text: $rule.name) }
                header: { Text("名称") }
                Section {
                    TextField("歌手包含", text: $rule.artistContains)
                    TextField("专辑包含", text: $rule.albumContains)
                    TextField("歌名包含", text: $rule.titleContains)
                } header: { Text("文字条件（留空不限）") }
                Section {
                    Toggle("只看收藏", isOn: $rule.likedOnly)
                    Toggle("只看本机文件", isOn: $rule.downloadedOnly)
                    Toggle("从未播放", isOn: $rule.neverPlayed)
                    Stepper("至少播放 \(rule.minPlays) 次",
                            value: $rule.minPlays, in: 0...100)
                    Stepper(rule.playedWithinDays == 0
                            ? "播放时间不限"
                            : "近 \(rule.playedWithinDays) 天播过",
                            value: $rule.playedWithinDays, in: 0...365, step: 7)
                    Stepper("最多 \(rule.limit) 首",
                            value: $rule.limit, in: 10...500, step: 10)
                } header: { Text("播放条件") }
                footer: {
                    Text("规则保存后自动更新：新收藏、新下载和新播放都会自己进出这个歌单，同一首歌只出现一次。")
                }
            }
            .navigationTitle("智能歌单规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        var saved = rule
                        if saved.name.trimmingCharacters(
                            in: .whitespaces).isEmpty {
                            saved.name = "我的智能歌单"
                        }
                        onSave(saved)
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - Custom mood detail

struct SodaCustomMoodDetailView: View {
    let mood: SodaCustomMood
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var items: [RoamItem] = []
    @State private var loading = false
    @State private var failed = false
    @State private var batch = 0
    @State private var loadTask: Task<Void, Never>?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "自定义心情", title: mood.name,
                               subtitle: "按关键词「\(mood.keyword)」配歌")
                if loading && items.isEmpty {
                    SodaLoadingState(text: "正在配歌")
                } else if failed && items.isEmpty {
                    SodaErrorState(message: "没找着歌，检查网络后重试。") {
                        batch += 1
                        load()
                    }
                } else {
                    Soda30SongSection(title: "\(mood.name)的歌",
                                      subtitle: "先是你资料库里的，再补搜索到的",
                                      items: items, showFeedback: true,
                                      onFeedback: { applyFeedback() })
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle(mood.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { batch += 1; load() } label: {
                    Label("换一批", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(loading)
            }
        }
        .onAppear { if items.isEmpty { load() } }
        .onDisappear {
            loadTask?.cancel()
            loadTask = nil
            loading = false
        }
    }

    private func applyFeedback() {
        items = feedbackStore.feedback.filterItems(items, now: Date())
    }

    private func load() {
        guard !loading else { return }
        loading = true
        failed = false
        loadTask?.cancel()
        loadTask = Task { @MainActor in
            let all = SodaLibraryLogic.allSongs(
                liked: library.liked, recent: library.recent,
                downloads: library.downloads, playlists: library.playlists,
                stats: library.stats)
            var collected = mood.localMatches(in: all).map {
                RoamItem(song: $0, reason: "你资料库里的歌")
            }
            let page = await SearchService.searchPage(mood.keyword,
                                                      page: batch % 4)
            guard !Task.isCancelled else { return }
            collected += page.songs.map {
                RoamItem(song: $0, reason: "按「\(mood.keyword)」找到")
            }
            var seen = Set<String>()
            let unique = collected.filter { seen.insert($0.song.id).inserted }
            items = SodaRecommender.ranked(
                unique, library: library,
                queueIDs: Set(player.queue.map(\.id)),
                limit: 50, artistCap: 3)
            applyFeedback()
            failed = items.isEmpty
            loading = false
        }
    }
}

// MARK: - Report range section

struct SodaReportRangeSection: View {
    @EnvironmentObject var library: Library
    @State private var rangeIndex = 1
    private var range: SodaReportRange {
        return SodaReportRange.allCases[
            min(max(rangeIndex, 0), SodaReportRange.allCases.count - 1)]
    }

    var body: some View {
        let summary = SodaRangeLogic.summary(
            history: library.playHistory, range: range, now: Date())
        let trend = SodaRangeLogic.trend(
            playDays: library.playDays, range: range, now: Date())
        return VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "按时间看",
                              subtitle: "日、周、月、年都按真实日期记录算")
            SodaSegmentedControl(
                titles: SodaReportRange.allCases.map(\.title),
                selection: $rangeIndex)
            if !summary.hasData {
                SodaEmptyState(title: "这个时间段还没有记录",
                               icon: "calendar",
                               message: "日期记录从现在开始积累，播过的歌会出现在这里。")
            } else {
                HStack(spacing: SodaSpacing.sm) {
                    Soda30StatCard(title: "\(range.title)播放",
                                   value: "\(summary.plays) 首",
                                   detail: "听过 \(summary.distinctSongs) 首不同的歌")
                    Soda30StatCard(
                        title: "已知时长",
                        value: "\(summary.knownMinutes) 分钟",
                        detail: summary.unknownDurationPlays > 0
                            ? "另有 \(summary.unknownDurationPlays) 首时长未知，不估算"
                            : "按歌曲真实时长合计")
                }
                if !summary.topArtists.isEmpty {
                    VStack(spacing: 12) {
                        ForEach(Array(summary.topArtists.enumerated()),
                                id: \.offset) { _, entry in
                            Soda30BarRow(title: entry.0, value: entry.1,
                                         maxValue: summary.topArtists.first?.1 ?? 1)
                        }
                    }
                    .padding(SodaSpacing.lg)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                     style: .continuous))
                }
                trendStrip(trend)
            }
        }
    }

    private func trendStrip(_ trend: [(label: String, plays: Int)]) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.sm) {
            Text("趋势").font(.headline)
            HStack(alignment: .bottom, spacing: 4) {
                ForEach(Array(trend.enumerated()), id: \.offset) { _, entry in
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 4)
                            .fill(AnyShapeStyle(sodaGradient))
                            .frame(height: max(4, 72 * CGFloat(entry.plays)
                                               / CGFloat(max(trend.map(\.plays).max() ?? 1, 1))))
                        Text(entry.label).font(.caption2)
                            .foregroundStyle(.tertiary).lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 104)
        }
        .padding(SodaSpacing.lg)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                         style: .continuous))
    }
}

// MARK: - DNA extras section

struct SodaDNAExtraSection: View {
    @EnvironmentObject var library: Library
    @ObservedObject private var eventStore = SodaEventStore.shared
    @ObservedObject private var feedbackStore = SodaFeedbackStore.shared
    @State private var rangeIndex = 4
    private var range: SodaReportRange {
        return SodaReportRange.allCases[
            min(max(rangeIndex, 0), SodaReportRange.allCases.count - 1)]
    }

    var body: some View {
        let summary = SodaRangeLogic.summary(
            history: library.playHistory, range: range, now: Date())
        let completion = SodaDNAExtras.completionRate(events: eventStore.events)
        let scenes = SodaDNAExtras.scenePicks(events: eventStore.events)
        return VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "偏好细节",
                              subtitle: "完成率、常选场景和推荐反馈")
            if library.totalPlays < 10 {
                Text("记录还少（累计 \(library.totalPlays) 首），画像先看看就好，听满 10 首会更准。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            HStack(spacing: SodaSpacing.sm) {
                Soda30StatCard(
                    title: "听完比例",
                    value: completion.map {
                        "\(Int(($0 * 100).rounded()))%"
                    } ?? "暂无",
                    detail: completion == nil
                        ? "还没有听完或跳过的记录"
                        : "听完占听完加跳过的比例")
                Soda30StatCard(
                    title: "推荐反馈",
                    value: "\(feedbackStore.blockedCount) 条",
                    detail: feedbackStore.blockedCount == 0
                        ? "还没对推荐说过不喜欢"
                        : "不喜欢和减少歌手都在这里生效")
            }
            if !scenes.isEmpty {
                VStack(alignment: .leading, spacing: 12) {
                    Text("常选场景与风格电台").font(.headline)
                    ForEach(Array(scenes.enumerated()), id: \.offset) { _, entry in
                        Soda30BarRow(title: entry.0, value: entry.1,
                                     maxValue: scenes.first?.1 ?? 1,
                                     unit: "次")
                    }
                    Text("歌曲记录里没有曲风字段，这里只统计你实际选过的心情和电台，不猜曲风。")
                        .font(.caption).foregroundStyle(.tertiary)
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
            }
            SodaSectionHeader(title: "按时间范围看常听",
                              subtitle: "用日期记录算，和听歌报告同一口径")
            SodaSegmentedControl(
                titles: SodaReportRange.allCases.map(\.title),
                selection: $rangeIndex)
            if summary.topSongs.isEmpty {
                Text("这个时间段还没有日期记录。")
                    .font(.subheadline).foregroundStyle(.secondary)
            } else {
                VStack(spacing: SodaSpacing.sm) {
                    ForEach(summary.topSongs, id: \.song.id) { entry in
                        HStack(spacing: 8) {
                            SongRow(song: entry.song,
                                    list: summary.topSongs.map(\.song))
                            Text("\(entry.plays) 次")
                                .font(.footnote.weight(.semibold).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            if let updated = SodaDNAExtras.lastPlayDate(stats: library.stats) {
                Text("画像更新于 \(updated.formatted(date: .abbreviated, time: .shortened))，每次播放都会刷新。")
                    .font(.caption).foregroundStyle(.tertiary)
            }
        }
    }
}

// MARK: - Memories extras (year, share, delete, privacy)

struct SodaMemoriesExtraSection: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var shareURL: URL?
    @State private var message: String?
    @State private var confirmClear = false

    private var years: [(year: String, plays: Int, topArtist: String)] {
        var byYear: [String: [String: Int]] = [:]
        for entry in library.playHistory where entry.day.count >= 4 {
            let year = String(entry.day.prefix(4))
            let artist = Soda30Logic.primaryArtist(entry.song.artist)
            byYear[year, default: [:]][artist, default: 0] += 1
        }
        return byYear.keys.sorted(by: >).map { year in
            let artists = byYear[year] ?? [:]
            let top = artists.max { $0.value < $1.value }
            return (year: year,
                    plays: artists.values.reduce(0, +),
                    topArtist: top?.key ?? "")
        }
    }

    private var monthSongs: [(month: String, songs: [Song])] {
        var byMonth: [String: [Song]] = [:]
        for entry in library.playHistory where entry.day.count >= 7 {
            byMonth[String(entry.day.prefix(7)), default: []]
                .append(entry.song)
        }
        return byMonth.keys.sorted(by: >).prefix(6).map { month in
            (month: month,
             songs: Soda30Logic.deduped(byMonth[month] ?? []))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            if !years.isEmpty {
                SodaSectionHeader(title: "按年回顾", subtitle: "每年的播放和最常听歌手")
                VStack(spacing: 12) {
                    ForEach(years, id: \.year) { entry in
                        HStack {
                            Text("\(entry.year) 年")
                                .font(.subheadline.weight(.semibold))
                                .monospacedDigit()
                            Text(entry.topArtist).lineLimit(1)
                            Spacer()
                            Text("\(entry.plays) 首")
                                .foregroundStyle(.secondary).font(.footnote)
                        }
                    }
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
            }
            if !monthSongs.isEmpty {
                SodaSectionHeader(title: "月份详情",
                                  subtitle: "点进某个月，看那时听过的歌")
                ForEach(monthSongs, id: \.month) { entry in
                    NavigationLink {
                        Soda30SongListPage(title: entry.month,
                                           subtitle: "这个月听过的歌",
                                           songs: entry.songs)
                    } label: {
                        HStack {
                            Text(entry.month).font(.headline)
                                .foregroundStyle(.primary).monospacedDigit()
                            Spacer()
                            Text("\(entry.songs.count) 首")
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(SodaSpacing.lg)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                         style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            SodaSectionHeader(title: "分享与隐私",
                              subtitle: "回忆只存在这台手机上，不上传")
            HStack(spacing: SodaSpacing.sm) {
                SodaButton(title: "生成回忆卡片", icon: "photo",
                           kind: .secondary) { renderCard() }
                if let shareURL {
                    ShareLink(item: shareURL,
                              preview: SharePreview("Soda 音乐回忆")) {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .font(.body.weight(.semibold))
                    }
                }
            }
            if !library.playHistory.isEmpty {
                SodaButton(title: "删除全部日期记录", icon: "trash",
                           kind: .destructive) { confirmClear = true }
                Text("只删日期记录：去年今天、月份详情和按年回顾会清空，播放次数和收藏不动。单首歌的记录可以在下面逐首删。")
                    .font(.caption).foregroundStyle(.tertiary)
                VStack(spacing: SodaSpacing.sm) {
                    ForEach(Array(Soda30Logic.deduped(
                        library.playHistory.reversed().map(\.song)
                    ).prefix(10))) { song in
                        HStack(spacing: 8) {
                            SongRow(song: song, list: [song])
                            Button(role: .destructive) {
                                library.deletePlayHistory(songID: song.id)
                                message = "已删除《\(song.name)》的日期记录。"
                            } label: {
                                Image(systemName: "trash")
                            }
                            .accessibilityLabel("删除 \(song.name) 的日期记录")
                        }
                    }
                }
            }
            if let message {
                Text(message).font(.footnote).foregroundStyle(.secondary)
            }
        }
        .alert("删除全部日期记录？", isPresented: $confirmClear) {
            Button("取消", role: .cancel) {}
            Button("删除", role: .destructive) {
                library.clearPlayHistory()
                message = "日期记录已删除。"
            }
        } message: {
            Text("去年今天、月份详情和按年回顾会清空，播放次数和收藏不动。")
        }
    }

    @MainActor
    private func renderCard() {
        let topArtist = library.topArtists.first
        let poster = VStack(alignment: .leading, spacing: 14) {
            Text("SODA 音乐回忆").font(.caption.weight(.bold)).tracking(2)
                .foregroundStyle(sodaAccentText)
            Text("累计播放 \(library.totalPlays) 首")
                .font(.system(size: 30, weight: .bold, design: .rounded))
            if let topArtist {
                Text("最常听：\(topArtist.0)（\(topArtist.1) 次）")
                    .font(.headline)
            }
            ForEach(years.prefix(3), id: \.year) { entry in
                Text("\(entry.year) 年 · \(entry.plays) 首 · \(entry.topArtist)")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Text("记录只在这台手机上")
                .font(.caption).foregroundStyle(.tertiary)
        }
        .padding(28)
        .frame(width: 360, alignment: .leading)
        .background(Color.primary.opacity(0.04))
        let renderer = ImageRenderer(content: poster)
        renderer.scale = 3
        guard let image = renderer.uiImage,
              let data = image.pngData() else {
            message = "卡片生成失败，再试一次。"
            return
        }
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soda音乐回忆.png")
        if (try? data.write(to: url, options: .atomic)) != nil {
            shareURL = url
            message = "回忆卡片已生成，点分享发出去。"
        } else {
            message = "卡片生成失败，再试一次。"
        }
    }
}

// MARK: - Smart library suggestions and correction

enum SodaLibrarySuggestions {
    struct Suggestion: Identifiable {
        var id: String
        var title: String
        var detail: String
        var songs: [Song]
    }

    /// Classification suggestions from real groupings: an
    /// artist or album with several songs and no playlist yet
    /// covering them.
    static func suggestions(liked: [Song], recent: [Song],
                            downloads: [Song], playlists: [Playlist],
                            stats: [PlayStat]) -> [Suggestion] {
        let all = SodaLibraryLogic.allSongs(
            liked: liked, recent: recent, downloads: downloads,
            playlists: playlists, stats: stats)
        let playlistNames = Set(playlists.map {
            Soda30Logic.normalize($0.name)
        })
        var out: [Suggestion] = []
        for group in SodaLibraryLogic.groupedByArtist(all)
        where group.songs.count >= 5
            && !playlistNames.contains(Soda30Logic.normalize(group.artist)) {
            out.append(Suggestion(
                id: "artist:" + group.artist,
                title: "把「\(group.artist)」建成歌单",
                detail: "资料库里有 \(group.songs.count) 首这位歌手的歌",
                songs: group.songs))
            if out.count >= 3 { break }
        }
        for group in SodaLibraryLogic.groupedByAlbum(all)
        where group.songs.count >= 4
            && !playlistNames.contains(Soda30Logic.normalize(group.album)) {
            out.append(Suggestion(
                id: "album:" + group.album,
                title: "把专辑「\(group.album)」建成歌单",
                detail: "资料库里有 \(group.songs.count) 首这张专辑的歌",
                songs: group.songs))
            if out.count >= 5 { break }
        }
        return out
    }

    /// Songs missing the basics, for manual correction.
    static func incomplete(_ songs: [Song]) -> [Song] {
        return songs.filter {
            $0.artist.trimmingCharacters(in: .whitespaces).isEmpty
                || $0.album.trimmingCharacters(in: .whitespaces).isEmpty
                || ($0.cover ?? "").isEmpty
        }
    }
}

struct SodaCorrectionEditor: View {
    let song: Song
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) private var dismiss
    @State private var name: String
    @State private var artist: String
    @State private var album: String

    init(song: Song) {
        self.song = song
        _name = State(initialValue: song.name)
        _artist = State(initialValue: song.artist)
        _album = State(initialValue: song.album)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section { TextField("歌名", text: $name) }
                header: { Text("歌名") }
                Section { TextField("歌手", text: $artist) }
                header: { Text("歌手") }
                Section { TextField("专辑", text: $album) }
                header: { Text("专辑") }
                footer: {
                    Text("保存后，收藏、歌单、最近播放、下载和播放记录里的这首歌一起更新。")
                }
            }
            .navigationTitle("纠正歌曲信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        library.correctMetadata(
                            oldID: song.id,
                            name: name.trimmingCharacters(in: .whitespaces),
                            artist: artist.trimmingCharacters(in: .whitespaces),
                            album: album.trimmingCharacters(in: .whitespaces))
                        dismiss()
                    }
                }
            }
        }
    }
}
