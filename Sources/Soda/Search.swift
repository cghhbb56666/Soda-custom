import Foundation
import AVFoundation

enum SodaError: LocalizedError, Equatable {
    case message(String)
    /// No route to the network at all (airplane mode, DNS,
    /// connection refused): retrying immediately will not help.
    case offline
    case timeout
    /// The service answered with an HTTP error status.
    case server(Int)
    /// The service answered, but not with data we can read.
    case invalidData

    var errorDescription: String? {
        switch self {
        case .message(let m): return m
        case .offline: return "网络不可用，检查连接后重试"
        case .timeout: return "请求超时，稍后重试"
        case .server(let code): return "服务暂时不可用（\(code)）"
        case .invalidData: return "数据无法识别"
        }
    }

    /// Short label for a partial-failure banner.
    var failureLabel: String {
        switch self {
        case .offline: return "网络不可用"
        case .timeout: return "请求超时"
        case .server: return "服务暂时不可用"
        case .invalidData: return "数据无法识别"
        case .message: return "搜索失败"
        }
    }

    /// Classify a transport error. Cancellation stays
    /// cancellation; anything unrecognised keeps its message.
    static func from(_ error: Error) -> Error {
        if error is CancellationError { return error }
        if let soda = error as? SodaError { return soda }
        guard let urlError = error as? URLError else { return error }
        switch urlError.code {
        case .timedOut:
            return SodaError.timeout
        case .notConnectedToInternet, .networkConnectionLost,
             .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed,
             .internationalRoamingOff, .dataNotAllowed:
            return SodaError.offline
        case .cancelled:
            return CancellationError()
        default:
            return error
        }
    }
}

enum Net {
    // Dedicated session: connection reuse across the three search hosts,
    // no waiting for connectivity, small response cache for repeat searches.
    static let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.waitsForConnectivity = false
        config.timeoutIntervalForRequest = 6
        config.timeoutIntervalForResource = 10
        config.httpMaximumConnectionsPerHost = 6
        config.urlCache = URLCache(memoryCapacity: 8 << 20, diskCapacity: 32 << 20)
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config)
    }()
    static func json(_ url: URL, method: String = "GET", body: Data? = nil,
                     headers: [String: String] = [:], timeout: TimeInterval = 8) async throws -> [String: Any] {
        var req = URLRequest(url: url.httpsUpgraded, timeoutInterval: timeout)
        req.httpMethod = method; req.httpBody = body
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15", forHTTPHeaderField: "User-Agent")
        for (k, v) in NativeSourceConfig.current.headers["net"] ?? [:] {
            req.setValue(v, forHTTPHeaderField: k)
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw SodaError.from(error)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SodaError.server(http.statusCode)
        }
        if let obj = try? JSONSerialization.jsonObject(with: data),
           let dict = obj as? [String: Any] { return dict }
        // Some QQ legacy endpoints answer JSONP or prefix while(1);
        guard var text = String(data: data, encoding: .utf8) else {
            throw SodaError.invalidData
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("while(1);") { text = String(text.dropFirst("while(1);".count)) }
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"),
              let obj = try? JSONSerialization.jsonObject(with: Data(text[start...end].utf8)),
              let dict = obj as? [String: Any] else { throw SodaError.invalidData }
        return dict
    }
    static func text(_ url: URL, headers: [String: String] = [:],
                     timeout: TimeInterval = 12) async throws -> String {
        var req = URLRequest(url: url.httpsUpgraded, timeoutInterval: timeout)
        req.setValue("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/120 Safari/537.36",
                     forHTTPHeaderField: "User-Agent")
        for (k, v) in NativeSourceConfig.current.headers["netText"] ?? [:] {
            req.setValue(v, forHTTPHeaderField: k)
        }
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: req)
        } catch {
            throw SodaError.from(error)
        }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw SodaError.server(http.statusCode)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw SodaError.invalidData
        }
        return text
    }
    static func dict(_ v: Any?) -> [String: Any] { v as? [String: Any] ?? [:] }
    static func list(_ v: Any?) -> [[String: Any]] { v as? [[String: Any]] ?? [] }
    static func str(_ v: Any?) -> String {
        if let s = v as? String { return s }
        if let n = v as? NSNumber { return n.stringValue }
        return ""
    }
    static func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? Int(str(v)) ?? 0 }
    static func url(_ base: String, _ query: [(String, String)]) -> URL {
        // Published extra parameters for this endpoint merge over
        // the built-in ones, so a parameter change needs no package.
        let config = NativeSourceConfig.current
        let key = config.endpoints.first { $0.value == base }?.key
        var order: [String] = []
        var values: [String: String] = [:]
        for (name, value) in query + (key.map { config.extraQuery($0) } ?? []) {
            if values[name] == nil { order.append(name) }
            values[name] = value
        }
        // A malformed configured endpoint must not crash the
        // search: fall back to the bare base, then to an inert
        // address the request layer will simply fail on.
        guard var c = URLComponents(string: base) else {
            return URL(string: base) ?? URL(string: "https://invalid.invalid/")!
        }
        c.queryItems = order.map { URLQueryItem(name: $0, value: values[$0]) }
        return c.url ?? URL(string: base)
            ?? URL(string: "https://invalid.invalid/")!
    }
}

struct SearchPage {
    var songs: [Song] = []
    var failedPlatforms: [String] = []
    /// Why the failed lines failed, when they share one cause
    /// (offline, timeout, …), so the banner can say more than
    /// a bare failure. Nil when nothing failed or causes differ.
    var failureSummary: String? = nil
    var hasMore = false
    /// Next page to request per platform name; -1 means that platform is
    /// exhausted. A failed platform keeps its page so retrying load-more
    /// never skips a page of its results.
    var nextPages: [String: Int] = [:]
}

struct PlatformPage {
    var songs: [Song] = []
    var rawCount = 0
    var total = 0
}

enum SearchService {
    private static var cache: [String: (Date, [Song])] = [:]
    private static let cacheLock = NSLock()
    static var pageSize: Int {
        min(100, max(5, NativeSourceConfig.current.number("searchPageSize", 30)))
    }

    static func cached(_ keyword: String) -> [Song]? {
        cacheLock.lock(); defer { cacheLock.unlock() }
        guard let hit = cache[keyword.lowercased()],
              Date().timeIntervalSince(hit.0) < TimeInterval(NativeSourceConfig.current.number("searchCacheSeconds", 300)) else { return nil }
        return hit.1
    }

    /// One page across all platforms. A platform that fails is named in
    /// failedPlatforms and the partial result is never cached, so a retry
    /// can still return the full list.
    static func searchPage(_ keyword: String, page: Int,
                           onPartial: (@Sendable ([Song]) -> Void)? = nil) async -> SearchPage {
        let config = NativeSourceConfig.current
        let names = ["wy": "线路一", "tx": "线路二", "kg": "线路三"]
        var pages: [String: Int] = [:]
        for line in config.list("searchOrder", ["tx", "wy", "kg"])
        where config.isEnabled(line) && config.isEnabled("search" + line.prefix(1).uppercased() + line.dropFirst()) {
            if let name = names[line] { pages[name] = page }
        }
        return await searchPage(keyword, pages: pages, onPartial: onPartial)
    }

    /// One page per platform, each at its own page number. Platforms marked
    /// -1 are exhausted and skipped; a platform that fails keeps its page
    /// number in nextPages so the next load-more retries the same page
    /// instead of silently skipping those songs. Partial results are never
    /// cached, so a retry can still return the full list.
    static func searchPage(_ keyword: String, pages: [String: Int],
                           onPartial: (@Sendable ([Song]) -> Void)? = nil) async -> SearchPage {
        let firstPage = pages.values.allSatisfy { $0 == 0 }
        if firstPage, let hit = cached(keyword) {
            // Show the cached page at once, then still fetch:
            // returning it as the final answer presented stale
            // results as fresh, cleared real failures and
            // claimed more pages even when every line was done.
            onPartial?(hit)
        }
        var groups: [[Song]] = []
        var failed: [String] = []
        var failureLabels: [String] = []
        var nextPages: [String: Int] = [:]
        await withTaskGroup(
            of: (String, Int, PlatformPage?, String?).self) { group in
            for (name, page) in pages where page >= 0 {
                group.addTask {
                    do {
                        let result: PlatformPage
                        switch name {
                        case "线路一":
                            result = try await neteasePage(keyword, page: page)
                        case "线路二":
                            result = try await qqPage(keyword, page: page)
                        default:
                            result = try await kugouPage(keyword, page: page)
                        }
                        return (name, page, result, nil)
                    } catch {
                        let classified = SodaError.from(error)
                        let label = (classified as? SodaError)?.failureLabel
                            ?? "搜索失败"
                        return (name, page, nil, label)
                    }
                }
            }
            for await (name, page, result, failureLabel) in group {
                if let result {
                    // hasMore is judged on the raw count before filtering,
                    // and on the platform total when it reports one, so a
                    // page with a few unusable rows does not end the list.
                    let fetched = (page + 1) * pageSize
                    let exhausted = result.rawCount < pageSize ||
                        (result.total > 0 && fetched >= result.total)
                    nextPages[name] = exhausted ? -1 : page + 1
                    if !result.songs.isEmpty { groups.append(result.songs); onPartial?(merge(groups)) }
                } else {
                    failed.append(name)
                    if let failureLabel { failureLabels.append(failureLabel) }
                    nextPages[name] = page
                }
            }
        }
        for (name, page) in pages where page < 0 { nextPages[name] = -1 }
        // A cancelled search reports nothing and caches nothing;
        // the caller has already moved to a newer keyword.
        if Task.isCancelled {
            return SearchPage(songs: [], failedPlatforms: [],
                              hasMore: false, nextPages: [:])
        }
        let out = merge(groups)
        if firstPage, failed.isEmpty, !out.isEmpty {
            cacheLock.lock()
            cache[keyword.lowercased()] = (Date(), out)
            // Bound the cache: one entry per keyword ever
            // searched grew without limit over a long session.
            while cache.count > 40,
                  let oldest = cache.min(by: { $0.value.0 < $1.value.0 }) {
                cache.removeValue(forKey: oldest.key)
            }
            cacheLock.unlock()
        }
        let hasMore = nextPages.values.contains { $0 >= 0 }
        let summary = !failureLabels.isEmpty
            && Set(failureLabels).count == 1 ? failureLabels[0] : nil
        return SearchPage(songs: out, failedPlatforms: failed.sorted(),
                          failureSummary: summary,
                          hasMore: hasMore, nextPages: nextPages)
    }

