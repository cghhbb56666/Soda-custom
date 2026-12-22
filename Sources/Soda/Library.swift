import Foundation
import UserNotifications
import CryptoKit

@MainActor
final class Library: ObservableObject {
    static let shared = Library()
    @Published var liked: [Song] = []
    @Published var playlists: [Playlist] = []
    @Published var recent: [Song] = []
    @Published var downloads: [Song] = []
    @Published var stats: [PlayStat] = []
    @Published var todayPlays: Int = 0
    @Published var playDays: [String: Int] = [:]
    /// Plays per hour of day ("0"..."23"), recorded from Soda 3.0
    /// on. Older history has no hour data and stays absent.
    @Published var playHours: [String: Int] = [:]
    /// Dated play entries for Memories, newest last, capped.
    @Published var playHistory: [PlayHistoryEntry] = []
    /// Favourited artists / albums from their detail pages.
    /// Absent in older stores, which decode as empty.
    @Published var favouriteArtists: [ArtistHit] = []
    @Published var favouriteAlbums: [AlbumHit] = []
    @Published var saveError: String?
    private var todayKey: String = ""

    private var file: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("soda-library.json")
    }
    private struct Store: Codable {
        var liked: [Song] = []; var playlists: [Playlist] = []
        var recent: [Song] = []; var downloads: [Song] = []
        var stats: [PlayStat]?; var todayPlays: Int?; var todayKey: String?; var playDays: [String: Int]?
        var playHours: [String: Int]?; var playHistory: [PlayHistoryEntry]?
        var favouriteArtists: [ArtistHit]?; var favouriteAlbums: [AlbumHit]?
        enum CodingKeys: String, CodingKey {
            case liked, playlists, recent, downloads, stats, todayPlays, todayKey, playDays
            case playHours, playHistory, favouriteArtists, favouriteAlbums
        }
        init(liked: [Song], playlists: [Playlist], recent: [Song], downloads: [Song],
             stats: [PlayStat]?, todayPlays: Int?, todayKey: String?, playDays: [String: Int]?,
             playHours: [String: Int]? = nil, playHistory: [PlayHistoryEntry]? = nil,
             favouriteArtists: [ArtistHit]? = nil, favouriteAlbums: [AlbumHit]? = nil) {
            self.liked = liked; self.playlists = playlists; self.recent = recent
            self.downloads = downloads; self.stats = stats; self.todayPlays = todayPlays
            self.todayKey = todayKey; self.playDays = playDays
            self.playHours = playHours; self.playHistory = playHistory
            self.favouriteArtists = favouriteArtists; self.favouriteAlbums = favouriteAlbums
        }
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            liked = try c.decodeIfPresent([Song].self, forKey: .liked) ?? []
            playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
            recent = try c.decodeIfPresent([Song].self, forKey: .recent) ?? []
            downloads = try c.decodeIfPresent([Song].self, forKey: .downloads) ?? []
            stats = try c.decodeIfPresent([PlayStat].self, forKey: .stats)
            todayPlays = try c.decodeIfPresent(Int.self, forKey: .todayPlays)
            todayKey = try c.decodeIfPresent(String.self, forKey: .todayKey)
            playDays = try c.decodeIfPresent([String: Int].self, forKey: .playDays)
            playHours = try c.decodeIfPresent([String: Int].self, forKey: .playHours)
            playHistory = try c.decodeIfPresent([PlayHistoryEntry].self, forKey: .playHistory)
            favouriteArtists = try c.decodeIfPresent([ArtistHit].self, forKey: .favouriteArtists)
            favouriteAlbums = try c.decodeIfPresent([AlbumHit].self, forKey: .favouriteAlbums)
        }
    }
    init() {
        guard let data = try? Data(contentsOf: file), !data.isEmpty else { return }
        if let s = try? JSONDecoder().decode(Store.self, from: data) {
            liked = s.liked; playlists = s.playlists; recent = s.recent; downloads = s.downloads
            likedIDs = Set(s.liked.map(\.id))
            stats = s.stats ?? []; todayPlays = s.todayPlays ?? 0; todayKey = s.todayKey ?? ""; playDays = s.playDays ?? [:]
            playHours = s.playHours ?? [:]; playHistory = s.playHistory ?? []
            favouriteArtists = s.favouriteArtists ?? []; favouriteAlbums = s.favouriteAlbums ?? []
        } else if let bak = try? Data(contentsOf: file.appendingPathExtension("bak")),
                  let s = try? JSONDecoder().decode(Store.self, from: bak) {
            liked = s.liked; playlists = s.playlists; recent = s.recent; downloads = s.downloads
            likedIDs = Set(s.liked.map(\.id))
            stats = s.stats ?? []; todayPlays = s.todayPlays ?? 0; todayKey = s.todayKey ?? ""; playDays = s.playDays ?? [:]
            playHours = s.playHours ?? [:]; playHistory = s.playHistory ?? []
            favouriteArtists = s.favouriteArtists ?? []; favouriteAlbums = s.favouriteAlbums ?? []
            saveError = "资料文件损坏，已从备份恢复。"
        } else {
            // Never let the next save overwrite a library that
            // merely failed to decode: quarantine it first.
            let stamp = Int(Date().timeIntervalSince1970)
            let quarantine = file.deletingLastPathComponent()
                .appendingPathComponent("soda-library-unreadable-\(stamp).json")
            try? FileManager.default.moveItem(at: file, to: quarantine)
        }
    }
    func save() {
        let s = Store(liked: liked, playlists: playlists, recent: recent, downloads: downloads, stats: stats, todayPlays: todayPlays, todayKey: todayKey, playDays: playDays, playHours: playHours, playHistory: playHistory, favouriteArtists: favouriteArtists, favouriteAlbums: favouriteAlbums)
        do {
            let data = try JSONEncoder().encode(s)
            let backup = file.appendingPathExtension("bak")
            if FileManager.default.fileExists(atPath: file.path) {
                try? FileManager.default.removeItem(at: backup)
                try? FileManager.default.copyItem(at: file, to: backup)
            }
            try data.write(to: file, options: .atomic)
            saveError = nil
        } catch {
            saveError = "资料保存失败，请检查存储空间后重试。"
        }
    }
    private var likedIDs: Set<String> = []
    func isLiked(_ song: Song) -> Bool { likedIDs.contains(song.id) }
    func toggleLike(_ song: Song) {
        if isLiked(song) {
            liked.removeAll { $0.id == song.id }; likedIDs.remove(song.id)
            SodaEventStore.shared.record(.trackUnliked, song: song, source: "library")
        } else {
            liked.insert(song, at: 0); likedIDs.insert(song.id)
            SodaEventStore.shared.record(.trackLiked, song: song, source: "library")
        }
        save()
    }
    func addRecent(_ song: Song) {
        let key = Self.dayKey()
        if todayKey != key { todayKey = key; todayPlays = 0 }
        todayPlays += 1
        playDays[key, default: 0] += 1
        let hour = Calendar.current.component(.hour, from: Date())
        playHours["\(hour)", default: 0] += 1
        playHistory.append(PlayHistoryEntry(song: song, day: key))
        if playHistory.count > 3000 {
            playHistory = Array(playHistory.suffix(3000))
        }
        if playDays.count > 400 {
            for old in playDays.keys.sorted().prefix(playDays.count - 400) {
                playDays.removeValue(forKey: old)
            }
        }
        if let i = stats.firstIndex(where: { $0.song.id == song.id }) {
            stats[i].count += 1; stats[i].song = song
            stats[i].lastMS = Int(Date().timeIntervalSince1970 * 1000)
        } else {
            stats.append(PlayStat(song: song, count: 1, lastMS: Int(Date().timeIntervalSince1970 * 1000)))
        }
        recent.removeAll { $0.id == song.id }
        recent.insert(song, at: 0)
        if recent.count > 200 { recent = Array(recent.prefix(200)) }
        // One event per counted play: this is the single place
        // a play enters stats / playDays, so the event stream
        // and the daily record always agree.
        SodaEventStore.shared.record(.trackStarted, song: song, source: "library")
        save()
    }
    func addPlaylist(name: String, songs: [Song]) {
        playlists.insert(Playlist(name: name, songs: songs), at: 0); save()
        SodaEventStore.shared.record(.playlistCreated, detail: name, source: "library")
    }
    /// Keep creator / description / creation time from an
    /// imported or collected playlist instead of dropping them.
    func addPlaylist(_ playlist: Playlist) {
        var stored = playlist
        stored.id = UUID().uuidString
        stored.importDropped = nil
        playlists.insert(stored, at: 0); save()
        SodaEventStore.shared.record(.playlistCreated, detail: stored.name, source: "library")
    }
    func addToPlaylist(_ id: String, song: Song) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        if !playlists[i].songs.contains(where: { $0.id == song.id }) {
            playlists[i].songs.append(song); save()
            SodaEventStore.shared.record(.playlistUpdated, song: song,
                                         detail: playlists[i].name, source: "library")
        }
    }
    func deletePlaylist(_ id: String) {
        if let cover = playlists.first(where: { $0.id == id })?.coverFile {
            try? FileManager.default.removeItem(at: Self.coverURL(cover))
        }
        let removedName = playlists.first(where: { $0.id == id })?.name
        playlists.removeAll { $0.id == id }; save()
        SodaEventStore.shared.record(.playlistUpdated, detail: removedName,
                                     source: "library")
    }
    func isFavouriteArtist(_ id: String) -> Bool {
        favouriteArtists.contains { $0.id == id }
    }
    func toggleFavouriteArtist(_ artist: ArtistHit) {
        if isFavouriteArtist(artist.id) {
            favouriteArtists.removeAll { $0.id == artist.id }
            SodaEventStore.shared.record(.artistUnfollowed, detail: artist.name,
                                         source: "library")
        } else {
            favouriteArtists.insert(artist, at: 0)
            SodaEventStore.shared.record(.artistFollowed, detail: artist.name,
                                         source: "library")
        }
        save()
    }
    func isFavouriteAlbum(_ id: String) -> Bool {
        favouriteAlbums.contains { $0.id == id }
    }
    func toggleFavouriteAlbum(_ album: AlbumHit) {
        if isFavouriteAlbum(album.id) {
            favouriteAlbums.removeAll { $0.id == album.id }
        } else {
            favouriteAlbums.insert(album, at: 0)
        }
        save()
    }
    /// Playlist editing from its detail page. Only playlists the
    /// user owns reach these; remote detail pages never offer
    /// editing, so there is nothing to guard against here beyond
    /// the id lookup.
    func renamePlaylist(_ id: String, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].name = trimmed; save()
        SodaEventStore.shared.record(.playlistUpdated, detail: trimmed, source: "library")
    }
    func removeFromPlaylist(_ id: String, at offsets: IndexSet) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].songs.remove(atOffsets: offsets); save()
        SodaEventStore.shared.record(.playlistUpdated, detail: playlists[i].name, source: "library")
    }
    func moveInPlaylist(_ id: String, from source: IndexSet, to destination: Int) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].songs.move(fromOffsets: source, toOffset: destination); save()
        SodaEventStore.shared.record(.playlistUpdated, detail: playlists[i].name, source: "library")
    }
    func removeRecent(at offsets: IndexSet) {
        recent.remove(atOffsets: offsets); save()
    }
    nonisolated static func coverURL(_ name: String) -> URL {
        // File name only, so an imported cover reference can never
        // read, write or delete outside the covers folder.
        let base = (name as NSString).lastPathComponent
        return FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("playlist-covers").appendingPathComponent(base)
    }
    func setPlaylistCover(_ id: String, jpeg: Data) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let name = (id as NSString).lastPathComponent + ".jpg"
        let url = Self.coverURL(name)
        try? FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard (try? jpeg.write(to: url, options: .atomic)) != nil else { return }
        playlists[i].coverFile = name; save()
        SodaEventStore.shared.record(.playlistUpdated, detail: playlists[i].name, source: "library")
    }
    func clearPlaylistCover(_ id: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }),
              let cover = playlists[i].coverFile else { return }
        try? FileManager.default.removeItem(at: Self.coverURL(cover))
        playlists[i].coverFile = nil; save()
        SodaEventStore.shared.record(.playlistUpdated, detail: playlists[i].name, source: "library")
    }
    /// Storage page cleared the download files: drop the records
    /// too and strip stale local paths everywhere, or the songs
    /// stay listed with no file and no way to download again.
    func clearDownloadRecords() {
        downloads.removeAll()
        func strip(_ songs: inout [Song]) {
            for i in songs.indices where songs[i].localFile != nil {
                songs[i].localFile = nil
            }
        }
        strip(&liked); strip(&recent)
        for i in playlists.indices { strip(&playlists[i].songs) }
        for i in stats.indices { stats[i].song.localFile = nil }
        save()
    }
    // MARK: - Reference protection, memories privacy, correction

    func referenceSnapshot() -> SodaReferenceSnapshot {
        return SodaReferenceSnapshot(liked: liked, playlists: playlists)
    }

    /// Undo a reference deletion without recording like/unlike
    /// events for what is really a restore.
    func restoreReferences(_ snapshot: SodaReferenceSnapshot) {
        liked = snapshot.liked
        likedIDs = Set(snapshot.liked.map(\.id))
        playlists = snapshot.playlists
        save()
        SodaEventStore.shared.record(.playlistUpdated, detail: "恢复引用",
                                     source: "library")
    }

    /// Remove liked/playlist references; local files untouched.
    func removeReferences(ids: Set<String>) {
        liked.removeAll { ids.contains($0.id) }
        likedIDs.subtract(ids)
        for index in playlists.indices {
            playlists[index].songs.removeAll { ids.contains($0.id) }
        }
        save()
    }

    func deletePlayHistory(songID: String) {
        playHistory.removeAll { $0.song.id == songID }
        save()
    }

    func clearPlayHistory() {
        playHistory = []
        save()
    }

    /// Correct title/artist/album everywhere the library holds
    /// the song. The id embeds the title, so likedIDs is
    /// rebuilt after the rename.
    func correctMetadata(oldID: String, name: String, artist: String,
                         album: String) {
        func fix(_ songs: inout [Song]) {
            for index in songs.indices where songs[index].id == oldID {
                if !name.isEmpty { songs[index].name = name }
                if !artist.isEmpty { songs[index].artist = artist }
                songs[index].album = album
            }
        }
        fix(&liked)
        fix(&recent)
        fix(&downloads)
        for index in playlists.indices { fix(&playlists[index].songs) }
        for index in stats.indices where stats[index].song.id == oldID {
            if !name.isEmpty { stats[index].song.name = name }
            if !artist.isEmpty { stats[index].song.artist = artist }
            stats[index].song.album = album
        }
        likedIDs = Set(liked.map(\.id))
        save()
    }

    func cancelWeeklyReport() {
        UNUserNotificationCenter.current()
            .removePendingNotificationRequests(withIdentifiers: ["soda.weeklyReport"])
    }
    func addDownload(_ song: Song) {
        let isNew = !downloads.contains { $0.id == song.id }
        downloads.removeAll { $0.id == song.id }
        downloads.insert(song, at: 0); save()
        if isNew {
            SodaEventStore.shared.record(.downloadCompleted, song: song,
                                         source: "library")
        }
    }
    /// Replace a downloaded / local entry in place (metadata
    /// enrichment) without changing its position.
    func updateDownload(_ song: Song) {
        // Enrichment can rename a local song (file-name title to
        // real title), which changes its id; the file handle is
        // the stable identity for downloaded / local entries.
        let i = downloads.firstIndex(where: { $0.id == song.id })
            ?? downloads.firstIndex(where: {
                $0.platform == song.platform && $0.handle == song.handle
            })
        guard let i else { return }
        downloads[i] = song; save()
    }
    func deleteDownload(_ song: Song) {
        let fileName = song.localFile.map { ($0 as NSString).lastPathComponent }
        let shared = downloads.contains {
            $0.id != song.id
                && $0.localFile.map { ($0 as NSString).lastPathComponent } == fileName
        }
        if !shared, let url = song.localFileURL {
            try? FileManager.default.removeItem(at: url)
        }
        downloads.removeAll { $0.id == song.id }
        func strip(_ songs: inout [Song]) {
            for i in songs.indices where songs[i].id == song.id {
                songs[i].localFile = nil
            }
        }
        strip(&liked); strip(&recent)
        for i in playlists.indices { strip(&playlists[i].songs) }
        for i in stats.indices where stats[i].song.id == song.id {
            stats[i].song.localFile = nil
        }
        save()
    }
}

