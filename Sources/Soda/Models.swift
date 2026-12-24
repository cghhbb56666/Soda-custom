import Foundation

extension URL {
    /// ATS is not opened globally: every network address the app
    /// actually loads is upgraded to https at the request entry.
    /// File URLs and already-secure URLs pass through unchanged.
    var httpsUpgraded: URL {
        guard scheme?.lowercased() == "http",
              var parts = URLComponents(url: self, resolvingAgainstBaseURL: false)
        else { return self }
        parts.scheme = "https"
        return parts.url ?? self
    }
    var isLoadableNetworkURL: Bool {
        scheme?.lowercased() == "https" && host != nil
    }
}

enum Platform: String, Codable, CaseIterable {
    case netease, qq, kugou, qishui, bodian, kuwo, migu, spotify, youtube, local
    var name: String {
        switch self {
        case .netease: return "线路一"
        case .qq: return "线路二"
        case .kugou: return "线路三"
        case .qishui: return "线路五"
        case .bodian: return "线路六"
        case .kuwo: return "线路四"
        case .migu: return "线路七"
        case .spotify: return "导入"
        case .youtube: return "导入"
        case .local: return "本地"
        }
    }
    /// Real platform name for the player badge (用户
    /// 2026-12-24：音质旁边显示哪个平台在播）；`name`
    /// above stays the obfuscated line label elsewhere.
    var displayName: String {
        switch self {
        case .netease: return "网易云音乐"
        case .qq: return "QQ音乐"
        case .kugou: return "酷狗音乐"
        case .qishui: return "汽水音乐"
        case .bodian: return "波点音乐"
        case .kuwo: return "酷我音乐"
        case .migu: return "咪咕音乐"
        case .spotify: return "Spotify"
        case .youtube: return "YouTube"
        case .local: return "本地"
        }
    }
}

