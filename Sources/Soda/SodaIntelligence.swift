import Foundation
import SwiftUI

// Soda 4.0 intelligence layer. One event stream records what
// actually happens in the app (plays, skips, likes, searches,
// mood picks), and every derived surface — Soda Now, the music
// profile, recommendation scoring — reads from that stream plus
// the library history that already existed (stats / playDays /
// playHours / playHistory). No second history is kept: play
// counts stay with Library, events only add the signals the
// library never stored (skip vs finish, dislike, mood, search).

// MARK: - Events

enum SodaEventType: String, Codable, CaseIterable {
    case trackStarted
    case trackCompleted
    case trackSkipped
    case trackLiked
    case trackUnliked
    case trackDisliked
    case searchPerformed
    case moodSelected
    case recommendationAccepted
    case recommendationRejected
    case playlistCreated
    case playlistUpdated
    case queueChanged
    case downloadCompleted
    case artistFollowed
    case artistUnfollowed

    /// Stable wire name from the 4.0 task book, so exported or
    /// inspected events read the same across builds.
    var wireName: String {
        switch self {
        case .trackStarted: return "track_started"
        case .trackCompleted: return "track_completed"
        case .trackSkipped: return "track_skipped"
        case .trackLiked: return "track_liked"
        case .trackUnliked: return "track_unliked"
        case .trackDisliked: return "track_disliked"
        case .searchPerformed: return "search"
        case .moodSelected: return "mood"
        case .recommendationAccepted: return "recommendation_accepted"
        case .recommendationRejected: return "recommendation_rejected"
        case .playlistCreated: return "playlist_created"
        case .playlistUpdated: return "playlist_updated"
        case .queueChanged: return "queue_changed"
        case .downloadCompleted: return "download_completed"
        case .artistFollowed: return "artist_followed"
        case .artistUnfollowed: return "artist_unfollowed"
        }
    }
}

/// Unified playback context carried by queue / track events:
/// where playback came from and the queue shape at that moment.
/// One shape for every surface instead of ad-hoc detail strings.
struct SodaPlaybackContext: Codable, Equatable {
    var source: String
    var queueCount: Int
    var index: Int
    var shuffle: Bool
    var repeatOne: Bool
    init(source: String, queueCount: Int = 0, index: Int = -1,
         shuffle: Bool = false, repeatOne: Bool = false) {
        self.source = source
        self.queueCount = queueCount
        self.index = index
        self.shuffle = shuffle
        self.repeatOne = repeatOne
    }
    enum CodingKeys: String, CodingKey {
        case source, queueCount, index, shuffle, repeatOne
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        queueCount = try c.decodeIfPresent(Int.self, forKey: .queueCount) ?? 0
        index = try c.decodeIfPresent(Int.self, forKey: .index) ?? -1
        shuffle = try c.decodeIfPresent(Bool.self, forKey: .shuffle) ?? false
        repeatOne = try c.decodeIfPresent(Bool.self, forKey: .repeatOne) ?? false
    }
}

/// One thing that happened, recorded once at the place it
/// happened. `detail` carries the non-song payload: the search
/// keyword, the mood raw value, the new playlist name.
struct SodaEvent: Codable, Identifiable, Equatable {
    var id: UUID
    var type: SodaEventType
    var atMS: Int
    var songID: String?
    var songName: String?
    var artist: String?
    var detail: String?
    var source: String
    var version: Int
    /// Unified song identity (title + primary artist + version
    /// tag), so the same recording on two lines counts once
    /// while live / cover / remaster / edit stay apart.
    var identityKey: String?
    var context: SodaPlaybackContext?

    enum CodingKeys: String, CodingKey {
        case id, type, atMS, songID, songName, artist, detail, source, version
        case identityKey, context
    }

    init(id: UUID = UUID(), type: SodaEventType, atMS: Int,
         songID: String? = nil, songName: String? = nil,
         artist: String? = nil, detail: String? = nil,
         source: String, version: Int = 2,
         identityKey: String? = nil,
         context: SodaPlaybackContext? = nil) {
        self.id = id
        self.type = type
        self.atMS = atMS
        self.songID = songID
        self.songName = songName
        self.artist = artist
        self.detail = detail
        self.source = source
        self.version = version
        self.identityKey = identityKey
        self.context = context
    }