extension Library {
    static func dayKey() -> String {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Date())
    }
    var totalPlays: Int { stats.reduce(0) { $0 + $1.count } }
    var topSongs: [PlayStat] { Array(stats.sorted { $0.count > $1.count }.prefix(10)) }
    var topArtists: [(String, Int)] {
        var map: [String: Int] = [:]
        for stat in stats { map[stat.song.artist, default: 0] += stat.count }
        return Array(map.sorted { $0.value > $1.value }.prefix(5)).map { ($0.key, $0.value) }
    }
    var todayCount: Int { todayKey == Self.dayKey() ? todayPlays : 0 }
}

// MARK: - 歌单数据导出 / 导入

struct SodaBackup: Codable {
    var app: String = "Soda"
    var version: Int = 1
    var exportedAt: String = ""
    var liked: [Song] = []
    var playlists: [Playlist] = []
    var recent: [Song] = []
    var stats: [PlayStat] = []
    /// Favourited artists / albums and the dated records DNA,
    /// Memories and Insights read. Optional so v1/v2 files
    /// written before these fields existed still decode; a
    /// restore that dropped them would silently erase the
    /// profile the backup was made to keep.
    var favouriteArtists: [ArtistHit]? = nil
    var favouriteAlbums: [AlbumHit]? = nil
    var playDays: [String: Int]? = nil
    var playHours: [String: Int]? = nil
    var playHistory: [PlayHistoryEntry]? = nil
    /// 4.0 intelligence records: event stream, recommendation
    /// feedback, mood preferences, smart rules, radio history.
    /// Optional so older files still decode.
    var events: [SodaEvent]? = nil
    var feedback: SodaFeedback? = nil
    var moodPrefs: SodaMoodPrefs? = nil
    var smartRules: [SodaSmartRule]? = nil
    var radioHistory: [SodaRadioHistoryEntry]? = nil
    /// SHA-256 of the backup encoded without this field (v2+).
    /// Absent in v1 files, which still import.
    var checksum: String? = nil

