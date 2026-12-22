import Foundation
import SwiftUI

// Soda 3.0 core logic. Everything here is computed from data the
// app already holds on this device: play stats, daily play counts,
// liked songs, playlists, downloads and recent plays. Nothing is
// invented: where the stored history cannot answer a question
// (release year, plays before history recording existed) the
// result is empty and the views say so plainly.

/// One recorded play, kept from Soda 3.0 on so Memories can answer
/// "this day last year" with real entries instead of guesses.
struct PlayHistoryEntry: Codable, Equatable {
    var song: Song
    var day: String
    enum CodingKeys: String, CodingKey { case song, day }
    init(song: Song, day: String) {
        self.song = song
        self.day = day
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        song = try c.decode(Song.self, forKey: .song)
        day = try c.decodeIfPresent(String.self, forKey: .day) ?? ""
    }
}

enum Soda30Logic {
    static func normalize(_ text: String) -> String {
        return text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    static func primaryArtist(_ artist: String) -> String {
        let first = artist.components(separatedBy: "/").first ?? artist
        return first.trimmingCharacters(in: .whitespaces)
    }

    /// Same song across lines: title plus primary artist.
    static func songKey(_ song: Song) -> String {
        return normalize(song.name) + "|" + normalize(primaryArtist(song.artist))
    }

    static func deduped(_ songs: [Song]) -> [Song] {
        var seenIDs = Set<String>()
        var seenKeys = Set<String>()
        var out: [Song] = []
        for song in songs {
            if seenIDs.contains(song.id) { continue }
            let key = songKey(song)
            if !key.hasPrefix("|") && seenKeys.contains(key) { continue }
            seenIDs.insert(song.id)
            seenKeys.insert(key)
            out.append(song)
        }
        return out
    }

    /// Deterministic shuffle for the daily pick: same date and
    /// same pool give the same order all day.
    static func seededShuffle<T>(_ items: [T], seed: UInt64) -> [T] {
        var result = items
        guard result.count > 1 else { return result }
        var state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
        func nextRandom() -> UInt64 {
            state ^= state << 13
            state ^= state >> 7
            state ^= state << 17
            return state
        }
        for index in stride(from: result.count - 1, through: 1, by: -1) {
            let swapIndex = Int(nextRandom() % UInt64(index + 1))
            result.swapAt(index, swapIndex)
        }
        return result
    }

    static func dateSeed(_ date: Date) -> UInt64 {
        let parts = Calendar.current.dateComponents([.year, .month, .day], from: date)
        let value = (parts.year ?? 0) * 10000 + (parts.month ?? 0) * 100 + (parts.day ?? 0)
        return UInt64(max(value, 1)) &* 2654435761
    }

    static func dayKey(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        return formatter.string(from: date)
    }
}

// MARK: - Negative feedback

/// Listener feedback on recommendations, stored only on device.
/// "不喜欢" hides a song for 30 days, "不再推荐" hides it for
/// good, "减少这位歌手" caps that artist at one song per list.
struct SodaFeedback: Codable, Equatable {
    var neverIDs: Set<String> = []
    var dislikedUntil: [String: Double] = [:]
    var reducedArtists: Set<String> = []

    func isBlocked(_ song: Song, now: Date) -> Bool {
        if neverIDs.contains(song.id) { return true }
        if let until = dislikedUntil[song.id], until > now.timeIntervalSince1970 {
            return true
        }
        return false
    }

    func filterSongs(_ songs: [Song], now: Date) -> [Song] {
        var reducedSeen = Set<String>()
        var out: [Song] = []
        for song in songs {
            if isBlocked(song, now: now) { continue }
            let artist = Soda30Logic.normalize(Soda30Logic.primaryArtist(song.artist))
            if reducedArtists.contains(artist) {
                if reducedSeen.contains(artist) { continue }
                reducedSeen.insert(artist)
            }
            out.append(song)
        }
        return out
    }