    init(type: SodaEventType, song: Song? = nil, detail: String? = nil,
         source: String, at date: Date = Date(),
         context: SodaPlaybackContext? = nil) {
        self.init(type: type,
                  atMS: Int(date.timeIntervalSince1970 * 1000),
                  songID: song?.id, songName: song?.name,
                  artist: song?.artist, detail: detail, source: source,
                  identityKey: song.map { SodaSongIdentity.identityKey($0) },
                  context: context)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        type = try c.decode(SodaEventType.self, forKey: .type)
        atMS = try c.decodeIfPresent(Int.self, forKey: .atMS) ?? 0
        songID = try c.decodeIfPresent(String.self, forKey: .songID)
        songName = try c.decodeIfPresent(String.self, forKey: .songName)
        artist = try c.decodeIfPresent(String.self, forKey: .artist)
        detail = try c.decodeIfPresent(String.self, forKey: .detail)
        source = try c.decodeIfPresent(String.self, forKey: .source) ?? ""
        // v1 events predate identity/context; they decode with
        // those fields absent and keep their recorded version.
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        identityKey = try c.decodeIfPresent(String.self, forKey: .identityKey)
        context = try c.decodeIfPresent(SodaPlaybackContext.self, forKey: .context)
    }
}

@MainActor
final class SodaEventStore: ObservableObject {
    static let shared = SodaEventStore()
    static let cap = 2000

    @Published private(set) var events: [SodaEvent] = []
    private let defaults: UserDefaults
    private let key: String

    init(defaults: UserDefaults = .standard, key: String = "soda40.events") {
        self.defaults = defaults
        self.key = key
        events = Self.load(from: defaults, key: key)
    }

    /// Corrupt or unreadable stored data degrades to an empty
    /// stream; it never blocks playback or crashes a launch.
    private static func load(from defaults: UserDefaults, key: String) -> [SodaEvent] {
        guard let data = defaults.data(forKey: key), !data.isEmpty,
              let decoded = try? JSONDecoder().decode([SodaEvent].self, from: data)
        else { return [] }
        return Array(decoded.suffix(cap))
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(events) {
            defaults.set(data, forKey: key)
        }
    }

    /// Idempotent by event id: recording the same event twice
    /// (a retried hook, a replayed callback) keeps one entry.
    func record(_ event: SodaEvent) {
        guard !events.contains(where: { $0.id == event.id }) else { return }
        events.append(event)
        if events.count > Self.cap {
            events = Array(events.suffix(Self.cap))
        }
        persist()
    }

    func record(_ type: SodaEventType, song: Song? = nil,
                detail: String? = nil, source: String,
                context: SodaPlaybackContext? = nil) {
        record(SodaEvent(type: type, song: song, detail: detail,
                         source: source, context: context))
    }

    /// Backup restore: union by event id, oldest first, capped.
    /// Restoring the same backup twice adds nothing.
    func mergeRestored(_ incoming: [SodaEvent]) {
        var known = Set(events.map(\.id))
        var added = false
        for event in incoming where known.insert(event.id).inserted {
            events.append(event)
            added = true
        }
        guard added else { return }
        events.sort { $0.atMS < $1.atMS }
        if events.count > Self.cap {
            events = Array(events.suffix(Self.cap))
        }
        persist()
    }

    func clear() {
        events = []
        defaults.removeObject(forKey: key)
    }

    /// Reload from storage, dropping anything unreadable.
    func rebuild() {
        events = Self.load(from: defaults, key: key)
    }

    func events(ofType type: SodaEventType) -> [SodaEvent] {
        return events.filter { $0.type == type }
    }

    /// Track starts recorded today. This is the event stream's
    /// own count; the headline today number stays
    /// Library.todayCount so Soda Now, the report and DNA all
    /// read the same daily record.
    func startedToday(now: Date = Date()) -> Int {
        let calendar = Calendar.current
        return events.reduce(0) { sum, event in
            guard event.type == .trackStarted else { return sum }
            let date = Date(timeIntervalSince1970: Double(event.atMS) / 1000)
            return calendar.isDate(date, inSameDayAs: now) ? sum + 1 : sum
        }
    }

    var currentMood: SodaMood? {
        guard let last = events.last(where: { $0.type == .moodSelected }),
              let raw = last.detail else { return nil }
        return SodaMood(rawValue: raw)
    }
}