    enum CodingKeys: String, CodingKey {
        case app, version, exportedAt, liked, playlists, recent, stats, checksum
        case favouriteArtists, favouriteAlbums, playDays, playHours, playHistory
        case events, feedback, moodPrefs, smartRules, radioHistory
    }
    init(exportedAt: String, liked: [Song], playlists: [Playlist],
         recent: [Song], stats: [PlayStat]) {
        self.exportedAt = exportedAt; self.liked = liked
        self.playlists = playlists; self.recent = recent; self.stats = stats
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        app = try c.decodeIfPresent(String.self, forKey: .app) ?? "Soda"
        version = try c.decodeIfPresent(Int.self, forKey: .version) ?? 1
        exportedAt = try c.decodeIfPresent(String.self, forKey: .exportedAt) ?? ""
        liked = try c.decodeIfPresent([Song].self, forKey: .liked) ?? []
        playlists = try c.decodeIfPresent([Playlist].self, forKey: .playlists) ?? []
        recent = try c.decodeIfPresent([Song].self, forKey: .recent) ?? []
        stats = try c.decodeIfPresent([PlayStat].self, forKey: .stats) ?? []
        favouriteArtists = try c.decodeIfPresent([ArtistHit].self, forKey: .favouriteArtists)
        favouriteAlbums = try c.decodeIfPresent([AlbumHit].self, forKey: .favouriteAlbums)
        playDays = try c.decodeIfPresent([String: Int].self, forKey: .playDays)
        playHours = try c.decodeIfPresent([String: Int].self, forKey: .playHours)
        playHistory = try c.decodeIfPresent([PlayHistoryEntry].self, forKey: .playHistory)
        events = try c.decodeIfPresent([SodaEvent].self, forKey: .events)
        feedback = try c.decodeIfPresent(SodaFeedback.self, forKey: .feedback)
        moodPrefs = try c.decodeIfPresent(SodaMoodPrefs.self, forKey: .moodPrefs)
        smartRules = try c.decodeIfPresent([SodaSmartRule].self, forKey: .smartRules)
        radioHistory = try c.decodeIfPresent([SodaRadioHistoryEntry].self, forKey: .radioHistory)
        checksum = try c.decodeIfPresent(String.self, forKey: .checksum)
    }