    func filterItems(_ items: [RoamItem], now: Date) -> [RoamItem] {
        let kept = Set(filterSongs(items.map(\.song), now: now).map(\.id))
        return items.filter { kept.contains($0.song.id) }
    }
}

@MainActor
final class SodaFeedbackStore: ObservableObject {
    static let shared = SodaFeedbackStore()
    @Published private(set) var feedback = SodaFeedback()
    private let key = "soda30.feedback"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode(SodaFeedback.self, from: data) {
            feedback = decoded
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(feedback) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func dislike(_ song: Song) {
        feedback.dislikedUntil[song.id] = Date().addingTimeInterval(30 * 24 * 3600).timeIntervalSince1970
        persist()
        SodaEventStore.shared.record(.trackDisliked, song: song, source: "feedback")
    }

    func neverRecommend(_ song: Song) {
        feedback.neverIDs.insert(song.id)
        persist()
        SodaEventStore.shared.record(.recommendationRejected, song: song, source: "feedback")
    }

    func reduceArtist(_ song: Song) {
        let artist = Soda30Logic.normalize(Soda30Logic.primaryArtist(song.artist))
        if !artist.isEmpty { feedback.reducedArtists.insert(artist) }
        persist()
    }

    func reset() {
        feedback = SodaFeedback()
        persist()
    }

    /// Backup restore: union, keeping the later dislike expiry.
    func mergeRestored(_ incoming: SodaFeedback) {
        feedback.neverIDs.formUnion(incoming.neverIDs)
        feedback.reducedArtists.formUnion(incoming.reducedArtists)
        for (id, until) in incoming.dislikedUntil {
            feedback.dislikedUntil[id] = max(feedback.dislikedUntil[id] ?? 0,
                                             until)
        }
        persist()
    }

    /// 聚合漫游设置页「不喜欢的歌」计数：还没过期的不喜欢 +
    /// 不再推荐。清除只清这两类，减少歌手保留。
    var dislikedCount: Int {
        let now = Date().timeIntervalSince1970
        return feedback.dislikedUntil.values.filter { $0 > now }.count
            + feedback.neverIDs.count
    }

    func clearDisliked() {
        feedback.dislikedUntil = [:]
        feedback.neverIDs = []
        persist()
    }

    var blockedCount: Int {
        return feedback.neverIDs.count + feedback.dislikedUntil.count + feedback.reducedArtists.count
    }
}

// MARK: - Mood

enum SodaMood: String, CaseIterable, Identifiable {
    case relax, happy, quiet, focus, workout, night, nostalgic, romantic
    var id: String { rawValue }
    var title: String {
        switch self {
        case .relax: return "放松"
        case .happy: return "快乐"
        case .quiet: return "安静"
        case .focus: return "专注"
        case .workout: return "运动"
        case .night: return "夜晚"
        case .nostalgic: return "怀旧"
        case .romantic: return "浪漫"
        }
    }
    var detail: String {
        switch self {
        case .relax: return "慢下来，松一口气"
        case .happy: return "明亮一点的旋律"
        case .quiet: return "轻声细语，不打扰"
        case .focus: return "陪你把事情做完"
        case .workout: return "节奏拉满"
        case .night: return "夜深了，慢慢听"
        case .nostalgic: return "那些年的歌"
        case .romantic: return "心动的声音"
        }
    }
    var icon: String {
        switch self {
        case .relax: return "leaf.fill"
        case .happy: return "sun.max.fill"
        case .quiet: return "moon.zzz.fill"
        case .focus: return "target"
        case .workout: return "figure.run"
        case .night: return "moon.stars.fill"
        case .nostalgic: return "clock.arrow.circlepath"
        case .romantic: return "heart.fill"
        }
    }
    /// Search terms sent through the same public search the app
    /// already uses; no sensor data is involved.
    var searchTerms: [String] {
        switch self {
        case .relax: return ["放松 纯音乐", "治愈 轻音乐"]
        case .happy: return ["快乐 流行", "欢快 歌曲"]
        case .quiet: return ["安静 民谣", "钢琴 轻音乐"]
        case .focus: return ["专注 纯音乐", "学习 背景音乐"]
        case .workout: return ["跑步 节奏", "运动 歌曲"]
        case .night: return ["夜晚 歌曲", "深夜 电台"]
        case .nostalgic: return ["经典老歌", "怀旧 金曲"]
        case .romantic: return ["浪漫 情歌", "情歌 对唱"]
        }
    }
    /// Local matching words for songs already in the library.
    var localKeywords: [String] {
        switch self {
        case .relax: return ["放松", "治愈", "轻音乐", "纯音乐", "海", "风"]
        case .happy: return ["快乐", "开心", "阳光", "笑", "happy"]
        case .quiet: return ["安静", "钢琴", "民谣", "quiet"]
        case .focus: return ["专注", "学习", "纯音乐", "focus"]
        case .workout: return ["跑", "燃", "节奏", "run"]
        case .night: return ["夜", "晚安", "月亮", "night"]
        case .nostalgic: return ["老歌", "经典", "怀旧", "当年"]
        case .romantic: return ["爱", "浪漫", "情歌", "心动", "love"]
        }
    }