    static func searchAll(_ keyword: String,
                          onPartial: (@Sendable ([Song]) -> Void)? = nil) async -> [Song] {
        await searchPage(keyword, page: 0, onPartial: onPartial).songs
    }

    /// Real hot search keywords, ranked as the service returns
    /// them. Empty on any failure so the search page simply hides
    /// the section instead of inventing words.
    static func hotKeywords() async -> [String] {
        guard NativeSourceConfig.current.isEnabled("hot") else { return [] }
        let url = Net.url(NativeSourceConfig.current.endpoint("hot", "https://music.163.com/api/search/hot"),
                          [("type", "1111")])
        guard let json = try? await Net.json(
            url, headers: NativeSourceConfig.current.mergedHeaders("wy"), timeout: NativeSourceConfig.current.timeout("search", 5))
        else { return [] }
        var seen = Set<String>()
        return Net.list(Net.dict(json["result"])["hots"])
            .map { Net.str($0["first"]) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    /// QQ songs first, then NetEase, then KuGou, each platform keeping
    /// its own relevance order. Groups arrive in finish order, so sort
    /// by platform priority before concatenating; a partial result that
    /// gains the QQ group later moves QQ to the top.
    private static func merge(_ groups: [[Song]]) -> [Song] {
        func priority(_ group: [Song]) -> Int {
            let order = NativeSourceConfig.current.list(
                "searchOrder", ["tx", "wy", "kg"])
            let key: String
            switch group.first?.platform {
            case .qq: key = "tx"
            case .netease: key = "wy"
            default: key = "kg"
            }
            return order.firstIndex(of: key) ?? order.count
        }
        var seen = Set<String>(); var out: [Song] = []
        for group in groups.sorted(by: { priority($0) < priority($1) }) {
            for song in group where seen.insert(song.id).inserted { out.append(song) }
        }
        return out
    }

    static func netease(_ keyword: String, page: Int = 0) async throws -> [Song] {
        try await neteasePage(keyword, page: page).songs
    }

    static func neteasePage(_ keyword: String, page: Int = 0) async throws -> PlatformPage {
        let url = Net.url(NativeSourceConfig.current.endpoint("wySearch", "https://music.163.com/api/cloudsearch/pc"),
                          [("s", keyword), ("type", "1"), ("offset", "\(page * pageSize)"), ("limit", "\(pageSize)")])
        let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"), timeout: NativeSourceConfig.current.timeout("search", 5))
        let songs = Net.list(Net.dict(json["result"])["songs"])
        let mapped = songs.map { item in
            let artists = Net.list(item["artists"].map { $0 } ?? item["ar"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let album = Net.dict(item["album"] ?? item["al"])
            return Song(name: Net.str(item["name"]), artist: artists, album: Net.str(album["name"]),
                        cover: Net.str(album["picUrl"]).isEmpty ? nil : Net.str(album["picUrl"]),
                        durationMS: Net.int(item["duration"] ?? item["dt"]), platform: .netease, handle: Net.str(item["id"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
        return PlatformPage(songs: mapped, rawCount: songs.count,
                            total: Net.int(Net.dict(json["result"])["songCount"]))
    }

    static func qq(_ keyword: String, page: Int = 0) async throws -> [Song] {
        try await qqPage(keyword, page: page).songs
    }

    static func qqPage(_ keyword: String, page: Int = 0) async throws -> PlatformPage {
        // Primary: musicu Lite search (search_type 7). The legacy
        // search_for_qq_cp endpoint now answers HTTP 500 / empty for
        // anonymous requests, which silently dropped every QQ song;
        // Lite answers anonymously on mobile and datacenter networks.
        // Lite answering at all settles it, even with no songs:
        // the legacy endpoint now answers HTTP 500 anonymously,
        // so falling through on an empty page turned "no match"
        // into a line failure. Only a Lite error falls through.
        do {
            return try await qqLitePage(keyword, page: page)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            guard NativeSourceConfig.current.isEnabled("legacySearch") else {
                throw SodaError.message("搜索失败")
            }
            // fall through to the legacy endpoint
        }
        // Fallback: legacy endpoint with the QQMusic client identity.
        let url = Net.url(NativeSourceConfig.current.endpoint("qqLegacy", "https://c.y.qq.com/soso/fcgi-bin/search_for_qq_cp"),
                          [("format", "json"), ("w", keyword), ("n", "\(pageSize)"), ("p", "\(page + 1)"), ("t", "0")])
        let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("txLegacy", [
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Mobile/15E148 QQMusic/9.0.5",
            "Cookie": "uin=0; qqmusic_fromtag=66",
        ]), timeout: NativeSourceConfig.current.timeout("search", 5))
        let songNode = Net.dict(Net.dict(json["data"])["song"])
        let list = Net.list(songNode["list"])
        let mapped = list.map { item in
            let artists = Net.list(item["singer"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let albumMid = Net.str(item["albummid"])
            let file = Net.dict(item["file"])
            return Song(name: Net.str(item["songname"]), artist: artists, album: Net.str(item["albumname"]),
                        cover: albumMid.isEmpty ? nil : NativeSourceConfig.current.endpoint("qqCover", "https://y.gtimg.cn/music/photo_new/T002R500x500M000{mid}.jpg").replacingOccurrences(of: "{mid}", with: albumMid),
                        durationMS: Net.int(item["interval"]) * 1000, platform: .qq,
                        handle: Net.str(item["songmid"]),
                        mediaMid: Net.str(file["media_mid"]).isEmpty ? nil : Net.str(file["media_mid"]),
                        numericID: Net.str(item["songid"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
        // An empty QQ page on page 0 is a failure, not "no songs":
        // throwing names QQ in failedPlatforms so it can be retried
        // instead of silently showing only the other platforms.
        if mapped.isEmpty && page == 0 { throw SodaError.message("搜索无结果") }
        return PlatformPage(songs: mapped, rawCount: list.count,
                            total: Net.int(songNode["totalnum"]))
    }

    private static func qqLitePage(_ keyword: String, page: Int) async throws -> PlatformPage {
        let searchID = String(Int64.random(in: 100_000_000_000_000_000...999_999_999_999_999_999))
        let payload: [String: Any] = [
            "comm": ["ct": 11, "cv": "1003006", "v": "1003006", "tmeAppID": "qqmusiclight",
                     "nettype": "NETWORK_WIFI", "udid": "0", "uid": "0"],
            "req_0": ["module": "music.search.SearchCgiService",
                      "method": "DoSearchForQQMusicLite",
                      "param": ["search_id": searchID, "remoteplace": "search.android.keyboard",
                                "query": keyword, "search_type": 7,
                                "num_per_page": pageSize, "page_num": page + 1,
                                "highlight": 0, "nqc_flag": 0, "page_id": 1, "grp": 1]],
        ]
        let body = try JSONSerialization.data(withJSONObject: payload)
        let json = try await Net.json(URL(string: NativeSourceConfig.current.endpoint("musicu", "https://u.y.qq.com/cgi-bin/musicu.fcg"))!,
                                      method: "POST", body: body,
                                      headers: NativeSourceConfig.current.mergedHeaders("txLite", ["Content-Type": "application/json",
                                                "User-Agent": "okhttp/3.14.9",
                                                "Referer": "https://y.qq.com/",
                                                "Cookie": "tmeLoginType=-1"]),
                                      timeout: NativeSourceConfig.current.timeout("qqLite", 6))
        let block = Net.dict(json["req_0"])
        guard Net.int(json["code"]) == 0, Net.int(block["code"]) == 0 else {
            throw SodaError.message("搜索失败")
        }
        let data = Net.dict(block["data"])
        let list = Net.list(Net.dict(data["body"])["item_song"])
        let mapped = list.map { item in
            let artists = Net.list(item["singer"]).map { Net.str($0["name"]) }.joined(separator: " / ")
            let album = Net.dict(item["album"])
            let albumMid = Net.str(album["mid"])
            let file = Net.dict(item["file"])
            let name = Net.str(item["name"]).isEmpty ? Net.str(item["title"]) : Net.str(item["name"])
            return Song(name: name, artist: artists, album: Net.str(album["name"]),
                        cover: albumMid.isEmpty ? nil : NativeSourceConfig.current.endpoint("qqCover", "https://y.gtimg.cn/music/photo_new/T002R500x500M000{mid}.jpg").replacingOccurrences(of: "{mid}", with: albumMid),
                        durationMS: Net.int(item["interval"]) * 1000, platform: .qq,
                        handle: Net.str(item["mid"]),
                        mediaMid: Net.str(file["media_mid"]).isEmpty ? nil : Net.str(file["media_mid"]),
                        numericID: Net.str(item["id"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
        return PlatformPage(songs: mapped, rawCount: list.count,
                            total: Net.int(Net.dict(data["meta"])["sum"]))
    }

    static func kugou(_ keyword: String, page: Int = 0) async throws -> [Song] {
        try await kugouPage(keyword, page: page).songs
    }

    static func kugouPage(_ keyword: String, page: Int = 0) async throws -> PlatformPage {
        let url = Net.url(NativeSourceConfig.current.endpoint("kgSearch", "https://songsearch.kugou.com/song_search_v2"),
                          [("keyword", keyword), ("page", "\(page + 1)"), ("pagesize", "\(pageSize)")])
        let json = try await Net.json(url, timeout: NativeSourceConfig.current.timeout("search", 5))
        let list = Net.list(Net.dict(json["data"])["lists"])
        let mapped = list.map { item in
            var cover = Net.str(item["Image"])
            cover = cover.replacingOccurrences(of: "{size}", with: "400")
            return Song(name: Net.str(item["SongName"]), artist: Net.str(item["SingerName"]),
                        album: Net.str(item["AlbumName"]), cover: cover.isEmpty ? nil : cover,
                        durationMS: Net.int(item["Duration"]) * 1000, platform: .kugou,
                        handle: Net.str(item["FileHash"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
        return PlatformPage(songs: mapped, rawCount: list.count,
                            total: Net.int(Net.dict(json["data"])["total"]))
    }

    // MARK: Playlist import (link or text)
    static func importPlaylist(_ text: String) async throws -> Playlist {
        var trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        // Share text carries a short link (163cn.tv / c6.y.qq.com) with
        // no playlist id in it; follow the redirect first, the final
        // URL carries the id.
        if let rawLink = firstMatch(trimmed, pattern: #"(https?://[^\s]+)"#) {
            // Share text often glues punctuation to the link.
            let link = rawLink.trimmingCharacters(
                in: CharacterSet(charactersIn: "，。；：、）】》」』”’.,;:!?)]}>"))
            if NativeSourceConfig.current.list(
                "shortLinks",
                ["163cn.tv", "c6.y.qq.com", "t.cn", "url.cn",
                 "spotify.link", "v.douyin.com"]
            ).contains(where: { link.contains($0) }) {
            // Only short links need redirect following. Following a
            // full platform link can land on a login/region page and
            // lose the playlist id that was already in the link.
            let resolved = await resolveRedirect(link)
            if resolved != link { trimmed = resolved }
            }
        }
        if trimmed.contains("music.163.com") || trimmed.contains("163cn.tv") {
            guard let id = firstMatch(trimmed, pattern: #"(?<![A-Za-z])id=(\d+)"#) ?? firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID，换个链接试试") }
            return try await neteasePlaylist(id)
        }
        if trimmed.contains("y.qq.com") || trimmed.contains("qq.com") {
            guard let id = firstMatch(trimmed, pattern: #"(?<![A-Za-z])id=(\d+)"#) ?? firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"disstid=(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID，换个链接试试") }
            return try await qqPlaylist(id)
        }
        if trimmed.contains("kugou.com") {
            guard let id = firstMatch(trimmed, pattern: #"special/single/(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"plist/list/(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"specialid=(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID，换个链接试试") }
            return try await kugouPlaylist(id)
        }
        if trimmed.contains("kuwo.cn") || trimmed.contains("bodian") {
            guard let id = firstMatch(trimmed, pattern: #"(?<![A-Za-z])pid=(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"playlist_detail/(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
                    ?? firstMatch(trimmed, pattern: #"(?<![A-Za-z])id=(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID，换个链接试试") }
            return try await kuwoPlaylist(id, bodian: trimmed.contains("bodian"))
        }
        if trimmed.contains("douyin.com/qishui") || trimmed.contains("qishui") {
            guard let id = firstMatch(trimmed, pattern: #"playlist/(\d+)"#)
            else { throw SodaError.message("没找到歌单 ID，换个链接试试") }
            return try await qishuiPlaylist(id)
        }
        if trimmed.contains("migu.cn") {
            // Verified 2026-12-18: the public endpoints answer
            // "request not supported" without a login session, and
            // the share page is an empty app shell. Say so plainly
            // instead of matching the link text as song lines.
            throw SodaError.message("该歌单暂时读不到：公开接口要登录才能读，换个链接或粘贴歌曲文本")
        }
        if trimmed.contains("spotify.com") || trimmed.contains("spotify:") {
            guard let id = firstMatch(trimmed, pattern: #"playlist[/:]([A-Za-z0-9]+)"#)
            else { throw SodaError.message("没找到歌单 ID，换个链接试试") }
            return try await spotifyPlaylist(id)
        }
        if trimmed.contains("youtube.com") || trimmed.contains("youtu.be") {
            guard let id = firstMatch(trimmed, pattern: #"(?<![A-Za-z])list=([A-Za-z0-9_-]+)"#)
            else { throw SodaError.message("没找到歌单 ID，链接里要有 list=") }
            return try await youtubePlaylist(id)
        }
        if trimmed.contains("http://") || trimmed.contains("https://") {
            throw SodaError.message("这个链接暂时认不出来，换一个歌单链接试试")
        }
        // Text lines: "歌名 - 歌手" per line, unified search match.
        let lines = trimmed.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { throw SodaError.message("先粘贴链接或歌曲文本") }
        var songs: [Song] = []
        for line in lines.prefix(100) {
            let results = await searchAll(line)
            if let first = results.first { songs.append(first) }
        }
        guard !songs.isEmpty else { throw SodaError.message("没有匹配到歌曲") }
        return Playlist(name: "导入歌单", songs: songs, importDropped: max(lines.count - songs.count, 0))
    }

    static func neteasePlaylist(_ id: String) async throws -> Playlist {
        // v6 detail carries every trackId; plain detail truncates tracks.
        let url = Net.url(NativeSourceConfig.current.endpoint("wyPlaylist", "https://music.163.com/api/v6/playlist/detail"), [("id", id)])
        let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"))
        let playlist = Net.dict(json["playlist"])
        let ids = Net.list(playlist["trackIds"]).map { Net.str($0["id"]) }.filter { !$0.isEmpty }
        var byID: [String: Song] = [:]
        for chunkStart in stride(from: 0, to: ids.count, by: 200) {
            let chunk = Array(ids[chunkStart..<min(chunkStart + 200, ids.count)])
            let detailURL = Net.url(NativeSourceConfig.current.endpoint("wySongDetail", "https://music.163.com/api/song/detail"),
                                    [("ids", "[" + chunk.joined(separator: ",") + "]")])
            guard let detail = try? await Net.json(detailURL, headers: NativeSourceConfig.current.mergedHeaders("wy")) else { continue }
            for item in Net.list(detail["songs"]) {
                let song = neteaseSong(item)
                if !song.handle.isEmpty { byID[song.handle] = song }
            }
        }
        var songs = ids.compactMap { byID[$0] }
        if songs.isEmpty {
            songs = Net.list(playlist["tracks"]).map(neteaseSong).filter { !$0.handle.isEmpty }
        }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        let name = Net.str(playlist["name"])
        let creator = Net.str(Net.dict(playlist["creator"])["nickname"])
            .trimmingCharacters(in: .whitespaces)
        let description = Net.str(playlist["description"])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let createdAt = Net.int(playlist["createTime"])
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs,
                        importDropped: ids.isEmpty ? nil : max(ids.count - songs.count, 0),
                        creator: creator.isEmpty ? nil : creator,
                        description: description.isEmpty ? nil : description,
                        createdAt: createdAt > 0 ? createdAt : nil)
    }

    static func qqPlaylist(_ id: String) async throws -> Playlist {
        // The legacy cdinfo endpoint answers 404 now; the musicu
        // DissInfo call is what the web player uses.
        var songs: [Song] = []
        var rawCount = 0
        var name = ""
        var begin = 0
        while begin < 2000 {
            let body: [String: Any] = [
                "comm": ["ct": 24, "cv": 0],
                "cdinfo": ["module": "music.srfDissInfo.DissInfo",
                           "method": "CgiGetDiss",
                           "param": ["disstid": Int(id) ?? 0, "enc_host_uin": "",
                                     "tag": 1, "userinfo": 1,
                                     "song_begin": begin, "song_num": 100]],
            ]
            var req = URLRequest(url: URL(string: NativeSourceConfig.current.endpoint("musicu", "https://u.y.qq.com/cgi-bin/musicu.fcg"))!,
                                 timeoutInterval: 12)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            for (field, value) in NativeSourceConfig.current.mergedHeaders("tx") {
                req.setValue(value, forHTTPHeaderField: field)
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
            let (data, _) = try await Net.session.data(for: req)
            guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
            else { throw SodaError.message("歌单为空或无法读取") }
            let cd = Net.dict(Net.dict(root["cdinfo"])["data"])
            if name.isEmpty { name = Net.str(Net.dict(cd["dirinfo"])["title"]) }
            let list = Net.list(cd["songlist"])
            if list.isEmpty { break }
            rawCount += list.count
            songs += list.map { item in
                let artists = Net.list(item["singer"]).map { Net.str($0["name"]) }.joined(separator: " / ")
                let album = Net.dict(item["album"] ?? item["al"])
                let albumMid = Net.str(album["mid"])
                let file = Net.dict(item["file"])
                return Song(name: Net.str(item["title"]).isEmpty ? Net.str(item["name"]) : Net.str(item["title"]),
                            artist: artists, album: Net.str(album["name"]),
                            cover: albumMid.isEmpty ? nil : NativeSourceConfig.current.endpoint("qqCover", "https://y.gtimg.cn/music/photo_new/T002R500x500M000{mid}.jpg").replacingOccurrences(of: "{mid}", with: albumMid),
                            durationMS: Net.int(item["interval"]) * 1000, platform: .qq,
                            handle: Net.str(item["mid"]),
                            mediaMid: Net.str(file["media_mid"]).isEmpty ? nil : Net.str(file["media_mid"]),
                            numericID: Net.str(item["id"]))
            }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
            begin += list.count
            if Net.int(cd["hasmore"]) == 0 { break }
        }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs,
                        importDropped: max(rawCount - songs.count, 0))
    }

    /// KuGou playlist page embeds its songs as a JSON array.
    static func kugouPlaylist(_ id: String) async throws -> Playlist {
        let html = try await Net.text(URL(string: NativeSourceConfig.current.endpoint("kgPlaylist", "https://www.kugou.com/yy/special/single/{id}.html").replacingOccurrences(of: "{id}", with: id))!)
        guard let start = html.range(of: "data=[") else {
            throw SodaError.message("歌单为空或无法读取")
        }
        var depth = 0; var end: String.Index?
        var idx = html.index(before: start.upperBound)
        while idx < html.endIndex {
            let ch = html[idx]
            if ch == "[" { depth += 1 }
            if ch == "]" { depth -= 1; if depth == 0 { end = idx; break } }
            idx = html.index(after: idx)
        }
        guard let end,
              let data = String(html[html.index(before: start.upperBound)...end]).data(using: .utf8),
              let list = (try? JSONSerialization.jsonObject(with: data)) as? [[String: Any]]
        else { throw SodaError.message("歌单为空或无法读取") }
        let songs = list.map { item in
            var cover = Net.str(Net.dict(item["trans_param"])["union_cover"])
            cover = cover.replacingOccurrences(of: "{size}", with: "400")
            let artist = Net.str(item["author_name"]).isEmpty
                ? Net.str(item["singername"]) : Net.str(item["author_name"])
            return Song(name: Net.str(item["songname"]), artist: artist,
                        album: Net.str(item["album_name"]),
                        cover: cover.isEmpty ? nil : cover,
                        durationMS: Net.int(item["timelength"]),
                        platform: .kugou, handle: Net.str(item["hash"]))
        }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        var name = firstMatch(html, pattern: #"<title>(.*?)_精选集"#) ?? ""
        if name.isEmpty { name = firstMatch(html, pattern: #"<title>(.*?)</title>"#) ?? "" }
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs,
                        importDropped: max(list.count - songs.count, 0))
    }

    /// KuWo playlist detail; Bodian shares the same catalog ids.
    static func kuwoPlaylist(_ id: String, bodian: Bool) async throws -> Playlist {
        var songs: [Song] = []
        var name = ""
        var total = Int.max
        var page = 1
        while songs.count < total && page <= 20 {
            let url = Net.url(NativeSourceConfig.current.endpoint("kwPlaylist", "https://wapi.kuwo.cn/api/www/playlist/playListInfo"),
                              [("pid", id), ("pn", "\(page)"), ("rn", "100")])
            let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("kw"))
            let data = Net.dict(json["data"])
            if name.isEmpty { name = Net.str(data["name"]) }
            total = Net.int(data["total"])
            let list = Net.list(data["musicList"])
            if list.isEmpty { break }
            songs += list.map { item in
                Song(name: Net.str(item["name"]), artist: Net.str(item["artist"]),
                     album: Net.str(item["album"]),
                     cover: Net.str(item["pic"]).isEmpty ? nil : Net.str(item["pic"]),
                     durationMS: Net.int(item["duration"]) * 1000,
                     platform: bodian ? .bodian : .kuwo,
                     handle: Net.str(item["rid"]))
            }.filter { !$0.handle.isEmpty && !$0.name.isEmpty }
            page += 1
        }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs,
                        importDropped: total == Int.max ? nil : max(total - songs.count, 0))
    }

    /// Qishui playlist page is server-rendered with a track table.
    /// No track ids are exposed, so songs carry name/artist/duration
    /// and playback finds the same recording by strict match.
    static func qishuiPlaylist(_ id: String) async throws -> Playlist {
        let html = try await Net.text(
            URL(string: NativeSourceConfig.current.endpoint("qsPlaylist", "https://www.douyin.com/qishui/playlist/{id}").replacingOccurrences(of: "{id}", with: id))!)
        let pattern = #"track-name">([^<]+)(?:<!-- -->)?\s*(?:<span[^>]*>[^<]*</span>)?</td><td class="artist-name">([^<]*)</td><td class="album-name">([^<]*)</td><td>(\d+):(\d+)</td>"#
        guard let re = try? NSRegularExpression(pattern: pattern) else {
            throw SodaError.message("歌单为空或无法读取")
        }
        var songs: [Song] = []
        let matches = re.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for m in matches {
            func group(_ i: Int) -> String {
                guard let r = Range(m.range(at: i), in: html) else { return "" }
                return String(html[r]).trimmingCharacters(in: .whitespaces)
            }
            let name = group(1), artist = group(2)
            guard !name.isEmpty else { continue }
            let duration = (Int(group(4)) ?? 0) * 60 + (Int(group(5)) ?? 0)
            songs.append(Song(name: name, artist: artist, album: group(3),
                              durationMS: duration * 1000, platform: .qishui,
                              handle: "import:\(name)-\(artist)"))
        }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        var name = firstMatch(html, pattern: #"<title[^>]*>(.*?)\s*-\s*汽水音乐</title>"#) ?? ""
        if name.isEmpty { name = "导入歌单" }
        return Playlist(name: name, songs: songs,
                        importDropped: max(matches.count - songs.count, 0))
    }

    static func relayPlaylist(platform: String, id: String) async throws -> Playlist {
        guard NativeSourceConfig.current.isEnabled("relay") else {
            throw SodaError.message("歌单为空或无法读取")
        }
        let url = Net.url(NativeSourceConfig.current.endpoint("relay", "https://hao-music-source.hao030610.workers.dev/playlist"),
                          [("platform", platform), ("id", id)])
        let json = try await Net.json(url, timeout: NativeSourceConfig.current.timeout("relay", 15))
        let plat: Platform = platform == "spotify" ? .spotify : .youtube
        let rawSongs = Net.list(json["songs"])
        let songs = rawSongs.map { item in
            Song(name: Net.str(item["name"]), artist: Net.str(item["artist"]),
                 album: Net.str(item["album"]),
                 durationMS: Net.int(item["durationMS"]), platform: plat,
                 handle: Net.str(item["handle"]))
        }.filter { !$0.name.isEmpty }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取") }
        let name = Net.str(json["name"])
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs,
                        importDropped: max(rawSongs.count - songs.count, 0))
    }

    /// Spotify public playlist embed page carries its track list
    /// as JSON (first ~100 tracks). Playback matches the same
    /// recording on the built-in lines.
    static func spotifyPlaylist(_ id: String) async throws -> Playlist {
        // Direct access to this host is unreliable on mainland
        // networks; the relay reads the public embed page instead.
        if let relayed = try? await relayPlaylist(platform: "spotify", id: id) {
            return relayed
        }
        let html = try await Net.text(
            URL(string: NativeSourceConfig.current.endpoint("spotifyEmbed", "https://open.spotify.com/embed/playlist/{id}").replacingOccurrences(of: "{id}", with: id))!)
        guard let jsonText = firstMatch(html, pattern: #"__NEXT_DATA__"[^>]*>(.*?)</script>"#),
              let data = jsonText.data(using: .utf8),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { throw SodaError.message("歌单为空或无法读取，确认歌单是公开的") }
        let entity = Net.dict(Net.dict(Net.dict(Net.dict(
            Net.dict(root["props"])["pageProps"])["state"])["data"])["entity"])
        let rawTracks = Net.list(entity["trackList"])
        let songs = rawTracks.map { item in
            let uri = Net.str(item["uri"])
            return Song(name: Net.str(item["title"]), artist: Net.str(item["subtitle"]),
                        durationMS: Net.int(item["duration"]), platform: .spotify,
                        handle: uri.split(separator: ":").last.map(String.init) ?? uri)
        }.filter { !$0.name.isEmpty }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取，确认歌单是公开的") }
        let name = Net.str(entity["name"])
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs,
                        importDropped: max(rawTracks.count - songs.count, 0))
    }

    /// YouTube / YouTube Music share the same playlist ids; the
    /// public feed lists the first 15 entries with title + author.
    /// Playback matches the same recording on the built-in lines.
    static func youtubePlaylist(_ id: String) async throws -> Playlist {
        if let relayed = try? await relayPlaylist(platform: "youtube", id: id) {
            return relayed
        }
        let xml = try await Net.text(Net.url(
            NativeSourceConfig.current.endpoint("youtubeFeed", "https://www.youtube.com/feeds/videos.xml"), [("playlist_id", id)]))
        func unescape(_ text: String) -> String {
            text.replacingOccurrences(of: "&amp;", with: "&")
                .replacingOccurrences(of: "&lt;", with: "<")
                .replacingOccurrences(of: "&gt;", with: ">")
                .replacingOccurrences(of: "&quot;", with: "\"")
                .replacingOccurrences(of: "&#39;", with: "'")
        }
        let name = unescape(firstMatch(xml, pattern: #"<title>(.*?)</title>"#) ?? "")
        guard let re = try? NSRegularExpression(
            pattern: #"<entry>.*?<yt:videoId>([^<]+)</yt:videoId>.*?<title>(.*?)</title>.*?<author>\s*<name>(.*?)</name>"#,
            options: [.dotMatchesLineSeparators]) else {
            throw SodaError.message("歌单为空或无法读取，确认歌单是公开的")
        }
        var songs: [Song] = []
        for m in re.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            func group(_ i: Int) -> String {
                guard let r = Range(m.range(at: i), in: xml) else { return "" }
                return unescape(String(xml[r])).trimmingCharacters(in: .whitespacesAndNewlines)
            }
            var title = group(2)
            var artist = group(3).replacingOccurrences(of: " - Topic", with: "")
            if let split = title.range(of: " - ") {
                let head = String(title[..<split.lowerBound])
                let tail = String(title[split.upperBound...])
                if !head.isEmpty && !tail.isEmpty {
                    artist = head; title = tail
                }
            }
            guard !title.isEmpty else { continue }
            songs.append(Song(name: title, artist: artist, platform: .youtube,
                              handle: group(1)))
        }
        guard !songs.isEmpty else { throw SodaError.message("歌单为空或无法读取，确认歌单是公开的") }
        return Playlist(name: name.isEmpty ? "导入歌单" : name, songs: songs)
    }

    /// Follow redirects and return the final URL string. Short share
    /// links land on a page whose URL carries the playlist id; when
    /// resolving fails the original link comes back unchanged.
    static func resolveRedirect(_ link: String) async -> String {
        guard let url = URL(string: link) else { return link }
        var req = URLRequest(url: url, timeoutInterval: 10)
        req.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                     forHTTPHeaderField: "User-Agent")
        guard let (_, response) = try? await Net.session.data(for: req),
              let final = response.url?.absoluteString, !final.isEmpty
        else { return link }
        return final
    }

    static func firstMatch(_ text: String, pattern: String) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1, let r = Range(m.range(at: 1), in: text) else { return nil }
        return String(text[r])
    }

    /// Lyrics with word timing and translation when the service
    /// carries them. The v1 endpoint returns the word-timed body;
    /// the classic endpoint is the fallback so plain lyrics never
    /// regress. Other platforms fall back to a strict same-song
    /// match (title equal, artist overlapping, duration close)
    /// rather than showing the wrong song's lyrics.
    static func lyrics(for song: Song) async -> SodaLyrics {
        // A local file's own embedded lyrics win over any online
        // match; they belong to this exact recording.
        if song.hasLocalFile, let local = song.localFileURL {
            let embedded = await embeddedLyrics(path: local.path)
            if !embedded.isEmpty { return embedded }
        }
        var failed = false
        if song.platform == .netease, NativeSourceConfig.current.isEnabled("lyricsWy") {
            let loaded = await neteaseLyrics(id: song.handle)
            if !loaded.isEmpty || loaded.isInstrumental { return loaded }
            failed = loaded.loadFailed
        } else if song.platform == .qq, NativeSourceConfig.current.isEnabled("lyricsTx") {
            let loaded = await qqLyrics(mid: song.handle)
            if !loaded.isEmpty || loaded.isInstrumental { return loaded }
            failed = loaded.loadFailed
        }
        guard let match = await onlineMatch(for: song) else {
            // No same-song match is "no lyrics", unless the direct
            // request already failed, which stays a failure.
            var out = SodaLyrics()
            out.loadFailed = failed
            return out
        }
        if match.platform == .qq {
            let loaded = await qqLyrics(mid: match.handle)
            if !loaded.isEmpty { return loaded }
            failed = failed || loaded.loadFailed
        }
        var loaded = await neteaseLyrics(id: match.handle)
        if loaded.isEmpty, !loaded.isInstrumental {
            loaded.loadFailed = loaded.loadFailed || failed
        }
        return loaded
    }

    /// Title with file-name decoration stripped: track numbers,
    /// bracket segments, feat. tails and quality tags. A local
    /// file named "01. 歌名 (Live) [FLAC]" must still match the
    /// catalog entry "歌名".
    private static func cleanTitle(_ raw: String) -> String {
        var text = NativeSourceProvider.simplified(raw)
        text = text.replacingOccurrences(
            of: "^\\s*\\d{1,3}[.、_\\-\\s]+", with: "",
            options: .regularExpression)
        text = text.replacingOccurrences(
            of: "[(（\\[【][^)）\\]】]*[)）\\]】]", with: " ",
            options: .regularExpression)
        if let range = text.range(
            of: "(?i)\\b(feat\\.?|ft\\.?|featuring)\\b.*$",
            options: .regularExpression) {
            text = String(text[..<range.lowerBound])
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// "歌手 - 歌名" / "歌名 - 歌手" file names split into the
    /// two candidate parts; empty when there is no separator.
    private static func nameParts(_ raw: String) -> [String] {
        for separator in [" - ", " – ", " — ", "_-_", " | "] {
            let parts = raw.components(separatedBy: separator)
                .map { cleanTitle($0) }
                .filter { !$0.isEmpty }
            if parts.count == 2 { return parts }
        }
        return []
    }

    /// Scored same-song match for a local / handle-less song.
    /// Both catalogs are searched with several keyword shapes
    /// (clean title, title + artist, each half of a split file
    /// name); the best score wins. Title equality is required
    /// in some shape, artist overlap and length closeness only
    /// raise the score, so a missing artist never blocks the
    /// match and a wrong recording does not slip in on length.
    static func onlineMatch(for song: Song) async -> Song? {
        let artistMissing = song.artist.isEmpty || song.artist == "本地"
        let title = cleanTitle(song.name)
        let parts = nameParts(song.name)
        var keywords: [String] = []
        if !artistMissing { keywords.append(title + " " + song.artist) }
        keywords.append(title)
        if parts.count == 2 {
            keywords.append(parts[0] + " " + parts[1])
            keywords.append(parts[1])
            keywords.append(parts[0])
        }
        if song.name != title { keywords.append(song.name) }
        var seen = Set<String>()
        keywords = keywords.filter {
            !$0.trimmingCharacters(in: .whitespaces).isEmpty
                && seen.insert($0).inserted
        }
        var candidates: [Song] = []
        for keyword in keywords.prefix(3) {
            candidates += (try? await netease(keyword)) ?? []
            candidates += (try? await qq(keyword)) ?? []
            if candidates.count >= 40 { break }
        }
        let wantTitles = Set(([title] + parts).map {
            normalize(NativeSourceProvider.simplified($0))
        }.filter { !$0.isEmpty })
        let wantArtists = Set(
            ([artistMissing ? "" : song.artist] + parts).map {
                normalize(NativeSourceProvider.simplified($0))
            }.filter { !$0.isEmpty })
        var best: (song: Song, score: Int)?
        for candidate in candidates {
            let candTitle = normalize(
                NativeSourceProvider.simplified(cleanTitle(candidate.name)))
            guard wantTitles.contains(candTitle) else { continue }
            var score = 100
            let candArtist = normalize(
                NativeSourceProvider.simplified(candidate.artist))
            if !candArtist.isEmpty,
               wantArtists.contains(where: {
                   $0.contains(candArtist) || candArtist.contains($0)
               }) {
                score += 40
            }
            if song.durationMS > 0, candidate.durationMS > 0 {
                let diff = abs(song.durationMS - candidate.durationMS)
                if diff <= 5000 { score += 30 }
                else if diff <= 10000 { score += 20 }
                else if diff <= 20000 { score += 5 }
                else if diff > 45000 { continue }
            }
            if candidate.cover != nil { score += 2 }
            if best == nil || score > best!.score {
                best = (candidate, score)
            }
        }
        return best?.song
    }

    /// Fill a local song's missing cover / album / artist (and a
    /// file-name title) from an online same-song match. Only
    /// empty fields are filled.
    static func enrichLocal(_ song: Song) async -> Song {
        let artistMissing = song.artist.isEmpty || song.artist == "本地"
        let coverPath = song.cover ?? ""
        let coverMissing = song.cover == nil
            || (coverPath.hasPrefix("/")
                && !FileManager.default.fileExists(atPath: coverPath)
                && !FileManager.default.fileExists(atPath:
                    FileManager.default.urls(
                        for: .documentDirectory, in: .userDomainMask)[0]
                        .appendingPathComponent("local-covers")
                        .appendingPathComponent(
                            (coverPath as NSString).lastPathComponent).path))
        guard coverMissing || song.album.isEmpty || artistMissing
        else { return song }
        guard let match = await onlineMatch(for: song) else { return song }
        var out = song
        if coverMissing, let cover = match.cover { out.cover = cover }
        if out.album.isEmpty { out.album = match.album }
        if artistMissing, !match.artist.isEmpty { out.artist = match.artist }
        // A split file name ("歌手 - 歌名") becomes the real title.
        let parts = nameParts(song.name)
        if parts.count == 2 {
            let matchTitle = normalize(
                NativeSourceProvider.simplified(cleanTitle(match.name)))
            if let titlePart = parts.first(where: {
                normalize(NativeSourceProvider.simplified($0)) == matchTitle
            }) {
                out.name = titlePart
            }
        }
        if out.durationMS == 0 { out.durationMS = match.durationMS }
        return out
    }

    /// Lyrics stored inside the audio file itself (ID3 / iTunes
    /// lyric tags). Timed bodies parse as usual; plain text is
    /// spread evenly across the song so it still displays.
    private static func embeddedLyrics(path: String) async -> SodaLyrics {
        let asset = AVURLAsset(url: URL(fileURLWithPath: path))
        guard let items = try? await asset.load(.metadata) else {
            return SodaLyrics()
        }
        var body = ""
        for item in items {
            let key = item.identifier?.rawValue ?? ""
            if key.contains("lyric") || key.contains("Lyric")
                || key.contains("USLT") {
                if let value = try? await item.load(.stringValue),
                   value.count > body.count {
                    body = value
                }
            }
        }
        guard !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else { return SodaLyrics() }
        let timed = SodaLyricsParser.parse(lrc: body, yrc: "", translation: "")
        if !timed.isEmpty { return timed }
        let rows = body.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !rows.isEmpty else { return SodaLyrics() }
        var duration = 0.0
        if let loaded = try? await asset.load(.duration), loaded.isNumeric {
            duration = CMTimeGetSeconds(loaded)
        }
        let step = duration > 0 ? duration / Double(rows.count) : 4
        var out = SodaLyrics()
        out.lines = rows.indices.map { index in
            SodaLyricLine(
                id: index, time: Double(index) * step,
                end: Double(index + 1) * step, text: rows[index],
                words: nil)
        }
        return out
    }

    private static func neteaseLyrics(id: String) async -> SodaLyrics {
        let v1 = Net.url(NativeSourceConfig.current.endpoint("wyLyricV1", "https://music.163.com/api/song/lyric/v1"),
                         [("id", id), ("cp", "false"), ("lv", "0"), ("kv", "0"),
                          ("tv", "0"), ("rv", "0"), ("yv", "0"), ("ytv", "0"),
                          ("yrv", "0")])
        if let json = try? await Net.json(v1, headers: NativeSourceConfig.current.mergedHeaders("wy")) {
            let loaded = SodaLyricsParser.parse(
                lrc: Net.str(Net.dict(json["lrc"])["lyric"]),
                yrc: Net.str(Net.dict(json["yrc"])["lyric"]),
                translation: [Net.str(Net.dict(json["ytlrc"])["lyric"]),
                              Net.str(Net.dict(json["tlyric"])["lyric"])]
                    .first { !$0.isEmpty } ?? "",
                romaji: [Net.str(Net.dict(json["yromalrc"])["lyric"]),
                         Net.str(Net.dict(json["romalrc"])["lyric"])]
                    .first { !$0.isEmpty } ?? "")
            if !loaded.isEmpty || loaded.isInstrumental { return loaded }
        }
        let classic = Net.url(NativeSourceConfig.current.endpoint("wyLyric", "https://music.163.com/api/song/lyric"),
                              [("id", id), ("lv", "-1"), ("kv", "-1"),
                               ("tv", "-1"), ("rv", "-1")])
        guard let json = try? await Net.json(classic, headers: NativeSourceConfig.current.mergedHeaders("wy"))
        else {
            var out = SodaLyrics()
            out.loadFailed = true
            return out
        }
        return SodaLyricsParser.parse(
            lrc: Net.str(Net.dict(json["lrc"])["lyric"]),
            yrc: Net.str(Net.dict(json["yrc"])["lyric"]),
            translation: Net.str(Net.dict(json["tlyric"])["lyric"]),
            romaji: Net.str(Net.dict(json["romalrc"])["lyric"]))
    }

    private static func qqLyrics(mid: String) async -> SodaLyrics {
        let url = Net.url(NativeSourceConfig.current.endpoint("txLyric", "https://c.y.qq.com/lyric/fcgi-bin/fcg_query_lyric_new.fcg"),
                          [("songmid", mid), ("format", "json"), ("nobase64", "1"),
                           ("g_tk", "5381")])
        guard let json = try? await Net.json(
            url, headers: NativeSourceConfig.current.mergedHeaders("txLegacy"))
        else {
            var out = SodaLyrics()
            out.loadFailed = true
            return out
        }
        return SodaLyricsParser.parse(
            lrc: Net.str(json["lyric"]), yrc: "",
            translation: readableTranslation(json["trans"]))
    }

    /// QQ translations sometimes arrive base64-wrapped; only a
    /// body that actually carries timestamps counts.
    private static func readableTranslation(_ value: Any?) -> String {
        let text = Net.str(value)
        guard !text.isEmpty else { return "" }
        let decoded = Data(base64Encoded: text)
            .flatMap { String(data: $0, encoding: .utf8) } ?? text
        return decoded.range(of: #"\[\d{1,3}:\d{2}"#,
                             options: .regularExpression) != nil ? decoded : ""
    }

}

extension SearchService {
    static func neteaseSong(_ item: [String: Any]) -> Song {
        let artists = Net.list(item["artists"].map { $0 } ?? item["ar"]).map { Net.str($0["name"]) }.joined(separator: " / ")
        let album = Net.dict(item["album"] ?? item["al"])
        return Song(name: Net.str(item["name"]), artist: artists, album: Net.str(album["name"]),
                    cover: Net.str(album["picUrl"]).isEmpty ? nil : Net.str(album["picUrl"]),
                    durationMS: Net.int(item["duration"] ?? item["dt"]), platform: .netease, handle: Net.str(item["id"]))
    }

    static func searchArtists(_ keyword: String) async -> [ArtistHit] {
        (try? await searchArtistsOrThrow(keyword)) ?? []
    }

    /// Throwing form so the search page can tell "no matches"
    /// apart from "the request failed" instead of showing an
    /// empty-state for a network error.
    static func searchArtistsOrThrow(_ keyword: String) async throws -> [ArtistHit] {
        let url = Net.url(NativeSourceConfig.current.endpoint("wySearch", "https://music.163.com/api/cloudsearch/pc"),
                          [("s", keyword), ("type", "100"), ("offset", "0"), ("limit", "50")])
        let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"), timeout: NativeSourceConfig.current.timeout("search", 5))
        return Net.list(Net.dict(json["result"])["artists"]).map { item in
            // alias arrives as a string list, briefDesc as plain
            // text; either may be absent, and absent stays nil
            // instead of becoming an invented biography.
            let aliases = (item["alias"] as? [Any] ?? [])
                .map { Net.str($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            let bio = Net.str(item["briefDesc"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ArtistHit(
                id: Net.str(item["id"]), name: Net.str(item["name"]),
                cover: Net.str(item["img1v1Url"]).isEmpty ? Net.str(item["picUrl"]) : Net.str(item["img1v1Url"]),
                detail: "\(Net.int(item["musicSize"])) 首 · \(Net.int(item["albumSize"])) 张专辑",
                alias: aliases.isEmpty ? nil : aliases.joined(separator: " / "),
                bio: bio.isEmpty ? nil : bio)
        }.filter { !$0.id.isEmpty && !$0.name.isEmpty }
    }

    /// Resolve a displayed artist name (any platform) to an artist page.
    /// Exact normalized name wins; otherwise search relevance decides.
    static func resolveArtist(_ name: String) async -> ArtistHit? {
        let hits = await searchArtists(name)
        guard !hits.isEmpty else { return nil }
        let want = normalize(name)
        if let exact = hits.first(where: { normalize($0.name) == want }) { return exact }
        if let partial = hits.first(where: {
            let n = normalize($0.name)
            return !n.isEmpty && !want.isEmpty && (n.contains(want) || want.contains(n))
        }) { return partial }
        return hits.first
    }

    static func searchAlbums(_ keyword: String) async -> [AlbumHit] {
        (try? await searchAlbumsOrThrow(keyword)) ?? []
    }

    /// Throwing form so the search page can tell "no matches"
    /// apart from "the request failed" instead of showing an
    /// empty-state for a network error.
    static func searchAlbumsOrThrow(_ keyword: String) async throws -> [AlbumHit] {
        let url = Net.url(NativeSourceConfig.current.endpoint("wySearch", "https://music.163.com/api/cloudsearch/pc"),
                          [("s", keyword), ("type", "10"), ("offset", "0"), ("limit", "50")])
        let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"), timeout: NativeSourceConfig.current.timeout("search", 5))
        return Net.list(Net.dict(json["result"])["albums"]).map { item in
            let artist = Net.str(Net.dict(item["artist"])["name"])
            let publishTime = Net.int(item["publishTime"])
            let type = Net.str(item["type"])
                .trimmingCharacters(in: .whitespaces)
            return AlbumHit(id: Net.str(item["id"]), name: Net.str(item["name"]), artist: artist,
                            cover: Net.str(item["picUrl"]).isEmpty ? nil : Net.str(item["picUrl"]),
                            detail: "\(Net.int(item["size"])) 首",
                            publishTime: publishTime > 0 ? publishTime : nil,
                            type: type.isEmpty ? nil : type)
        }.filter { !$0.id.isEmpty && !$0.name.isEmpty }
    }

    static func searchPlaylists(_ keyword: String) async -> [PlaylistHit] {
        (try? await searchPlaylistsOrThrow(keyword)) ?? []
    }

    /// Throwing form so the search page can tell "no matches"
    /// apart from "the request failed" instead of showing an
    /// empty-state for a network error.
    static func searchPlaylistsOrThrow(_ keyword: String) async throws -> [PlaylistHit] {
        let url = Net.url(NativeSourceConfig.current.endpoint("wySearch", "https://music.163.com/api/cloudsearch/pc"),
                          [("s", keyword), ("type", "1000"), ("offset", "0"), ("limit", "50")])
        let json = try await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"), timeout: NativeSourceConfig.current.timeout("search", 5))
        return Net.list(Net.dict(json["result"])["playlists"]).map { item in
            let creator = Net.str(Net.dict(item["creator"])["nickname"])
                .trimmingCharacters(in: .whitespaces)
            let description = Net.str(item["description"])
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let createdAt = Net.int(item["createTime"])
            return PlaylistHit(
                id: Net.str(item["id"]), name: Net.str(item["name"]),
                cover: Net.str(item["coverImgUrl"]).isEmpty ? nil : Net.str(item["coverImgUrl"]),
                detail: "\(Net.int(item["trackCount"])) 首",
                creator: creator.isEmpty ? nil : creator,
                description: description.isEmpty ? nil : description,
                createdAt: createdAt > 0 ? createdAt : nil)
        }.filter { !$0.id.isEmpty && !$0.name.isEmpty }
    }

    private static var artistCache: [String: (Date, [Song])] = [:]

    private static func artistPage(_ id: String, offset: Int) async
        -> (songs: [Song], more: Bool, total: Int)? {
        let url = Net.url(NativeSourceConfig.current.endpoint("wyArtistSongs", "https://music.163.com/api/v1/artist/songs"),
                          [("id", id), ("offset", "\(offset)"), ("limit", "100"), ("order", "hot")])
        guard let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"),
                                             timeout: NativeSourceConfig.current.timeout("search", 6)) else { return nil }
        let batch = Net.list(json["songs"]).map(neteaseSong).filter { !$0.handle.isEmpty }
        return (batch, (json["more"] as? Bool) == true, Net.int(json["total"]))
    }

    /// Artist songs, streamed: the first page paints the page at once,
    /// the remaining pages load in parallel and append in order.
    /// Waiting for every page serially before showing anything made
    /// big catalogues take many seconds of spinner. Results are
    /// cached for 30 minutes so reopening the page is instant.
    static func artistSongsStream(_ id: String)
        -> AsyncStream<(songs: [Song], done: Bool)> {
        AsyncStream { continuation in
            let task = Task {
                cacheLock.lock()
                let hit = artistCache[id]
                cacheLock.unlock()
                if let hit, Date().timeIntervalSince(hit.0) < TimeInterval(NativeSourceConfig.current.number("artistCacheSeconds", 1800)) {
                    continuation.yield((hit.1, true))
                    continuation.finish()
                    return
                }
                guard let first = await artistPage(id, offset: 0), !first.songs.isEmpty else {
                    // Fallback: hot songs endpoint.
                    var out: [Song] = []
                    let url = URL(string: NativeSourceConfig.current.endpoint("wyArtist", "https://music.163.com/api/artist/{id}").replacingOccurrences(of: "{id}", with: id))!
                    if let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"),
                                                      timeout: NativeSourceConfig.current.timeout("search", 6)) {
                        out = Net.list(json["hotSongs"]).map(neteaseSong)
                            .filter { !$0.handle.isEmpty }
                    }
                    if !out.isEmpty {
                        cacheLock.lock(); artistCache[id] = (Date(), out); cacheLock.unlock()
                    }
                    continuation.yield((out, true))
                    continuation.finish()
                    return
                }
                var pages: [Int: [Song]] = [0: first.songs]
                func assembled() -> [Song] {
                    var seen = Set<String>()
                    var out: [Song] = []
                    for offset in pages.keys.sorted() {
                        for song in pages[offset] ?? [] where seen.insert(song.id).inserted {
                            out.append(song)
                        }
                    }
                    return out
                }
                let total = min(max(first.total, first.songs.count), 2000)
                if !first.more || total <= first.songs.count {
                    let out = assembled()
                    cacheLock.lock(); artistCache[id] = (Date(), out); cacheLock.unlock()
                    continuation.yield((out, true))
                    continuation.finish()
                    return
                }
                continuation.yield((assembled(), false))
                let offsets = Array(stride(from: 100, to: total, by: 100))
                await withTaskGroup(of: (Int, [Song]).self) { group in
                    for offset in offsets {
                        group.addTask {
                            (offset, await artistPage(id, offset: offset)?.songs ?? [])
                        }
                    }
                    for await (offset, batch) in group {
                        if Task.isCancelled { break }
                        if !batch.isEmpty {
                            pages[offset] = batch
                            continuation.yield((assembled(), false))
                        }
                    }
                }
                let out = assembled()
                if !Task.isCancelled {
                    cacheLock.lock(); artistCache[id] = (Date(), out); cacheLock.unlock()
                    continuation.yield((out, true))
                }
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    static func albumSongs(_ id: String) async -> [Song] {
        let url = URL(string: NativeSourceConfig.current.endpoint("wyAlbum", "https://music.163.com/api/album/{id}").replacingOccurrences(of: "{id}", with: id))!
        guard let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy")) else { return [] }
        return Net.list(Net.dict(json["album"])["songs"]).map(neteaseSong).filter { !$0.handle.isEmpty }
    }

    /// Release date / kind from the album detail itself, for
    /// hits that arrived without them (older favourites). Nil
    /// fields mean the source did not carry them.
    static func albumMeta(_ id: String) async
        -> (publishTime: Int?, type: String?) {
        let url = URL(string: NativeSourceConfig.current.endpoint("wyAlbum", "https://music.163.com/api/album/{id}").replacingOccurrences(of: "{id}", with: id))!
        guard let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy"))
        else { return (nil, nil) }
        let album = Net.dict(json["album"])
        let publishTime = Net.int(album["publishTime"])
        let type = Net.str(album["type"])
            .trimmingCharacters(in: .whitespaces)
        return (publishTime > 0 ? publishTime : nil,
                type.isEmpty ? nil : type)
    }

    static func comments(for song: Song) async -> [SongComment] {
        var id = song.platform == .netease ? song.handle : ""
        if id.isEmpty {
            // Cross-platform: only a strict title+artist match counts;
            // otherwise show no comments rather than the wrong song's.
            let candidates = (try? await netease(song.name + " " + song.artist)) ?? []
            let wantName = normalize(song.name)
            let wantArtist = normalize(song.artist)
            let match = candidates.first { candidate in
                normalize(candidate.name) == wantName &&
                (normalize(candidate.artist).contains(wantArtist) || wantArtist.contains(normalize(candidate.artist))) &&
                (song.durationMS == 0 || candidate.durationMS == 0 ||
                 abs(song.durationMS - candidate.durationMS) <= 5000)
            }
            id = match?.handle ?? ""
        }
        guard !id.isEmpty else { return [] }
        let url = Net.url(NativeSourceConfig.current.endpoint("wyComments", "https://music.163.com/api/v1/resource/comments/R_SO_4_{id}").replacingOccurrences(of: "{id}", with: id),
                          [("limit", "30"), ("offset", "0")])
        guard let json = try? await Net.json(url, headers: NativeSourceConfig.current.mergedHeaders("wy")) else { return [] }
        let hot = Net.list(json["hotComments"])
        let all = hot.isEmpty ? Net.list(json["comments"]) : hot + Net.list(json["comments"])
        var seen = Set<String>()
        return all.compactMap { item in
            let cid = Net.str(item["commentId"])
            guard seen.insert(cid).inserted else { return nil }
            let user = Net.dict(item["user"])
            return SongComment(id: cid, nickname: Net.str(user["nickname"]),
                               avatar: Net.str(user["avatarUrl"]).isEmpty ? nil : Net.str(user["avatarUrl"]),
                               content: Net.str(item["content"]),
                               liked: Net.int(item["likedCount"]), timeMS: Net.int(item["time"]))
        }.filter { !$0.content.isEmpty }
    }

    private static func normalize(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }
}

/// Artist hero artwork from the Apple Music catalog: the
/// tall editorial portrait, plus the motion-art HLS loop
/// when the artist has one. The catalog read uses the web
/// player's anonymous token, fetched fresh and cached
/// until it expires; any failure returns nil and the page
/// keeps the cover it already had. Only an exact name
/// match counts — a wrong artist's face is worse than a
/// plain cover.
struct ArtistHeroArtwork: Equatable {
    var imageURL: String?
    var videoURL: String?
    /// Genre line for the artist info sheet, when the
    /// catalog carries one.
    var genre: String? = nil
    /// Editorial biography for the info sheet, plain text.
    var bio: String? = nil
}

enum AppleArtistArtwork {
    private static let lock = NSLock()
    private static var cachedToken: (value: String, expires: Date)?
    private static var cache: [String: ArtistHeroArtwork?] = [:]

    static func fetch(artistName: String) async -> ArtistHeroArtwork? {
        let name = artistName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return nil }
        lock.lock()
        if let hit = cache[name] { lock.unlock(); return hit }
        lock.unlock()
        let result = await lookup(name: name)
        lock.lock(); cache[name] = result; lock.unlock()
        return result
    }

    private static func lookup(name: String) async -> ArtistHeroArtwork? {
        guard let token = await token() else { return nil }
        var components = URLComponents(
            string: "https://amp-api.music.apple.com/v1/catalog/cn/search")!
        components.queryItems = [
            URLQueryItem(name: "term", value: name),
            URLQueryItem(name: "types", value: "artists"),
            URLQueryItem(name: "limit", value: "5"),
            URLQueryItem(name: "extend",
                         value: "editorialVideo,editorialArtwork"),
        ]
        guard let url = components.url,
              let json = try? await Net.json(url, headers: [
                  "Authorization": "Bearer \(token)",
                  "Origin": "https://music.apple.com",
                  "Referer": "https://music.apple.com/",
              ], timeout: 6) else { return nil }
        let artists = Net.list(
            Net.dict(Net.dict(json["results"])["artists"])["data"])
        for raw in artists {
            let attributes = Net.dict(Net.dict(raw)["attributes"])
            guard normalized(Net.str(attributes["name"]))
                    == normalized(name) else { continue }
            return parse(attributes: attributes)
        }
        return nil
    }

    /// Pure parse of one artist's attributes, apart from
    /// the network so it is testable.
    static func parse(attributes: [String: Any]) -> ArtistHeroArtwork? {
        let video = Net.dict(attributes["editorialVideo"])
        var videoURL: String?
        for key in ["motionArtistSquare1x1",
                    "motionArtistFullscreen16x9",
                    "motionArtistWide16x9"] {
            let candidate = Net.str(Net.dict(video[key])["video"])
            if candidate.hasPrefix("https://") {
                videoURL = candidate
                break
            }
        }
        let editorial = Net.dict(attributes["editorialArtwork"])
        var imageURL: String?
        for key in ["centeredFullscreenBackground", "bannerUber"] {
            if let url = artworkURL(Net.dict(editorial[key])) {
                imageURL = url
                break
            }
        }
        if imageURL == nil {
            imageURL = artworkURL(Net.dict(attributes["artwork"]))
        }
        if imageURL == nil, videoURL != nil {
            // Motion without a still: its preview frame.
            for key in ["motionArtistSquare1x1",
                        "motionArtistFullscreen16x9"] {
                if let url = artworkURL(
                    Net.dict(Net.dict(video[key])["previewFrame"])) {
                    imageURL = url
                    break
                }
            }
        }
        let genres = (attributes["genreNames"] as? [Any] ?? [])
            .map { Net.str($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let notes = Net.dict(attributes["editorialNotes"])
        var bio = Net.str(notes["standard"])
        if bio.isEmpty { bio = Net.str(notes["short"]) }
        bio = cleanBio(bio)
        guard imageURL != nil || videoURL != nil
                || !genres.isEmpty || !bio.isEmpty else { return nil }
        return ArtistHeroArtwork(
            imageURL: imageURL, videoURL: videoURL,
            genre: genres.isEmpty ? nil
                : genres.joined(separator: " / "),
            bio: bio.isEmpty ? nil : bio)
    }

    /// Editorial notes arrive with light HTML; the info
    /// sheet shows plain paragraphs.
    static func cleanBio(_ text: String) -> String {
        var out = text
        for tag in ["<br />", "<br/>", "<br>", "</p>"] {
            out = out.replacingOccurrences(of: tag, with: "\n\n")
        }
        out = out.replacingOccurrences(
            of: "<[^>]+>", with: "", options: .regularExpression)
        let lines = out.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
        var paragraphs: [String] = []
        for line in lines where !line.isEmpty {
            paragraphs.append(line)
        }
        return paragraphs.joined(separator: "\n\n")
    }

    private static func artworkURL(_ artwork: [String: Any]) -> String? {
        let template = Net.str(artwork["url"])
        guard template.hasPrefix("https://") else { return nil }
        return template
            .replacingOccurrences(of: "{w}", with: "1200")
            .replacingOccurrences(of: "{h}", with: "1200")
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased()
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .joined()
    }

    /// The web player's anonymous catalog token, read from
    /// its JavaScript bundle and cached until expiry.
    private static func token() async -> String? {
        lock.lock()
        if let cachedToken, cachedToken.expires > Date() {
            lock.unlock()
            return cachedToken.value
        }
        lock.unlock()
        guard let page = try? await Net.text(
            URL(string: "https://music.apple.com/cn/browse")!,
            timeout: 8) else { return nil }
        for script in matches(#"src="([^"]+\.js)""#, in: page) {
            let scriptURL = script.hasPrefix("http")
                ? script : "https://music.apple.com" + script
            guard let url = URL(string: scriptURL),
                  let js = try? await Net.text(url, timeout: 10),
                  let found = matches(
                      #"eyJ[A-Za-z0-9_-]+\.eyJ[A-Za-z0-9_-]+\.[A-Za-z0-9_-]+"#,
                      in: js).first else { continue }
            lock.lock()
            cachedToken = (found, expiry(of: found)
                           ?? Date().addingTimeInterval(3600))
            lock.unlock()
            return found
        }
        return nil
    }

    private static func expiry(of token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count == 3 else { return nil }
        var payload = String(parts[1])
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload += "=" }
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
              let exp = json["exp"] as? Double else { return nil }
        return Date(timeIntervalSince1970: exp - 60)
    }

    private static func matches(_ pattern: String,
                                in text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: pattern)
        else { return [] }
        let range = NSRange(text.startIndex..., in: text)
        return regex.matches(in: text, range: range).compactMap {
            let group = $0.numberOfRanges > 1 ? 1 : 0
            guard let r = Range($0.range(at: group), in: text)
            else { return nil }
            return String(text[r])
        }
    }
}