// MARK: - Song identity

/// The same recording reached through different lines should
/// count once, but a live take, an accompaniment track or a
/// cover version is a different recording and stays separate.
enum SodaSongIdentity {
    /// Version marker that keeps recordings apart. Empty means
    /// the plain studio version.
    static func versionTag(title: String) -> String {
        let lower = title.lowercased()
        if lower.contains("伴奏") || lower.contains("instrumental")
            || lower.contains("karaoke") {
            return "accompaniment"
        }
        if lower.contains("翻唱") || lower.contains("cover") {
            return "cover"
        }
        if lower.contains("现场") || lower.contains("live") {
            return "live"
        }
        if lower.contains("remaster") || lower.contains("重制") {
            return "remaster"
        }
        if lower.contains("剪辑") || lower.contains("radio edit")
            || lower.contains("(edit)") || lower.contains("（edit）") {
            return "edit"
        }
        if lower.contains("acoustic") || lower.contains("不插电") {
            return "acoustic"
        }
        return ""
    }

    /// Title with decoration removed: bracketed segments and
    /// trailing feat. credits. The version tag is read from the
    /// full title first, so stripping brackets never merges a
    /// live take into the studio version.
    static func baseTitle(_ title: String) -> String {
        var text = title
        let pairs = [("(", ")"), ("\u{FF08}", "\u{FF09}"),
                     ("[", "]"), ("\u{3010}", "\u{3011}")]
        for pair in pairs {
            while let open = text.range(of: pair.0),
                  let close = text.range(of: pair.1,
                                         range: open.upperBound..<text.endIndex) {
                text.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        let lowered = text.lowercased()
        for marker in [" feat.", " feat ", " ft.", " ft ", " featuring "] {
            if let range = lowered.range(of: marker) {
                let offset = lowered.distance(from: lowered.startIndex,
                                              to: range.lowerBound)
                if offset <= text.count {
                    text = String(text.prefix(offset))
                }
                break
            }
        }
        return text.trimmingCharacters(in: .whitespaces)
    }

    static func identityKey(_ song: Song) -> String {
        let title = Soda30Logic.normalize(baseTitle(song.name))
        let artist = Soda30Logic.normalize(Soda30Logic.primaryArtist(song.artist))
        return title + "|" + artist + "|" + versionTag(title: song.name)
    }

    /// Same identity key and close enough durations. A gap over
    /// 8 seconds means a different edit or recording, so the
    /// two stay apart; an unknown duration (0) never blocks a
    /// merge on its own.
    static func sameIdentity(_ a: Song, _ b: Song) -> Bool {
        guard identityKey(a) == identityKey(b) else { return false }
        if a.durationMS > 0 && b.durationMS > 0
            && abs(a.durationMS - b.durationMS) > 8000 {
            return false
        }
        return true
    }
}

// MARK: - Music profile

/// Taste derived from the event stream, with the library's own
/// records filling the parts events cannot know yet. Play
/// counts, exploration and listening hours use the same
/// derivation as DNA and the report (SodaStats over stats /
/// playDays / playHours); events add like / skip / dislike
/// weights on top. Nothing here is a second history.
struct MusicProfile {
    /// Artist weights, strongest first. A like counts far more
    /// than a play; a skip is a weak negative, a dislike a
    /// strong one.
    var artistWeights: [(artist: String, weight: Double)] = []
    /// Plays per hour of day, 0...23.
    var hourDistribution: [Int: Int] = [:]
    /// Share of distinct songs played exactly once — the same
    /// figure DNA shows, from the same stats.
    var explorationRatio: Double = 0
    var eventCount: Int = 0
    /// True until enough track events exist to trust the
    /// weights; surfaces say so instead of dressing up noise.
    var insufficient: Bool = true

    var topArtists: [(artist: String, weight: Double)] {
        return Array(artistWeights.filter { $0.weight > 0 }.prefix(5))
    }

    var peakHour: Int? {
        return hourDistribution.max { $0.value < $1.value }?.key
    }

    func weight(forArtist artist: String) -> Double {
        let key = Soda30Logic.normalize(Soda30Logic.primaryArtist(artist))
        guard !key.isEmpty else { return 0 }
        return artistWeights.first {
            Soda30Logic.normalize($0.artist) == key
        }?.weight ?? 0
    }

    static func derive(events: [SodaEvent], stats: [PlayStat],
                       playDays: [String: Int],
                       playHours: [String: Int]) -> MusicProfile {
        var profile = MusicProfile()
        profile.eventCount = events.count

        var weights: [String: (artist: String, weight: Double)] = [:]
        var signalCount = 0
        for event in events {
            let delta: Double
            switch event.type {
            case .trackLiked: delta = 5
            case .trackCompleted: delta = 3
            case .recommendationAccepted: delta = 2
            case .trackStarted: delta = 1
            case .trackSkipped: delta = -1
            case .trackUnliked, .recommendationRejected: delta = -2
            case .trackDisliked: delta = -6
            case .artistFollowed: delta = 4
            case .artistUnfollowed: delta = -4
            case .searchPerformed, .moodSelected,
                 .playlistCreated, .playlistUpdated, .queueChanged,
                 .downloadCompleted:
                continue
            }
            signalCount += 1
            guard let rawArtist = event.artist else { continue }
            let artist = Soda30Logic.primaryArtist(rawArtist)
            let key = Soda30Logic.normalize(artist)
            guard !key.isEmpty else { continue }
            var entry = weights[key] ?? (artist: artist, weight: 0)
            entry.weight += delta
            weights[key] = entry
        }
        profile.artistWeights = weights.values
            .sorted { $0.weight > $1.weight }
            .map { (artist: $0.artist, weight: $0.weight) }
        profile.insufficient = signalCount < 10

        // Same derivation as DNA / report for the figures the
        // library already records.
        let dna = SodaStats.dna(stats: stats, playDays: playDays,
                                playHours: playHours)
        if !stats.isEmpty {
            profile.explorationRatio = dna.explorationRatio
        } else {
            var starts: [String: Int] = [:]
            for event in events where event.type == .trackStarted {
                if let songID = event.songID { starts[songID, default: 0] += 1 }
            }
            if !starts.isEmpty {
                let once = starts.values.filter { $0 == 1 }.count
                profile.explorationRatio = Double(once) / Double(starts.count)
            }
        }
        if !dna.hourCounts.isEmpty {
            profile.hourDistribution = dna.hourCounts
        } else {
            let calendar = Calendar.current
            for event in events
            where event.type == .trackStarted || event.type == .trackCompleted {
                let date = Date(timeIntervalSince1970: Double(event.atMS) / 1000)
                let hour = calendar.component(.hour, from: date)
                profile.hourDistribution[hour, default: 0] += 1
            }
        }
        return profile
    }
}

// MARK: - Recommendation scoring

struct SodaRecommendation: Identifiable {
    var song: Song
    var score: Double
    var reason: String
    var id: String { song.id }
}

enum SodaRecommender {
    /// Rank candidates against the profile. Blocked songs
    /// (disliked / never again) and songs already in the queue
    /// never come back; the same recording under two lines
    /// appears once; one artist cannot flood the list. Every
    /// reason string states the real signal behind the rank.
    static func score(candidates: [Song], profile: MusicProfile,
                      feedback: SodaFeedback, queueIDs: Set<String>,
                      limit: Int = 30, artistCap: Int = 2,
                      now: Date = Date()) -> [SodaRecommendation] {
        var ranked: [(index: Int, item: SodaRecommendation)] = []
        for (index, song) in candidates.enumerated() {
            if queueIDs.contains(song.id) { continue }
            if feedback.isBlocked(song, now: now) { continue }
            let artist = Soda30Logic.primaryArtist(song.artist)
            let weight = profile.weight(forArtist: artist)
            // A strongly negative artist is filtered outright,
            // not just ranked last.
            if weight <= -3 { continue }
            var value = weight
            let reason: String
            if weight > 0 {
                reason = "你常听「\(artist)」"
            } else if weight < 0 {
                reason = "换个口味试试"
            } else if profile.insufficient {
                reason = "先听听看"
            } else {
                // Small exploration bonus so new artists surface
                // without outranking proven favourites.
                value += 0.25
                reason = "新歌手，换换口味"
            }
            ranked.append((index: index,
                           item: SodaRecommendation(song: song,
                                                    score: value,
                                                    reason: reason)))
        }
        ranked.sort {
            if $0.item.score != $1.item.score {
                return $0.item.score > $1.item.score
            }
            return $0.index < $1.index
        }

        var kept: [SodaRecommendation] = []
        var perArtist: [String: Int] = [:]
        for entry in ranked {
            if kept.count >= limit { break }
            let song = entry.item.song
            if kept.contains(where: { SodaSongIdentity.sameIdentity($0.song, song) }) {
                continue
            }
            let artistKey = Soda30Logic.normalize(
                Soda30Logic.primaryArtist(song.artist))
            let cap = feedback.reducedArtists.contains(artistKey)
                ? 1 : max(artistCap, 1)
            if (perArtist[artistKey] ?? 0) >= cap { continue }
            perArtist[artistKey, default: 0] += 1
            kept.append(entry.item)
        }
        return kept
    }
}

extension SodaRecommender {
    /// Rank recommendation rows for a surface: profile from the
    /// one event stream plus library history, feedback from the
    /// one feedback store. The surface's own reason stays first;
    /// the scoring reason is appended only when a real artist
    /// weight moved the song, so rows never claim a signal that
    /// does not exist. `artistCap` is per surface: an artist
    /// station must not be capped at two songs by the discovery
    /// anti-flood rule.
    @MainActor
    static func ranked(_ items: [RoamItem], library: Library,
                       queueIDs: Set<String> = [],
                       limit: Int = 30, artistCap: Int = 2) -> [RoamItem] {
        let profile = MusicProfile.derive(
            events: SodaEventStore.shared.events,
            stats: library.stats, playDays: library.playDays,
            playHours: library.playHours)
        var reasonByID: [String: String] = [:]
        for item in items where reasonByID[item.song.id] == nil {
            reasonByID[item.song.id] = item.reason
        }
        return score(candidates: items.map(\.song), profile: profile,
                     feedback: SodaFeedbackStore.shared.feedback,
                     queueIDs: queueIDs, limit: limit,
                     artistCap: artistCap).map { ranked in
            let own = reasonByID[ranked.song.id] ?? ""
            let moved = ranked.reason.hasPrefix("你常听")
            let reason = own.isEmpty ? ranked.reason
                : (moved && !own.contains(ranked.reason)
                   ? own + " · " + ranked.reason : own)
            return RoamItem(song: ranked.song, reason: reason)
        }
    }

    /// Same ranking for bare candidate songs (radio windows).
    @MainActor
    static func rankedSongs(_ songs: [Song], library: Library,
                            queueIDs: Set<String> = [],
                            limit: Int = 60,
                            artistCap: Int = 3) -> [Song] {
        return ranked(songs.map { RoamItem(song: $0, reason: "") },
                      library: library, queueIDs: queueIDs,
                      limit: limit, artistCap: artistCap).map(\.song)
    }
}

// MARK: - Soda Now

/// Status centre: what is playing, what comes next, how today
/// is going and where to go from here. Every number comes from
/// the same records DNA and the report read — Library stats /
/// playDays for counts, the event stream for mood and profile
/// signals — so the pages cannot disagree with each other.
struct SodaNowView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var eventStore = SodaEventStore.shared
    @State private var showPlayer = false

    private var profile: MusicProfile {
        return MusicProfile.derive(events: eventStore.events,
                                   stats: library.stats,
                                   playDays: library.playDays,
                                   playHours: library.playHours)
    }

    /// Queue order next song. In shuffle the pick is made when
    /// the current song ends, so the page says that instead of
    /// naming a song that may not play.
    private var nextInQueue: Song? {
        guard let current = player.current, player.queue.count > 1,
              !player.shuffle else { return nil }
        let index = player.queue.firstIndex { $0.id == current.id } ?? 0
        return player.queue[(index + 1) % player.queue.count]
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 4.0", title: "Soda Now",
                               subtitle: "正在听什么、接下来听什么、今天听得怎么样，一眼看清。")
                nowPlayingSection
                todaySection
                topArtistsSection
                moodSection
                shortcutsSection
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("Soda Now")
        .navigationBarTitleDisplayMode(.inline)
        .fullScreenCover(isPresented: $showPlayer) {
            PlayerView()
                .environmentObject(player)
                .environmentObject(library)
                .modifier(PlayerPresentationBackground())
        }
    }