    /// Checksum over the canonical encoding with the checksum
    /// field cleared, so export and import hash the same bytes.
    func computedChecksum() -> String? {
        var copy = self
        copy.checksum = nil
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(copy) else { return nil }
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    var checksumIsValid: Bool {
        guard let checksum else { return true }
        return computedChecksum() == checksum.lowercased()
    }
}

struct SodaImportResult {
    var newPlaylists: Int
    var newSongs: Int
    var newLiked: Int
    var newStats: Int
    var summary: String {
        "导入完成：新增歌单 \(newPlaylists) 个，新增歌曲 \(newSongs) 首（我喜欢新增 \(newLiked) 首），听歌记录合并 \(newStats) 首。现有数据没有被覆盖。"
    }
}

enum SodaBackupError: LocalizedError {
    case notSodaBackup
    case unsupportedVersion(Int)
    case damaged
    var errorDescription: String? {
        switch self {
        case .notSodaBackup: return "这个文件不是 Soda 的歌单备份，导入不了。"
        case .unsupportedVersion(let v): return "备份文件版本是 v\(v)，比当前 Soda 支持的更新，请先更新 Soda 再导入。"
        case .damaged: return "备份文件损坏或格式不对，导入不了，现有数据没动。"
        }
    }
}

extension Library {
    func exportBackupData() throws -> Data {
        let f = ISO8601DateFormatter()
        // Local file references do not travel with the backup;
        // exporting them points the other phone at missing or
        // wrong files.
        func clean(_ songs: [Song]) -> [Song] {
            songs.map { var s = $0; s.localFile = nil; return s }
        }
        let cleanPlaylists = playlists.map {
            var p = $0; p.coverFile = nil; p.songs = clean(p.songs); return p
        }
        let cleanStats = stats.map {
            PlayStat(song: clean([$0.song])[0], count: $0.count, lastMS: $0.lastMS)
        }
        var backup = SodaBackup(exportedAt: f.string(from: Date()),
                                liked: clean(liked), playlists: cleanPlaylists,
                                recent: clean(recent), stats: cleanStats)
        backup.favouriteArtists = favouriteArtists
        backup.favouriteAlbums = favouriteAlbums
        backup.playDays = playDays
        backup.playHours = playHours
        backup.playHistory = playHistory.map {
            PlayHistoryEntry(song: clean([$0.song])[0], day: $0.day)
        }
        backup.events = SodaEventStore.shared.events
        backup.feedback = SodaFeedbackStore.shared.feedback
        backup.moodPrefs = SodaMoodPrefsStore.shared.prefs
        backup.smartRules = SodaSmartRuleStore.shared.rules
        backup.radioHistory = SodaRadioHistoryStore.shared.entries
        backup.version = 2
        backup.checksum = backup.computedChecksum()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(backup)
    }