    func localMatches(in songs: [Song]) -> [Song] {
        return songs.filter { song in
            let haystack = (song.name + " " + song.album + " " + song.artist).lowercased()
            return localKeywords.contains { haystack.contains($0.lowercased()) }
        }
    }
}

// MARK: - DNA and intelligence statistics

struct SodaDNA {
    var totalPlays: Int = 0
    var distinctSongs: Int = 0
    var distinctArtists: Int = 0
    var topArtists: [(String, Int)] = []
    var topAlbums: [(String, Int)] = []
    var activeDays: Int = 0
    var averagePerActiveDay: Double = 0
    /// Share of distinct songs played exactly once.
    var explorationRatio: Double = 0
    /// Share of plays that were repeats of an already-played song.
    var repeatRatio: Double = 0
    /// Most common listening hour, nil until hour data exists.
    var peakHour: Int? = nil
    var hourCounts: [Int: Int] = [:]
    var hasData: Bool { return totalPlays > 0 }
}

enum SodaStats {
    static func dna(stats: [PlayStat], playDays: [String: Int],
                    playHours: [String: Int]) -> SodaDNA {
        var result = SodaDNA()
        result.totalPlays = stats.reduce(0) { $0 + $1.count }
        result.distinctSongs = stats.count
        var artistCounts: [String: Int] = [:]
        var albumCounts: [String: Int] = [:]
        var playedOnce = 0
        for stat in stats {
            let artist = Soda30Logic.primaryArtist(stat.song.artist)
            if !artist.isEmpty { artistCounts[artist, default: 0] += stat.count }
            if !stat.song.album.isEmpty {
                albumCounts[stat.song.album, default: 0] += stat.count
            }
            if stat.count <= 1 { playedOnce += 1 }
        }
        result.distinctArtists = artistCounts.count
        result.topArtists = Array(artistCounts.sorted { $0.value > $1.value }.prefix(5))
            .map { ($0.key, $0.value) }
        result.topAlbums = Array(albumCounts.sorted { $0.value > $1.value }.prefix(5))
            .map { ($0.key, $0.value) }
        let active = playDays.values.filter { $0 > 0 }
        result.activeDays = active.count
        if !active.isEmpty {
            result.averagePerActiveDay = Double(active.reduce(0, +)) / Double(active.count)
        }
        if result.distinctSongs > 0 {
            result.explorationRatio = Double(playedOnce) / Double(result.distinctSongs)
        }
        if result.totalPlays > 0 {
            result.repeatRatio = 1 - Double(result.distinctSongs) / Double(result.totalPlays)
        }
        var hours: [Int: Int] = [:]
        for (key, value) in playHours {
            if let hour = Int(key), hour >= 0, hour < 24 {
                hours[hour, default: 0] += value
            }
        }
        result.hourCounts = hours
        result.peakHour = hours.max { $0.value < $1.value }?.key
        return result
    }

    /// Real daily counts for the last N days, oldest first.
    static func lastDays(playDays: [String: Int], count: Int,
                         now: Date) -> [(day: String, plays: Int)] {
        let calendar = Calendar.current
        var out: [(day: String, plays: Int)] = []
        for back in stride(from: count - 1, through: 0, by: -1) {
            guard let date = calendar.date(byAdding: .day, value: -back, to: now) else { continue }
            let key = Soda30Logic.dayKey(date)
            out.append((day: key, plays: playDays[key] ?? 0))
        }
        return out
    }