    private var nowPlayingSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "正在播放", subtitle: "点歌曲打开播放页")
            if let current = player.current {
                Button { showPlayer = true } label: {
                    HStack(spacing: SodaSpacing.lg) {
                        CoverView(song: current, size: 56)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(current.name).font(.headline).lineLimit(1)
                            Text(current.artist).font(.subheadline)
                                .foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.right")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(SodaSpacing.lg)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                     style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                if player.shuffle {
                    Text("随机播放中，下一首在当前歌曲结束时决定。")
                        .font(.footnote).foregroundStyle(.secondary)
                } else if let next = nextInQueue {
                    HStack(spacing: SodaSpacing.md) {
                        Text("下一首").font(.subheadline.weight(.semibold))
                        Text("\(next.name) · \(next.artist)")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer(minLength: 0)
                    }
                }
            } else {
                SodaEmptyState(title: "还没有在播放", icon: "music.note",
                               message: "放一首歌，这里就会显示当前歌曲和下一首。")
            }
        }
    }

    private var todaySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "今日播放",
                              subtitle: "和听歌报告、音乐基因用同一份每日记录")
            HStack(alignment: .firstTextBaseline, spacing: SodaSpacing.sm) {
                Text("\(library.todayCount)")
                    .font(.largeTitle.bold()).monospacedDigit()
                Text("首").font(.headline).foregroundStyle(.secondary)
                Spacer(minLength: 0)
                Text("事件流今日记录 \(eventStore.startedToday()) 次开始播放")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                             style: .continuous))
        }
    }

    private var topArtistsSection: some View {
        // Same derivation as DNA: play counts from stats.
        let dna = SodaStats.dna(stats: library.stats,
                                playDays: library.playDays,
                                playHours: library.playHours)
        return VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "常听歌手",
                              subtitle: profile.insufficient
                                  ? "按播放记录排，事件再多一点画像会更准"
                                  : "按播放记录排，收藏和听完会让推荐更靠前")
            if dna.topArtists.isEmpty {
                SodaEmptyState(title: "还没有听歌记录", icon: "person.wave.2",
                               message: "听几首歌之后，这里会出现你常听的歌手。")
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(dna.topArtists.enumerated()), id: \.offset) { pair in
                        HStack(spacing: SodaSpacing.md) {
                            Text("\(pair.offset + 1)")
                                .font(.headline).monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(width: 24, alignment: .leading)
                            Text(pair.element.0).font(.body).lineLimit(1)
                            Spacer(minLength: 0)
                            Text("\(pair.element.1) 次")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .padding(.vertical, SodaSpacing.sm)
                    }
                }
                .padding(.horizontal, SodaSpacing.lg)
                .padding(.vertical, SodaSpacing.sm)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
                Text("探索比例 \(Int((profile.explorationRatio * 100).rounded()))% · 只听过一次的歌占全部听过的比例，和音乐基因同一口径。")
                    .font(.footnote).foregroundStyle(.secondary)
            }
        }
    }

    private var moodSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "当前心情", subtitle: "最近一次选的心情")
            if let mood = eventStore.currentMood {
                HStack(spacing: SodaSpacing.md) {
                    Image(systemName: mood.icon).font(.headline)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(mood.title).font(.headline)
                        Text(mood.detail).font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                                 style: .continuous))
            } else {
                Text("还没选过心情，去心情页选一个，Soda 会记下来。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
    }

    private var shortcutsSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "快捷入口", subtitle: "接着听，或者看看画像")
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 160),
                                         spacing: SodaSpacing.md)],
                      spacing: SodaSpacing.md) {
                NavigationLink { SodaRadioView() } label: {
                    SodaQuickAction(title: "Soda 电台", detail: "一直播下去",
                                    icon: "dot.radiowaves.left.and.right",
                                    emphasized: true)
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { CoverFlowView() } label: {
                    SodaQuickAction(title: "Cover Flow", detail: "翻封面找歌",
                                    icon: "rectangle.stack.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaDNAView() } label: {
                    SodaQuickAction(title: "音乐基因", detail: "你的听歌画像",
                                    icon: "waveform.path.ecg")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaMoodView() } label: {
                    SodaQuickAction(title: "心情", detail: "按现在的心情选歌",
                                    icon: "face.smiling")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