    func exportBackupFile() throws -> URL {
        let f = DateFormatter(); f.dateFormat = "yyyyMMdd-HHmm"
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("Soda歌单备份-\(f.string(from: Date())).json")
        try exportBackupData().write(to: url, options: .atomic)
        return url
    }


    /// Read a backup without applying it: counts, conflicts with
    /// same-named playlists and checksum state for the confirm UI.
    func previewBackup(data: Data) throws -> SodaBackupPreview {
        guard data.count <= 32 * 1024 * 1024 else { throw SodaBackupError.damaged }
        var payload = data
        if payload.starts(with: [0xEF, 0xBB, 0xBF]) { payload = payload.dropFirst(3) }
        let backup: SodaBackup
        do {
            backup = try JSONDecoder().decode(SodaBackup.self, from: payload)
        } catch {
            throw SodaBackupError.damaged
        }
        guard backup.app == "Soda" else { throw SodaBackupError.notSodaBackup }
        guard backup.version <= 2 else { throw SodaBackupError.unsupportedVersion(backup.version) }
        let existingNames = Set(playlists.map(\.name))
        let conflicts = backup.playlists.map(\.name).filter { existingNames.contains($0) }
        let newLiked = backup.liked.filter { !likedIDs.contains($0.id) }.count
        return SodaBackupPreview(
            version: backup.version,
            exportedAt: backup.exportedAt,
            likedCount: backup.liked.count,
            playlistCount: backup.playlists.count,
            playlistSongCount: backup.playlists.reduce(0) { $0 + $1.songs.count },
            recentCount: backup.recent.count,
            statsCount: backup.stats.count,
            newLikedCount: newLiked,
            favouriteArtistCount: backup.favouriteArtists?.count ?? 0,
            favouriteAlbumCount: backup.favouriteAlbums?.count ?? 0,
            conflictingPlaylists: conflicts,
            checksumPresent: backup.checksum != nil,
            checksumValid: backup.checksumIsValid)
    }