    static func plays(playDays: [String: Int], daysBack: Int, now: Date) -> Int {
        return lastDays(playDays: playDays, count: daysBack, now: now)
            .reduce(0) { $0 + $1.plays }
    }

    /// This calendar month's plays from the daily records.
    static func monthPlays(playDays: [String: Int], now: Date) -> Int {
        let prefix = String(Soda30Logic.dayKey(now).prefix(7))
        return playDays.reduce(0) { sum, entry in
            return entry.key.hasPrefix(prefix) ? sum + entry.value : sum
        }
    }
}

// MARK: - Memories

enum SodaMemories {
    /// Songs recorded on this calendar day one year ago. Empty
    /// until a year of recorded history exists; never invented.
    static func lastYearToday(history: [PlayHistoryEntry], now: Date) -> [Song] {
        guard let target = Calendar.current.date(byAdding: .year, value: -1, to: now) else {
            return []
        }
        let key = Soda30Logic.dayKey(target)
        return Soda30Logic.deduped(history.filter { $0.day == key }.map(\.song))
    }

    /// Songs played in the last 30 days, ranked by lifetime count.
    static func lastMonthTop(stats: [PlayStat], now: Date, limit: Int = 20) -> [Song] {
        let cutoff = now.addingTimeInterval(-30 * 24 * 3600).timeIntervalSince1970 * 1000
        return stats.filter { Double($0.lastMS) >= cutoff }
            .sorted { $0.count > $1.count }
            .prefix(limit)
            .map(\.song)
    }

    /// Liked songs not played for at least `days` (or never).
    static func staleLiked(liked: [Song], stats: [PlayStat],
                           now: Date, days: Int = 60) -> [Song] {
        let cutoff = now.addingTimeInterval(-Double(days) * 24 * 3600).timeIntervalSince1970 * 1000
        var lastByID: [String: Int] = [:]
        for stat in stats { lastByID[stat.song.id] = stat.lastMS }
        return liked.filter { song in
            guard let last = lastByID[song.id] else { return true }
            return Double(last) < cutoff
        }
    }

    /// Top artist per recorded month, newest month first.
    static func monthlyArtists(history: [PlayHistoryEntry]) -> [(month: String, artist: String, plays: Int)] {
        var byMonth: [String: [String: Int]] = [:]
        for entry in history where entry.day.count >= 7 {
            let month = String(entry.day.prefix(7))
            let artist = Soda30Logic.primaryArtist(entry.song.artist)
            if artist.isEmpty { continue }
            byMonth[month, default: [:]][artist, default: 0] += 1
        }
        return byMonth.keys.sorted(by: >).compactMap { month in
            guard let top = byMonth[month]?.max(by: { $0.value < $1.value }) else { return nil }
            return (month: month, artist: top.key, plays: top.value)
        }
    }

    /// Songs whose last play falls in the current month.
    static func thisMonthSongs(stats: [PlayStat], now: Date, limit: Int = 30) -> [Song] {
        let calendar = Calendar.current
        return stats.filter { stat in
            let date = Date(timeIntervalSince1970: Double(stat.lastMS) / 1000)
            return calendar.isDate(date, equalTo: now, toGranularity: .month)
        }
        .sorted { $0.count > $1.count }
        .prefix(limit)
        .map(\.song)
    }
}

// MARK: - Smart library

enum SodaSmartPlaylist: String, CaseIterable, Identifiable {
    case recentAdded, recentPlayed, mostPlayed, neverPlayed
    case highQuality, localOnly, recentLiked, stale
    var id: String { rawValue }
    var title: String {
        switch self {
        case .recentAdded: return "最近添加"
        case .recentPlayed: return "最近播放"
        case .mostPlayed: return "最常听"
        case .neverPlayed: return "从未播放"
        case .highQuality: return "高品质本地"
        case .localOnly: return "本地音乐"
        case .recentLiked: return "最近收藏"
        case .stale: return "久未听"
        }
    }
    var detail: String {
        switch self {
        case .recentAdded: return "资料库里最新收进来的歌"
        case .recentPlayed: return "按最后播放时间"
        case .mostPlayed: return "按播放次数"
        case .neverPlayed: return "收进来还没播过的歌"
        case .highQuality: return "本地无损格式文件"
        case .localOnly: return "已下载和本地导入"
        case .recentLiked: return "最近点亮的喜欢"
        case .stale: return "收藏了很久没再听"
        }
    }
    var icon: String {
        switch self {
        case .recentAdded: return "tray.and.arrow.down.fill"
        case .recentPlayed: return "clock.fill"
        case .mostPlayed: return "flame.fill"
        case .neverPlayed: return "sparkles"
        case .highQuality: return "waveform"
        case .localOnly: return "internaldrive.fill"
        case .recentLiked: return "heart.fill"
        case .stale: return "hourglass"
        }
    }