struct Song: Identifiable, Codable, Equatable, Hashable {
    var id: String { platform.rawValue + ":" + handle + ":" + name }
    var name: String
    var artist: String
    var album: String = ""
    var cover: String? = nil
    var durationMS: Int = 0
    var platform: Platform
    var handle: String
    var mediaMid: String? = nil
    var numericID: String? = nil
    /// Second handle some lines need beside the main one
    /// (the seventh line asks with both ids; dropping this
    /// silently broke every song that carried one).
    var contentID: String? = nil
    var localFile: String? = nil
    /// Local files are stored by file name only: the sandbox
    /// container path changes across reinstalls, so a stored
    /// absolute path points nowhere after the next install and
    /// playback fails even though the file is still there.
    /// Legacy absolute paths resolve by their last component.
    var localFileURL: URL? {
        guard let localFile, !localFile.isEmpty else { return nil }
        let docs = FileManager.default.urls(
            for: .documentDirectory, in: .userDomainMask)[0]
        let name = (localFile as NSString).lastPathComponent
        // File name only: a stored or imported absolute path must
        // never point playback or deletion outside the sandbox.
        let candidates = [
            docs.appendingPathComponent("Downloads").appendingPathComponent(name),
            docs.appendingPathComponent(name),
        ]
        return candidates.first {
            FileManager.default.fileExists(atPath: $0.path)
        } ?? candidates[0]
    }
    var hasLocalFile: Bool {
        guard let url = localFileURL else { return false }
        return FileManager.default.fileExists(atPath: url.path)
    }
    enum CodingKeys: String, CodingKey {
        case name, artist, album, cover, durationMS, platform, handle
        case mediaMid, numericID, contentID, localFile
    }
    var durationText: String {
        let s = max(durationMS / 1000, 0)
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

extension Song {
    // Backups from older builds may lack newer fields; synthesized
    // decoding ignores property defaults and would fail the whole
    // file over one missing key, so decode with fallbacks.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        artist = try c.decodeIfPresent(String.self, forKey: .artist) ?? ""
        album = try c.decodeIfPresent(String.self, forKey: .album) ?? ""
        cover = try c.decodeIfPresent(String.self, forKey: .cover)
        durationMS = try c.decodeIfPresent(Int.self, forKey: .durationMS) ?? 0
        platform = ((try? c.decodeIfPresent(Platform.self, forKey: .platform)) ?? nil) ?? .local
        handle = try c.decodeIfPresent(String.self, forKey: .handle) ?? ""
        mediaMid = try c.decodeIfPresent(String.self, forKey: .mediaMid)
        numericID = try c.decodeIfPresent(String.self, forKey: .numericID)
        contentID = try c.decodeIfPresent(String.self, forKey: .contentID)
        localFile = try c.decodeIfPresent(String.self, forKey: .localFile)
    }
}

struct Playlist: Identifiable, Codable, Equatable {
    var id: String = UUID().uuidString
    var name: String
    var songs: [Song] = []
    /// Custom cover image file name under Documents/playlist-covers.
    var coverFile: String? = nil
    /// Songs the source listed but import could not read; only set
    /// on a freshly imported playlist, nil for stored ones.
    var importDropped: Int? = nil
    /// Creator / description / creation time (milliseconds) when
    /// the source carried them; absent in older stores and in
    /// playlists created on this phone.
    var creator: String? = nil
    var description: String? = nil
    var createdAt: Int? = nil
    enum CodingKeys: String, CodingKey {
        case id, name, songs, coverFile, importDropped
        case creator, description, createdAt
    }
    init(id: String = UUID().uuidString, name: String, songs: [Song] = [],
         coverFile: String? = nil, importDropped: Int? = nil,
         creator: String? = nil, description: String? = nil,
         createdAt: Int? = nil) {
        self.id = id; self.name = name; self.songs = songs
        self.coverFile = coverFile; self.importDropped = importDropped
        self.creator = creator; self.description = description
        self.createdAt = createdAt
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(String.self, forKey: .id) ?? UUID().uuidString
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        songs = try c.decodeIfPresent([Song].self, forKey: .songs) ?? []
        coverFile = try c.decodeIfPresent(String.self, forKey: .coverFile)
        importDropped = try c.decodeIfPresent(Int.self, forKey: .importDropped)
        creator = try c.decodeIfPresent(String.self, forKey: .creator)
        description = try c.decodeIfPresent(String.self, forKey: .description)
        createdAt = try c.decodeIfPresent(Int.self, forKey: .createdAt)
    }
}

enum Quality: String, CaseIterable, Identifiable {
    case master = "master", hires = "flac24bit", lossless = "flac", high = "320k", standard = "128k"
    var id: String { rawValue }
    var name: String {
        switch self {
        case .master: return "母带"
        case .hires: return "Hi-Res"
        case .lossless: return "无损"
        case .high: return "高音质"
        case .standard: return "标准"
        }
    }
    var detail: String {
        switch self {
        case .master: return "超清母带"
        case .hires: return "FLAC 24bit"
        case .lossless: return "FLAC 无损"
        case .high: return "320k"
        case .standard: return "128k"
        }
    }
}

// Codable so a favourited artist / album survives relaunch in
// the library store; the fields are all plain values. The
// trailing fields are optional with defaults, so stores written
// before they existed still decode (synthesized decoding reads
// optionals with decodeIfPresent) and old call sites compile.
struct ArtistHit: Identifiable, Equatable, Codable {
    var id: String; var name: String; var cover: String?; var detail: String
    /// Other names the source lists for this artist, when it
    /// carries any; never invented.
    var alias: String? = nil
    /// Short biography from the source, when it carries one.
    var bio: String? = nil
}
struct AlbumHit: Identifiable, Equatable, Codable {
    var id: String; var name: String; var artist: String; var cover: String?; var detail: String
    /// Release time in milliseconds, when the source carries it.
    var publishTime: Int? = nil
    /// Album kind as the source names it, when it carries one.
    var type: String? = nil
}
struct PlaylistHit: Identifiable, Equatable, Codable {
    var id: String; var name: String; var cover: String?; var detail: String
    var creator: String? = nil
    var description: String? = nil
    /// Creation time in milliseconds, when the source carries it.
    var createdAt: Int? = nil
}
struct SongComment: Identifiable, Equatable {
    var id: String; var nickname: String; var avatar: String?
    var content: String; var liked: Int; var timeMS: Int
    var timeText: String {
        let d = Date(timeIntervalSince1970: Double(timeMS) / 1000)
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }
}
struct PlayStat: Codable, Equatable {
    var song: Song; var count: Int; var lastMS: Int
    enum CodingKeys: String, CodingKey { case song, count, lastMS }
    init(song: Song, count: Int, lastMS: Int) {
        self.song = song; self.count = count; self.lastMS = lastMS
    }
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        song = try c.decode(Song.self, forKey: .song)
        count = try c.decodeIfPresent(Int.self, forKey: .count) ?? 0
        lastMS = try c.decodeIfPresent(Int.self, forKey: .lastMS) ?? 0
    }
}