    @discardableResult
    func importBackup(data: Data, strategy: SodaBackupStrategy = .merge) throws -> SodaImportResult {
        guard data.count <= 32 * 1024 * 1024 else { throw SodaBackupError.damaged }
        // Files passed through chat apps can gain a UTF-8 BOM,
        // which JSONDecoder rejects outright.
        var payload = data
        if payload.starts(with: [0xEF, 0xBB, 0xBF]) { payload = payload.dropFirst(3) }
        let backup: SodaBackup
        do {
            backup = try JSONDecoder().decode(SodaBackup.self, from: payload)
        } catch {
            throw SodaBackupError.damaged
        }
        guard backup.app == "Soda" else { throw SodaBackupError.notSodaBackup }
        guard backup.version <= 2 else { throw SodaBackupError.unsupportedVersion(backup.version) }
        guard backup.checksumIsValid else { throw SodaBackupError.damaged }

        // Imported file references are untrusted: strip them so
        // nothing imported can point at local files.
        func clean(_ songs: [Song]) -> [Song] {
            songs.map { var s = $0; s.localFile = nil; return s }
        }
        let incomingLiked = clean(backup.liked)
        let incomingRecent = clean(backup.recent)
        let incomingPlaylists = backup.playlists.map {
            var p = $0; p.coverFile = nil; p.songs = clean(p.songs); return p
        }
        let incomingStats = backup.stats.map {
            PlayStat(song: clean([$0.song])[0], count: $0.count, lastMS: $0.lastMS)
        }

        if strategy == .replaceCollections {
            // Liked and playlists become the backup's; recent and
            // play stats still merge below so history is not lost.
            liked = []
            likedIDs = []
            playlists = []
        }

        var newSongs = 0
        var newLiked = 0
        for song in incomingLiked where !likedIDs.contains(song.id) {
            liked.append(song); likedIDs.insert(song.id)
            newLiked += 1; newSongs += 1
        }

        var newPlaylists = 0
        for incoming in incomingPlaylists {
            if let i = playlists.firstIndex(where: { $0.name == incoming.name }) {
                var seen = Set(playlists[i].songs.map(\.id))
                for song in incoming.songs where seen.insert(song.id).inserted {
                    playlists[i].songs.append(song); newSongs += 1
                }
            } else {
                var playlist = incoming
                if playlists.contains(where: { $0.id == playlist.id }) {
                    playlist.id = UUID().uuidString
                }
                // 去掉歌单内重复歌曲
                var seen = Set<String>()
                playlist.songs = playlist.songs.filter { seen.insert($0.id).inserted }
                newSongs += playlist.songs.count
                playlists.append(playlist)
                newPlaylists += 1
            }
        }

        let recentIDs = Set(recent.map(\.id))
        let extraRecent = incomingRecent.filter { !recentIDs.contains($0.id) }
        recent = Array((recent + extraRecent).prefix(200))

        var newStats = 0
        var statIndex: [String: Int] = [:]
        for (i, stat) in stats.enumerated() where statIndex[stat.song.id] == nil {
            statIndex[stat.song.id] = i
        }
        for stat in incomingStats {
            if let i = statIndex[stat.song.id] {
                stats[i].count = max(stats[i].count, stat.count)
                stats[i].lastMS = max(stats[i].lastMS, stat.lastMS)
            } else {
                statIndex[stat.song.id] = stats.count
                stats.append(stat); newStats += 1
            }
        }

        // Favourites and dated records merge like stats do:
        // union / per-key max, so restoring the same backup
        // twice never doubles a day or duplicates a favourite.
        // 以备份为准 replaces favourites with the backup's when
        // the file carries them; older files leave them alone.
        if let incoming = backup.favouriteArtists {
            if strategy == .replaceCollections {
                favouriteArtists = incoming
            } else {
                let known = Set(favouriteArtists.map(\.id))
                favouriteArtists += incoming.filter { !known.contains($0.id) }
            }
        }
        if let incoming = backup.favouriteAlbums {
            if strategy == .replaceCollections {
                favouriteAlbums = incoming
            } else {
                let known = Set(favouriteAlbums.map(\.id))
                favouriteAlbums += incoming.filter { !known.contains($0.id) }
            }
        }
        for (day, count) in backup.playDays ?? [:] {
            playDays[day] = max(playDays[day] ?? 0, count)
        }
        for (hour, count) in backup.playHours ?? [:] {
            playHours[hour] = max(playHours[hour] ?? 0, count)
        }
        if let incoming = backup.playHistory {
            var known = Set(playHistory.map { $0.day + "|" + $0.song.id })
            for entry in incoming
            where known.insert(entry.day + "|" + entry.song.id).inserted {
                playHistory.append(PlayHistoryEntry(
                    song: clean([entry.song])[0], day: entry.day))
            }
            playHistory.sort { $0.day < $1.day }
            if playHistory.count > 3000 {
                playHistory = Array(playHistory.suffix(3000))
            }
        }

        // Intelligence records merge idempotently: events and
        // rules by id, feedback by union, so restoring twice
        // never doubles anything.
        if let incoming = backup.events {
            SodaEventStore.shared.mergeRestored(incoming)
        }
        if let incoming = backup.feedback {
            SodaFeedbackStore.shared.mergeRestored(incoming)
        }
        if let incoming = backup.moodPrefs {
            SodaMoodPrefsStore.shared.mergeRestored(incoming)
        }
        if let incoming = backup.smartRules {
            SodaSmartRuleStore.shared.mergeRestored(incoming)
        }
        if let incoming = backup.radioHistory {
            SodaRadioHistoryStore.shared.mergeRestored(incoming)
        }

        save()
        return SodaImportResult(newPlaylists: newPlaylists, newSongs: newSongs,
                                newLiked: newLiked, newStats: newStats)
    }
}

extension Library {
    /// Plays in the last 7 days from real daily records.
    var weekPlays: Int {
        let cal = Calendar.current
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return (0..<7).reduce(0) { sum, back in
            guard let day = cal.date(byAdding: .day, value: -back, to: Date()) else { return sum }
            return sum + (playDays[f.string(from: day)] ?? 0)
        }
    }
    var backupDue: Bool {
        guard !liked.isEmpty || !playlists.isEmpty else { return false }
        let last = UserDefaults.standard.double(forKey: "soda.lastBackupExport")
        return last == 0 || Date().timeIntervalSince1970 - last > 30 * 24 * 3600
    }
    /// Weekly report push every Monday 9:00, real numbers.
    func scheduleWeeklyReport() {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            Task { @MainActor in
                // The body is frozen at schedule time and repeats
                // weekly, so it must not carry this week's numbers.
                let content = UNMutableNotificationContent()
                content.title = "听歌周报"
                content.body = "上周的听歌报告好了，点开看看。"
                content.sound = .default
                var when = DateComponents(); when.weekday = 2; when.hour = 9; when.minute = 0
                let trigger = UNCalendarNotificationTrigger(dateMatching: when, repeats: true)
                let request = UNNotificationRequest(identifier: "soda.weeklyReport",
                                                    content: content, trigger: trigger)
                center.removePendingNotificationRequests(withIdentifiers: ["soda.weeklyReport"])
                center.add(request)
            }
        }
    }
}