    func songs(liked: [Song], recent: [Song], downloads: [Song],
               playlists: [Playlist], stats: [PlayStat], now: Date) -> [Song] {
        let all = SodaLibraryLogic.allSongs(liked: liked, recent: recent,
                                            downloads: downloads,
                                            playlists: playlists, stats: stats)
        switch self {
        case .recentAdded:
            // Liked and downloads keep newest first; playlists are
            // appended in order. This is collection order, not a
            // fabricated add date.
            return Array(Soda30Logic.deduped(liked + downloads).prefix(100))
        case .recentPlayed:
            return Array(stats.sorted { $0.lastMS > $1.lastMS }.prefix(100).map(\.song))
        case .mostPlayed:
            return Array(stats.sorted { $0.count > $1.count }.prefix(100).map(\.song))
        case .neverPlayed:
            let played = Set(stats.map(\.song.id))
            return all.filter { !played.contains($0.id) }
        case .highQuality:
            let lossless: Set<String> = ["flac", "wav", "aiff", "aif", "alac", "caf"]
            return downloads.filter { song in
                guard let file = song.localFile else { return false }
                let ext = (file as NSString).pathExtension.lowercased()
                return lossless.contains(ext)
            }
        case .localOnly:
            return Soda30Logic.deduped(downloads + all.filter { $0.hasLocalFile })
        case .recentLiked:
            return Array(liked.prefix(100))
        case .stale:
            return SodaMemories.staleLiked(liked: liked, stats: stats, now: now)
        }
    }
}

enum SodaLibraryLogic {
    static func allSongs(liked: [Song], recent: [Song], downloads: [Song],
                         playlists: [Playlist], stats: [PlayStat]) -> [Song] {
        var pool = liked + downloads + recent
        for playlist in playlists { pool += playlist.songs }
        pool += stats.map(\.song)
        var seen = Set<String>()
        return pool.filter { seen.insert($0.id).inserted }
    }

    /// Groups of the same song held more than once (different
    /// lines or duplicate entries).
    static func duplicateGroups(_ songs: [Song]) -> [[Song]] {
        var byKey: [String: [Song]] = [:]
        for song in songs {
            byKey[Soda30Logic.songKey(song), default: []].append(song)
        }
        return byKey.values
            .filter { $0.count > 1 }
            .sorted { ($0.first?.name ?? "") < ($1.first?.name ?? "") }
    }

    static func missingCover(_ songs: [Song]) -> [Song] {
        return songs.filter { ($0.cover ?? "").isEmpty }
    }

    static func groupedByArtist(_ songs: [Song]) -> [(artist: String, songs: [Song])] {
        var map: [String: [Song]] = [:]
        for song in songs {
            let artist = Soda30Logic.primaryArtist(song.artist)
            map[artist.isEmpty ? "未知歌手" : artist, default: []].append(song)
        }
        return map.map { (artist: $0.key, songs: $0.value) }
            .sorted { $0.songs.count > $1.songs.count }
    }

    static func groupedByAlbum(_ songs: [Song]) -> [(album: String, songs: [Song])] {
        var map: [String: [Song]] = [:]
        for song in songs where !song.album.isEmpty {
            map[song.album, default: []].append(song)
        }
        return map.map { (album: $0.key, songs: $0.value) }
            .sorted { $0.songs.count > $1.songs.count }
    }

    static func groupedBySource(_ songs: [Song]) -> [(source: String, songs: [Song])] {
        var map: [String: [Song]] = [:]
        for song in songs {
            map[song.platform.name, default: []].append(song)
        }
        return map.map { (source: $0.key, songs: $0.value) }
            .sorted { $0.songs.count > $1.songs.count }
    }
}

enum SodaLibrarySort: String, CaseIterable, Identifiable {
    case added, recentPlayed, playCount, title
    var id: String { rawValue }
    var title: String {
        switch self {
        case .added: return "最近添加"
        case .recentPlayed: return "最近播放"
        case .playCount: return "播放次数"
        case .title: return "歌名"
        }
    }

    func sorted(_ songs: [Song], stats: [PlayStat]) -> [Song] {
        switch self {
        case .added:
            return songs
        case .title:
            return songs.sorted { $0.name.localizedCompare($1.name) == .orderedAscending }
        case .recentPlayed:
            var last: [String: Int] = [:]
            for stat in stats { last[stat.song.id] = stat.lastMS }
            return songs.sorted { (last[$0.id] ?? 0) > (last[$1.id] ?? 0) }
        case .playCount:
            var counts: [String: Int] = [:]
            for stat in stats { counts[stat.song.id] = stat.count }
            return songs.sorted { (counts[$0.id] ?? 0) > (counts[$1.id] ?? 0) }
        }
    }
}

// MARK: - Radio window

enum SodaRadioLogic {
    static let windowCap = 30

    /// Merge candidates into the radio queue: deduped against
    /// what is already queued and capped, so the queue stays a
    /// finite window instead of growing without bound.
    static func refill(queue: [Song], candidates: [Song],
                       cap: Int = windowCap) -> [Song] {
        var result = queue
        var seen = Set(queue.map(\.id))
        var seenKeys = Set(queue.map { Soda30Logic.songKey($0) })
        for song in candidates {
            if result.count >= cap { break }
            if seen.contains(song.id) { continue }
            let key = Soda30Logic.songKey(song)
            if seenKeys.contains(key) { continue }
            seen.insert(song.id)
            seenKeys.insert(key)
            result.append(song)
        }
        return result
    }

    static func shouldRefill(currentIndex: Int, queueCount: Int) -> Bool {
        guard queueCount > 0 else { return true }
        return queueCount - currentIndex <= 5
    }
}

// MARK: - Visualizer math (real PCM in, levels out)

enum SodaVisualizerMath {
    /// Log-spaced band energies from real samples via Goertzel
    /// filters at each band centre. Returns 0...1 levels; silence
    /// returns zeros, never a decorative pattern.
    static func bands(samples: [Float], sampleRate: Double,
                      bandCount: Int = 28) -> [Double] {
        guard samples.count >= 64, sampleRate > 0, bandCount > 0 else {
            return [Double](repeating: 0, count: max(bandCount, 0))
        }
        let count = samples.count
        // Hann window, computed once per call.
        var windowed = [Double](repeating: 0, count: count)
        for index in 0..<count {
            let phase = 2 * Double.pi * Double(index) / Double(count - 1)
            let window = 0.5 - 0.5 * cos(phase)
            let sample = samples[index]
            windowed[index] = (sample.isFinite ? Double(sample) : 0) * window
        }
        let low = 40.0
        let high = min(16000.0, sampleRate * 0.45)
        guard high > low else {
            return [Double](repeating: 0, count: bandCount)
        }
        var levels: [Double] = []
        levels.reserveCapacity(bandCount)
        for band in 0..<bandCount {
            let fraction = bandCount == 1 ? 0 : Double(band) / Double(bandCount - 1)
            let frequency = low * pow(high / low, fraction)
            let omega = 2 * Double.pi * frequency / sampleRate
            let coefficient = 2 * cos(omega)
            var s0 = 0.0
            var s1 = 0.0
            var s2 = 0.0
            for value in windowed {
                s0 = value + coefficient * s1 - s2
                s2 = s1
                s1 = s0
            }
            let power = max(s1 * s1 + s2 * s2 - coefficient * s1 * s2, 0)
            let magnitude = sqrt(power) / Double(count)
            // Map magnitude to a display level: -60 dB floor.
            let db = 20 * log10(max(magnitude, 1e-9))
            let level = min(max((db + 60) / 60, 0), 1)
            levels.append(level.isFinite ? level : 0)
        }
        return levels
    }

    /// RMS per bucket for the waveform effect.
    static func waveformBuckets(samples: [Float], bucketCount: Int = 64) -> [Double] {
        guard bucketCount > 0 else { return [] }
        guard !samples.isEmpty else {
            return [Double](repeating: 0, count: bucketCount)
        }
        var out: [Double] = []
        out.reserveCapacity(bucketCount)
        for bucket in 0..<bucketCount {
            let start = bucket * samples.count / bucketCount
            let end = max(start + 1, (bucket + 1) * samples.count / bucketCount)
            var sum = 0.0
            var counted = 0
            for index in start..<min(end, samples.count) {
                let value = samples[index]
                if value.isFinite {
                    sum += Double(value) * Double(value)
                    counted += 1
                }
            }
            let rms = counted > 0 ? sqrt(sum / Double(counted)) : 0
            out.append(min(max(rms * 2.5, 0), 1))
        }
        return out
    }

    static func rms(samples: [Float]) -> Double {
        guard !samples.isEmpty else { return 0 }
        var sum = 0.0
        for value in samples where value.isFinite {
            sum += Double(value) * Double(value)
        }
        return min(sqrt(sum / Double(samples.count)) * 2.5, 1)
    }

    /// Attack fast, release slow, so bars jump with the music
    /// and fall smoothly. A zero target (paused) decays to zero.
    static func smoothed(previous: [Double], target: [Double],
                         attack: Double = 0.55, release: Double = 0.12) -> [Double] {
        guard previous.count == target.count else { return target }
        return zip(previous, target).map { old, new in
            let rate = new > old ? attack : release
            return old + (new - old) * rate
        }
    }
}

// MARK: - Custom EQ presets

struct SodaEQPresetFile: Codable, Identifiable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var gains: [Double]
    enum CodingKeys: String, CodingKey { case id, name, gains }
    init(id: String = UUID().uuidString, name: String, gains: [Double]) {
        self.id = id
        self.name = name
        self.gains = Self.sanitized(gains)
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? "自定义"
        gains = Self.sanitized(try c.decodeIfPresent([Double].self, forKey: .gains) ?? [])
    }
    static func sanitized(_ gains: [Double]) -> [Double] {
        var out = [Double](repeating: 0, count: 5)
        for index in 0..<5 where index < gains.count {
            let value = gains[index]
            out[index] = value.isFinite ? min(max(value, -12), 12) : 0
        }
        return out
    }
}

@MainActor
final class SodaEQPresetStore: ObservableObject {
    static let shared = SodaEQPresetStore()
    @Published private(set) var presets: [SodaEQPresetFile] = []
    private let key = "soda30.eqPresets"

    init() {
        if let data = UserDefaults.standard.data(forKey: key),
           let decoded = try? JSONDecoder().decode([SodaEQPresetFile].self, from: data) {
            presets = decoded
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: key)
        }
    }

    func save(name: String, gains: [Double]) {
        let trimmed = name.trimmingCharacters(in: .whitespaces)
        presets.insert(SodaEQPresetFile(name: trimmed.isEmpty ? "自定义" : trimmed,
                                        gains: gains), at: 0)
        persist()
    }

    func delete(_ preset: SodaEQPresetFile) {
        presets.removeAll { $0.id == preset.id }
        persist()
    }

    func importPreset(data: Data) throws -> SodaEQPresetFile {
        var payload = data
        if payload.starts(with: [0xEF, 0xBB, 0xBF]) { payload = payload.dropFirst(3) }
        let preset = try JSONDecoder().decode(SodaEQPresetFile.self, from: payload)
        var stored = preset
        stored.id = UUID().uuidString
        presets.insert(stored, at: 0)
        persist()
        return stored
    }

    func exportData(_ preset: SodaEQPresetFile) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(preset)
    }
}

// MARK: - Backup preview

struct SodaBackupPreview {
    var version: Int
    var exportedAt: String
    var likedCount: Int
    var playlistCount: Int
    var playlistSongCount: Int
    var recentCount: Int
    var statsCount: Int
    var newLikedCount: Int
    var favouriteArtistCount: Int = 0
    var favouriteAlbumCount: Int = 0
    var conflictingPlaylists: [String]
    var checksumPresent: Bool
    var checksumValid: Bool
}

enum SodaBackupStrategy {
    case merge
    case replaceCollections
}
