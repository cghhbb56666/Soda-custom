import Foundation
import SwiftUI
import CryptoKit

// Soda 蓝本 + Coda 平台插件（2026-12-22 用户确认）：
// 装哪个平台插件，首页卡片/栏目与登录入口就出现哪个；
// 插件运行时为 Coda 官方插件核心（PluginCore，AGPL-3.0）。
// Spotify 按用户要求不加。取流最高档优先，不降音质。
typealias SodaPlatformKind = Platform

@MainActor
final class SodaPluginRegistry: ObservableObject {
    static let shared = SodaPluginRegistry()

    struct Platform: Identifiable {
        let id: String
        let name: String
        let shortName: String
        let pluginID: String
        let pluginVersion: String
        var enabled: Bool
        var runtimeReady: Bool
        var runtimeError: String?
        var nickname: String?
        /// 只做播放解析的音源插件（如映匣）：不进首页卡片、不用登录，
        /// 平台/原生取流失败时兜底解析。
        var isAudioSourceOnly: Bool = false
    }

    @Published private(set) var platforms: [Platform] = []
    @Published private(set) var loaded = false
    private var runtimes: [String: PluginRuntime] = [:]
    private var manifests: [String: PluginManifest] = [:]
    private var loginMarkers: [String: SodaPluginLoginMarker] = [:]
    private var loadTask: Task<Void, Never>?
    private var shelvesCache: [String: (Date, [HomeShelf])] = [:]
    /// 已交回插件的登录凭证指纹（platformID -> 指纹）。
    /// 插件登录成功只返回凭证、自己不保存会话（汽水实测：验证码登录
    /// 成功后漫游仍拉不到歌），宿主必须再调 restoreSession 把凭证
    /// 交回去，插件里才算已登录（同 Coda 的 pushSession）。
    private var pushedSessions: [String: String] = [:]
    /// 插件取流地址缓存（song.id -> 地址/档位/时间）。插件解析
    /// 每次都要走一趟网络且不缓存，切歌就每次干等（2026-12-23
    /// 实测切歌慢）；地址一般能用一阵，缓存 20 分钟，恢复重
    /// 解析（fresh）时绕过并覆盖。下一首预解析也靠它命中。
    private var playbackCache: [String: (URL, String, Date)] = [:]
    /// build186: 插件取流失败记忆（song.id -> 失败时间）。
    /// 播放器降级阶梯每一档都会重走 resolveDetailed，而插件
    /// 请求跟档位无关，失败后 45 秒内直接跳过插件走原生线，
    /// 不再同一首歌白等三轮（2026-12-25 汽水卡 0:00 实测）。
    /// 手动点歌 clearFailureMemory 会清掉，可立即重试。
    private var playbackFailures: [String: Date] = [:]
    func clearPlaybackFailures() { playbackFailures.removeAll() }
    /// build190: 插件取流在途共享。以前预解析问到一半用户
    /// 切到这首，start() 把预解析取消、插件调用被 finish
    /// 成 cancelled，切歌又从头问一遍串行档位——切歌卡
    /// 的主因之一。现在同一首歌只问一次，预解析和切歌
    /// 共用同一个任务，谁取消都不杀底层解析，结果照样
    /// 进缓存。
    private var playbackInFlight: [String: (UUID, Task<(URL, String)?, Never>)] = [:]

    /// 已缓存的插件地址（不触发解析），给并行竞速做快速判定。
    func cachedPlaybackURL(for song: Song) -> (URL, String)? {
        guard let cached = playbackCache[song.id],
              Date().timeIntervalSince(cached.2) < 1200,
              cached.1 != "320k", cached.1 != "128k"
        else { return nil }
        return (cached.0, cached.1)
    }

    /// 插件这条线现在肯定给不了（刚失败过/没这首的插件
    /// 条目），竞速时不用等它，直接走原生线。
    func playbackUnavailable(for song: Song) -> Bool {
        if recentlyFailed(song.id) { return true }
        guard let (platformID, _) = Self.pluginItems[song.id],
              platformID != "applemusic",
              let platform = platform(id: platformID), platform.enabled,
              registration(for: platform)?.has("playback.audio@1", "getAudioSource") == true
        else { return true }
        return false
    }
    private func recentlyFailed(_ key: String) -> Bool {
        guard let at = playbackFailures[key] else { return false }
        return Date().timeIntervalSince(at) < 45
    }

    /// 用户自调的平台顺序（插件页拖动排序），首页卡片跟着这个顺序。
    private var customOrder: [String] {
        get { UserDefaults.standard.stringArray(forKey: "soda.plugin.order") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "soda.plugin.order") }
    }

    /// 插件页拖动排序后调用：visible 是页面上显示的平台（不含音源插件）。
    func movePlatforms(visible: [Platform], fromOffsets: IndexSet, toOffset: Int) {
        var ids = visible.map(\.id)
        ids.move(fromOffsets: fromOffsets, toOffset: toOffset)
        // 没显示的（音源等）保留在后面，不丢顺序记录。
        let rest = customOrder.filter { !ids.contains($0) }
        customOrder = ids + rest
        rebuild()
    }

    private var disabledIDs: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: "soda.plugin.disabled") ?? []) }
        set { UserDefaults.standard.set(Array(newValue), forKey: "soda.plugin.disabled") }
    }

    private init() {}

    func loadIfNeeded() {
        guard !loaded else { return }
        loaded = true
        PluginInterface.shared.install()
        loadTask = Task { await reload() }
    }
    func ensureReady() async { loadIfNeeded(); await loadTask?.value }

    func reload() async {
        let installed = installedManifests()
        for (id, runtime) in runtimes where installed[id] == nil {
            runtime.stop(); runtimes[id] = nil
        }
        manifests = installed
        rebuild()
        for (id, manifest) in installed where runtimes[id] == nil {
            await startRuntime(manifest)
        }
        rebuild()
        await restoreSessions()
    }

    private func installedManifests() -> [String: PluginManifest] {
        let fm = FileManager.default
        var result: [String: PluginManifest] = [:]
        let dirs = (try? fm.contentsOfDirectory(
            at: PluginDirectories.packages, includingPropertiesForKeys: nil)) ?? []
        for dir in dirs {
            guard let data = try? Data(contentsOf: dir.appendingPathComponent("plugin.json")),
                  let manifest = try? JSONDecoder().decode(PluginManifest.self, from: data),
                  manifest.id != "spotify",
                  (try? manifest.validate(hostVersion: nil)) != nil
            else { continue }
            result[manifest.id] = manifest
        }
        return result
    }

    private func rebuild() {
        var byID: [String: Platform] = [:]
        for manifest in manifests.values.sorted(by: { $0.id < $1.id }) {
            for source in manifest.sources where source.id != "spotify" {
                byID[source.id] = Platform(
                    id: source.id, name: source.name.localized,
                    shortName: source.shortName?.localized ?? source.name.localized,
                    pluginID: manifest.id, pluginVersion: manifest.version,
                    enabled: !disabledIDs.contains(source.id),
                    runtimeReady: runtimes[manifest.id]?.sourceRegistrations[source.id] != nil,
                    runtimeError: nil,
                    nickname: account(for: source.id)?.nickname,
                    isAudioSourceOnly: !source.requires.isEmpty
                        && source.requires.allSatisfy {
                            ["playback.audio@1", "lyrics@1", "covers@1"].contains($0)
                        })
            }
        }
        // 用户调过的顺序优先；没调过的按默认：网易/QQ/酷狗/汽水/波点/酷我/咪咕/Apple，其余按名。
        let custom = customOrder
        let order = ["netease", "qq", "kugou", "qishui", "bodian", "kuwo", "migu", "applemusic", "bilibili"]
        platforms = byID.values.sorted {
            let a = (custom.firstIndex(of: $0.id) ?? 1000 + (order.firstIndex(of: $0.id) ?? 99), $0.name)
            let b = (custom.firstIndex(of: $1.id) ?? 1000 + (order.firstIndex(of: $1.id) ?? 99), $1.name)
            return a < b
        }
    }

    private func startRuntime(_ manifest: PluginManifest) async {
        // 插件进程重启后会话没了，凭证要重新交回去。
        pushedSessions.removeAll()
        let runtime = PluginRuntime(
            manifest: manifest,
            directory: PluginDirectories.package(manifest.id),
            dataDirectory: PluginDirectories.data(manifest.id),
            legacyKeys: [])
        runtime.onRegistration = { [weak self] _, _ in
            Task { @MainActor in self?.rebuild() }
        }
        runtimes[manifest.id] = runtime
        do { try await runtime.start() } catch {
            if let i = platforms.firstIndex(where: { $0.pluginID == manifest.id }) {
                platforms[i].runtimeError = error.localizedDescription
            }
        }
        rebuild()
    }

    // MARK: 安装 / 卸载 / 启停

    @discardableResult
    func installPackage(data: Data) throws -> String {
        let staging = PluginDirectories.staging
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: staging) }
        try PluginArchive.extract(data, to: staging)
        let manifest = try JSONDecoder().decode(
            PluginManifest.self,
            from: Data(contentsOf: staging.appendingPathComponent("plugin.json")))
        guard manifest.id != "spotify" else {
            throw PluginError.host("unsupported", "Spotify 不加（按你的要求）")
        }
        try manifest.validate(hostVersion: nil)
        let destination = PluginDirectories.package(manifest.id)
        let fm = FileManager.default
        if fm.fileExists(atPath: destination.path) {
            runtimes[manifest.id]?.stop(); runtimes[manifest.id] = nil
            try fm.removeItem(at: destination)
        }
        try fm.createDirectory(at: PluginDirectories.packages, withIntermediateDirectories: true)
        try fm.moveItem(at: staging, to: destination)
        manifests[manifest.id] = manifest
        shelvesCache.removeAll()
        rebuild()
        Task { await startRuntime(manifest); await restoreSessions() }
        return manifest.name.localized
    }

    func uninstall(pluginID: String) {
        runtimes[pluginID]?.stop(); runtimes[pluginID] = nil
        if let manifest = manifests[pluginID] {
            for source in manifest.sources { clearAccount(for: source.id) }
        }
        manifests[pluginID] = nil
        try? FileManager.default.removeItem(at: PluginDirectories.package(pluginID))
        try? FileManager.default.removeItem(
            at: PluginDirectories.data.appendingPathComponent(pluginID, isDirectory: true))
        shelvesCache.removeAll()
        rebuild()
    }

    func setEnabled(_ enabled: Bool, platformID: String) {
        var disabled = disabledIDs
        if enabled { disabled.remove(platformID) } else { disabled.insert(platformID) }
        disabledIDs = disabled
        rebuild()
    }

    func platform(id: String) -> Platform? { platforms.first { $0.id == id } }
    private func runtime(for platform: Platform) -> PluginRuntime? { runtimes[platform.pluginID] }
    func registration(for platform: Platform) -> PluginSourceRegistration? {
        runtime(for: platform)?.sourceRegistrations[platform.id]
    }
    func hasAuth(_ platform: Platform, _ member: String) -> Bool {
        registration(for: platform)?.has("auth@1", member) ?? false
    }

    // MARK: 账号 / 登录（auth@1：扫码 / 网页 / 短信，同 Coda）

    struct Account: Codable { var credentials: [String: String]; var nickname: String }
    private func accountKey(_ id: String) -> String { "soda.pluginAccount.\(id)" }
    func account(for id: String) -> Account? {
        UserDefaults.standard.data(forKey: accountKey(id))
            .flatMap { try? JSONDecoder().decode(Account.self, from: $0) }
    }
    private func saveAccount(_ account: Account, for id: String) {
        if let data = try? JSONEncoder().encode(account) {
            UserDefaults.standard.set(data, forKey: accountKey(id))
        }
        rebuild()
    }
    private func clearAccount(for id: String) {
        UserDefaults.standard.removeObject(forKey: accountKey(id))
    }

    private func restoreSessions() async {
        for platform in platforms {
            guard let account = account(for: platform.id),
                  let runtime = runtime(for: platform) else { continue }
            let creds = JSONValue.object(account.credentials.mapValues { .string($0) })
            await pushSessionIfNeeded(platform)
            if hasAuth(platform, "getProfile"),
               let value = try? await runtime.invoke(source: platform.id, capability: "auth@1",
                                                     member: "getProfile", [creds]),
               let nickname = value["nickname"]?.string, !nickname.isEmpty,
               nickname != account.nickname {
                saveAccount(Account(credentials: account.credentials, nickname: nickname),
                            for: platform.id)
            }
        }
    }

    private func callAuth(_ platform: Platform, _ member: String,
                          _ arguments: [JSONValue] = [],
                          timeout: TimeInterval? = nil) async throws -> JSONValue {
        guard let runtime = runtime(for: platform) else { throw PluginError.notRunning }
        return try await runtime.invoke(source: platform.id, capability: "auth@1",
                                        member: member, arguments, timeout: timeout)
    }

    /// 把已保存的登录凭证交回插件（restoreSession），每份凭证只交一次。
    func pushSessionIfNeeded(_ platform: Platform) async {
        guard let account = account(for: platform.id),
              hasAuth(platform, "restoreSession"),
              let runtime = runtime(for: platform) else { return }
        let fingerprint = account.credentials.keys.sorted()
            .map { "\($0)=\(account.credentials[$0] ?? "")" }.joined(separator: "&")
        guard pushedSessions[platform.id] != fingerprint else { return }
        let creds = JSONValue.object(account.credentials.mapValues { .string($0) })
        if (try? await runtime.invoke(source: platform.id, capability: "auth@1",
                                      member: "restoreSession", [creds])) != nil {
            pushedSessions[platform.id] = fingerprint
        }
    }

    private func confirmLogin(_ platform: Platform, _ value: JSONValue) async throws {
        var credentials: [String: String] = [:]
        for (key, item) in value["credentials"]?.object ?? [:] {
            if let text = item.string { credentials[key] = text }
        }
        guard !credentials.isEmpty else {
            throw PluginError.host("script", "平台没有返回登录凭证")
        }
        saveAccount(Account(credentials: credentials,
                            nickname: value["nickname"]?.string
                                ?? credentials["nickname"] ?? platform.name),
                    for: platform.id)
        shelvesCache.removeAll()
        // 登录刚成功也要立刻交回凭证，不然插件里还是未登录，
        // 漫游/每日拉不到歌（汽水验证码登录实测）。
        await pushSessionIfNeeded(platform)
    }

    struct QRCode { var key: String; var image: UIImage?; var prompt: String }

    struct QRChannel: Identifiable {
        let id: String; let name: String; let prompt: String?
    }
    func qrChannels(_ platform: Platform) -> [QRChannel] {
        (registration(for: platform)?.value("auth@1", "qrChannels")?.array ?? [])
            .compactMap { item in
                guard let id = item["id"]?.string else { return nil }
                return QRChannel(id: id,
                                 name: item["name"]?.string ?? id,
                                 prompt: item["prompt"]?.string)
            }
    }
    /// 默认扫码渠道：避开 TV/电视渠道——咪咕默认拿第一个渠道是 TV 的，
    /// 用咪咕 App 扫了显示「tv 失败」（2026-12-22 实测）。
    func defaultQRChannel(_ platform: Platform) -> QRChannel? {
        let channels = qrChannels(platform)
        return channels.first {
            let text = ($0.id + $0.name + ($0.prompt ?? "")).lowercased()
            return !text.contains("tv") && !text.contains("电视")
        } ?? channels.first
    }

    func createQR(_ platform: Platform, channelID: String? = nil) async throws -> QRCode {
        let channel = qrChannels(platform).first { $0.id == channelID }
            ?? defaultQRChannel(platform)
        let value = try await callAuth(platform, "createQr",
                                       channel.map { [.string($0.id)] } ?? [])
        guard let key = value["key"]?.string else {
            throw PluginError.host("script", "插件没有返回扫码 key")
        }
        var image: UIImage?
        if let base64 = value["imageBase64"]?.string,
           let data = Data(base64Encoded: base64) {
            image = UIImage(data: data)
        } else if let url = value["url"]?.string {
            image = Self.qrImage(url)
        }
        return QRCode(key: key, image: image,
                      prompt: value["prompt"]?.string
                        ?? channel?.prompt
                        ?? "用\(platform.name) App 扫码并确认登录")
    }

    enum QRState { case waiting, scanned, expired, confirmed, error(String) }

    func checkQR(_ platform: Platform, key: String) async throws -> QRState {
        let value = try await callAuth(platform, "checkLogin", [.string(key)])
        switch value["status"]?.string {
        case "scanned": return .scanned
        case "expired": return .expired
        case "error": return .error(value["message"]?.string ?? "登录失败")
        case "confirmed": try await confirmLogin(platform, value); return .confirmed
        default: return .waiting
        }
    }

    func cancelQR(_ platform: Platform, key: String) {
        Task { _ = try? await callAuth(platform, "cancelQr", [.string(key)]) }
    }

    private func withMarker<T>(_ platform: Platform,
                               _ body: () async throws -> T) async throws -> T {
        let marker = SodaPluginLoginMarker(pluginID: platform.pluginID)
        loginMarkers[platform.pluginID] = marker
        PluginInterface.shared.register(marker)
        defer { loginMarkers[platform.pluginID] = nil }
        return try await body()
    }

    func webLogin(_ platform: Platform) async throws {
        try await withMarker(platform) {
            let value = try await callAuth(platform, "webLogin", [.object([:])], timeout: 600)
            try await confirmLogin(platform, value)
        }
    }
    func sendSMSCode(_ platform: Platform, phone: String) async throws {
        // 同 smsLogin：发码时平台可能先弹滑块/图形验证，必须在登录语境里，
        // 登录页才会把验证网页呈现出来；不标记就会被登录 sheet 吞掉、一直失败。
        try await withMarker(platform) {
            _ = try await callAuth(platform, "sendSmsCode",
                [.object(["phone": .string(phone), "countryCode": .string("86")])], timeout: 600)
        }
    }
    func smsLogin(_ platform: Platform, phone: String, code: String) async throws {
        try await withMarker(platform) {
            let value = try await callAuth(platform, "smsLogin",
                [.object(["phone": .string(phone), "countryCode": .string("86"),
                          "code": .string(code)])], timeout: 600)
            try await confirmLogin(platform, value)
        }
    }
    func logout(_ platform: Platform) async {
        if hasAuth(platform, "logout") { _ = try? await callAuth(platform, "logout") }
        pushedSessions[platform.id] = nil
        clearAccount(for: platform.id)
        shelvesCache.removeAll()
        rebuild()
    }

    private static func qrImage(_ text: String) -> UIImage? {
        let filter = CIFilter(name: "CIQRCodeGenerator")
        filter?.setValue(Data(text.utf8), forKey: "inputMessage")
        filter?.setValue("M", forKey: "inputCorrectionLevel")
        guard let output = filter?.outputImage else { return nil }
        let scaled = output.transformed(by: CGAffineTransform(scaleX: 10, y: 10))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return UIImage(cgImage: cg)
    }

    // MARK: 歌曲 / 取流

    /// 插件歌曲原始条目，播放时交回插件 getAudioSource 取流。
    nonisolated(unsafe) static var pluginItems: [String: (String, JSONValue)] = [:]

    static func sodaPlatform(_ id: String) -> SodaPlatformKind {
        switch id {
        case "netease": return .netease
        case "qq": return .qq
        case "kugou": return .kugou
        case "qishui": return .qishui
        case "bodian": return .bodian
        case "kuwo": return .kuwo
        case "migu": return .migu
        default: return .local
        }
    }

    static func pluginSong(_ item: JSONValue, platformID: String) -> Song? {
        guard let title = item["title"]?.string, !title.isEmpty else { return nil }
        let artists = (item["artists"]?.array ?? [])
            .compactMap { $0["name"]?.string ?? $0.string }
            .filter { !$0.isEmpty }.joined(separator: " / ")
        let rawID = item["id"]?.string ?? ""
        let song = Song(
            name: title, artist: artists,
            album: item["album"]?["name"]?.string ?? item["album"]?.string ?? "",
            cover: item["coverUrl"]?.string ?? item["coverURL"]?.string,
            durationMS: Int(item["durationMs"]?.double ?? 0),
            platform: sodaPlatform(platformID),
            handle: "plugin:\(platformID):\(rawID)",
            mediaMid: item["mediaMid"]?.string,
            numericID: Int(rawID) != nil ? rawID : nil,
            contentID: item["copyrightId"]?.string ?? item["contentId"]?.string)
        pluginItems[song.id] = (platformID, item)
        return song
    }

    /// 插件取流：最高档优先（master 起），拿不到返回 nil 走 Soda 原生线兜底。
    /// build186: 母带档失败（这首没母带/插件母带线报错）立刻在
    /// 同一插件降一档再试，而不是整首放弃、再被播放器阶梯重复
    /// 问三遍同一个母带请求。总预算 24 秒，首档最多等 14 秒，
    /// 快速报错就马上降档；哪档成功徽标就显示哪档，不冒充母带。
    func playbackURL(for song: Song, fresh: Bool = false) async -> (URL, String)? {
        if !fresh, let cached = cachedPlaybackURL(for: song) {
            return cached
        }
        // build190: 在途共享（见 playbackInFlight）。fresh
        // 恢复也加入在途任务——它还没返回，不可能是刚死
        // 掉的那个地址；等它有结论后下一次 fresh 再重问。
        if let (_, task) = playbackInFlight[song.id] {
            return await task.value
        }
        let id = UUID()
        let task = Task { @MainActor in
            await self.playbackURLUncached(for: song, fresh: fresh)
        }
        playbackInFlight[song.id] = (id, task)
        let result = await task.value
        if playbackInFlight[song.id]?.0 == id {
            playbackInFlight[song.id] = nil
        }
        return result
    }

    private func playbackURLUncached(for song: Song, fresh: Bool) async -> (URL, String)? {
        if recentlyFailed(song.id) { return nil }
        await ensureReady()
        guard let (platformID, item) = Self.pluginItems[song.id],
              platformID != "applemusic", // DRM 只有试听，走原生跨平台匹配
              let platform = platform(id: platformID), platform.enabled,
              registration(for: platform)?.has("playback.audio@1", "getAudioSource") == true,
              let runtime = runtime(for: platform)
        else { return nil }
        let declared = (registration(for: platform)?
            .value("playback.audio@1", "qualities")?.array ?? []).compactMap(\.string)
        let order = ["master", "atmos_plus", "atmos", "hires", "lossless",
                     "flac24bit", "flac", "exhigh", "high", "320k", "standard", "128k"]
        // build187: 只问无损以上。插件高音质/标准档不抢在
        // 原生+跨平台母带线前面（不降音质）；无损也拿不到
        // 就交回原生线同档兜底。
        var levels = order.filter {
            declared.contains($0)
                && !["high", "320k", "standard", "128k"].contains($0)
        }
        if levels.isEmpty { levels = ["master"] }
        let deadline = Date().addingTimeInterval(24)
        for (index, level) in levels.enumerated() {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining >= 2 else { break }
            let cap = index == 0 ? min(remaining, 14) : remaining
            guard let value = try? await runtime.invoke(
                source: platform.id, capability: "playback.audio@1",
                member: "getAudioSource", [item, .string(level)],
                timeout: cap)
            else { continue }
            let text = value["url"]?.string ?? value["address"]?.string
                ?? value["audioUrl"]?.string ?? value["streamUrl"]?.string ?? value.string
            guard let text, let url = URL(string: text),
                  url.scheme?.hasPrefix("http") == true else { continue }
            let returned = value["quality"]?.string
            let effective = (returned.map { order.contains($0) || $0 == "higher" } ?? false)
                ? returned! : level
            let token: String
            switch effective {
            case "master", "atmos_plus", "atmos": token = "master"
            case "hires", "flac24bit": token = "flac24bit"
            case "lossless", "flac", "exhigh": token = "flac"
            case "high", "320k", "higher": token = "320k"
            default: token = "128k"
            }
            // build187: 地址先验活再进播放器。死地址以前直接
            // 播、卡 0:00 转圈，恢复阶梯一路降到标准
            // （2026-12-25 build186 汽水实测）。验活不过就
            // 当插件失败，交原生+跨平台母带线同档兜底。
            guard token != "320k", token != "128k",
                  await NativeSourceProvider.verifyStream(
                    url, durationMS: song.durationMS)
            else { continue }
            playbackCache[song.id] = (url, token, Date())
            playbackFailures[song.id] = nil
            return (url, token)
        }
        playbackFailures[song.id] = Date()
        return nil
    }

    /// 音源插件兜底：平台插件和 Soda 原生线都拿不到流时，
    /// 把歌曲交给只做解析的音源插件（如映匣），最高档优先。
    func audioSourceURL(for song: Song) async -> (URL, String)? {
        // build186: 跟 playbackURL 一样记失败，阶梯低档不再重复等。
        if recentlyFailed("src|" + song.id) { return nil }
        await ensureReady()
        let rawID: String
        if let (platformID, item) = Self.pluginItems[song.id] {
            _ = platformID
            rawID = item["id"]?.string ?? ""
        } else {
            rawID = NativeSourceProvider.rawHandle(song)
        }
        let item = JSONValue.object([
            "id": .string(rawID),
            "title": .string(song.name),
            "artists": .array(song.artist
                .components(separatedBy: " / ")
                .filter { !$0.isEmpty }
                .map { .object(["name": .string($0)]) }),
            "album": .object(["name": .string(song.album)]),
            "coverUrl": .string(song.cover ?? ""),
            "durationMs": .number(Double(song.durationMS)),
            "platform": .string(song.platform.rawValue),
            "data": .object([
                "platform": .string(song.platform.rawValue),
                "songId": .string(rawID),
            ]),
        ])
        for platform in platforms where platform.enabled && platform.isAudioSourceOnly {
            guard registration(for: platform)?.has("playback.audio@1", "getAudioSource") == true,
                  let runtime = runtime(for: platform) else { continue }
            let declared = (registration(for: platform)?
                .value("playback.audio@1", "qualities")?.array ?? []).compactMap(\.string)
            let order = ["master", "atmos_plus", "atmos", "hires", "lossless",
                         "flac24bit", "flac", "exhigh", "high", "320k", "standard", "128k"]
            var levels = order.filter {
                declared.contains($0)
                    && !["high", "320k", "standard", "128k"].contains($0)
            }
            if levels.isEmpty { levels = ["lossless"] }
            // build186: 最高档失败同插件降档再试，总预算 12 秒。
            let deadline = Date().addingTimeInterval(12)
            for level in levels {
                let remaining = deadline.timeIntervalSinceNow
                guard remaining >= 2 else { break }
                guard let value = try? await runtime.invoke(
                    source: platform.id, capability: "playback.audio@1",
                    member: "getAudioSource", [item, .string(level)],
                    timeout: remaining)
                else { continue }
                let text = value["url"]?.string ?? value["address"]?.string
                    ?? value["audioUrl"]?.string ?? value["streamUrl"]?.string ?? value.string
                guard let text, let url = URL(string: text),
                      url.scheme?.hasPrefix("http") == true else { continue }
                let returned = value["quality"]?.string ?? level
                let token: String
                switch returned {
                case "master", "atmos_plus", "atmos": token = "master"
                case "hires", "flac24bit": token = "flac24bit"
                case "lossless", "flac", "exhigh": token = "flac"
                case "high", "320k", "higher": token = "320k"
                default: token = "128k"
                }
                guard token != "320k", token != "128k",
                      await NativeSourceProvider.verifyStream(
                        url, durationMS: song.durationMS)
                else { continue }
                playbackFailures["src|" + song.id] = nil
                return (url, token)
            }
        }
        playbackFailures["src|" + song.id] = Date()
        return nil
    }

    // MARK: 首页栏目 / 漫游 / 每日（coda.home@1 + recommendations@1）

    struct HomePlaylist: Identifiable {
        let platformID: String; let title: String
        let cover: String?; let item: JSONValue
        var id: String { "\(platformID)-\(item["id"]?.string ?? title)" }
    }
    struct HomeShelf: Identifiable {
        let platformID: String; let platformName: String; let title: String
        var songs: [Song] = []; var playlists: [HomePlaylist] = []
        var id: String { "\(platformID)-\(title)" }
    }

    /// recommendations@1 的某个成员拉歌。汽水/网易云/Spotify 没有
    /// getRecommendedSongs，只有 getPersonalFm（私人漫游/汽水推荐），
    /// 每日推荐另有 getDailySongs——成员不对就拉不到歌（build156 实测）。
    func recommendationSongs(platformID: String, member: String) async -> [Song] {
        await ensureReady()
        if let platform = platform(id: platformID) {
            await pushSessionIfNeeded(platform)
        }
        guard let platform = platform(id: platformID), platform.enabled,
              registration(for: platform)?.has("recommendations@1", member) == true,
              let runtime = runtime(for: platform),
              let value = try? await runtime.invoke(
                source: platform.id, capability: "recommendations@1",
                member: member, []),
              let items = value.array
        else { return [] }
        return items.compactMap { Self.pluginSong($0, platformID: platformID) }
    }

    func recommendedSongs(platformID: String) async -> [Song] {
        let songs = await recommendationSongs(platformID: platformID,
                                              member: "getRecommendedSongs")
        if !songs.isEmpty { return songs }
        return await recommendationSongs(platformID: platformID,
                                         member: "getPersonalFm")
    }

    func homeShelves(onlyPlatformID: String? = nil,
                     onPlatform: (@MainActor (String, [HomeShelf]) -> Void)? = nil)
        async -> [HomeShelf] {
        await ensureReady()
        // 全平台货架也缓存（登录/插件变化时 shelvesCache 会清），
        // 回到漫游页不用每次重拉，治加载卡慢（build163 实测）。
        let cacheKey = onlyPlatformID ?? "__all__"
        if let cached = shelvesCache[cacheKey],
           Date().timeIntervalSince(cached.0) < 600, !cached.1.isEmpty {
            return cached.1
        }
        let targets = platforms.filter {
            $0.enabled && !$0.isAudioSourceOnly
                && (onlyPlatformID == nil || onlyPlatformID == $0.id)
        }
        // 各平台并行拉，哪个先回来哪个先上屏（onPlatform 回调），
        // 不等最慢的平台拖住全部卡片（2026-12-22 实测全部卡片超慢）。
        let perPlatform = await withTaskGroup(
            of: (Int, String, [HomeShelf]).self) { group in
            for (index, platform) in targets.enumerated() {
                group.addTask { @MainActor in
                    (index, platform.id, await self.homeShelves(for: platform))
                }
            }
            var collected: [[HomeShelf]] =
                Array(repeating: [], count: targets.count)
            for await (index, platformID, mine) in group {
                collected[index] = mine
                onPlatform?(platformID, mine)
            }
            return collected
        }
        let shelves = perPlatform.flatMap { $0 }
        if !shelves.isEmpty {
            shelvesCache[cacheKey] = (Date(), shelves)
        }
        return shelves
    }

    private func homeShelves(for platform: Platform) async -> [HomeShelf] {
            await pushSessionIfNeeded(platform)
            var mine: [HomeShelf] = []
            if let registration = registration(for: platform),
               registration.has("coda.home@1", "getHomeFeed"),
               let runtime = runtime(for: platform),
               let feed = try? await runtime.invoke(
                source: platform.id, capability: "coda.home@1",
                member: "getHomeFeed", [], timeout: 12),
               let feedObject = feed.object {
                let blocks = registration.value("coda.home@1", "blocks")?.array ?? []
                var ordered: [(String, String, String)] = blocks.compactMap { block in
                    guard let slot = block["slot"]?.string,
                          let title = block["title"]?.string else { return nil }
                    return (slot, title, block["layout"]?.string ?? "playlists")
                }
                if ordered.isEmpty {
                    ordered = feedObject.keys.sorted().map { ($0, $0, "songs") }
                }
                // 电台栏目也留（Coda 首页有电台；汽水首页只有电台，
                // 以前跳过它汽水就没栏目、卡片也没封面，加载失败）。
                for (slot, title, layout) in ordered {
                    guard let items = feedObject[slot]?.array, !items.isEmpty else { continue }
                    var shelf = HomeShelf(platformID: platform.id,
                                          platformName: platform.shortName, title: title)
                    if layout == "songs" {
                        shelf.songs = items.compactMap {
                            Self.pluginSong($0, platformID: platform.id)
                        }
                    } else {
                        shelf.playlists = items.compactMap { item in
                            let name = item["title"]?.string ?? item["name"]?.string ?? ""
                            guard !name.isEmpty else { return nil }
                            return HomePlaylist(
                                platformID: platform.id, title: name,
                                cover: item["coverUrl"]?.string ?? item["coverURL"]?.string,
                                item: item)
                        }
                    }
                    if !shelf.songs.isEmpty || !shelf.playlists.isEmpty { mine.append(shelf) }
                }
            }
            if mine.isEmpty {
                let songs = await recommendedSongs(platformID: platform.id)
                if !songs.isEmpty {
                    mine.append(HomeShelf(platformID: platform.id,
                                          platformName: platform.shortName,
                                          title: "为你推荐", songs: songs))
                }
            }
            return mine
    }

    func playlistSongs(_ playlist: HomePlaylist) async -> [Song] {
        if let platform = platform(id: playlist.platformID) {
            await pushSessionIfNeeded(platform)
        }
        guard let platform = platform(id: playlist.platformID),
              registration(for: platform)?.has("catalog@1", "getPlaylistDetail") == true,
              let runtime = runtime(for: platform),
              let value = try? await runtime.invoke(
                source: platform.id, capability: "catalog@1",
                member: "getPlaylistDetail", [playlist.item])
        else { return [] }
        let items = value["songs"]?.array ?? value["items"]?.array ?? value.array ?? []
        return items.compactMap { Self.pluginSong($0, platformID: playlist.platformID) }
    }


    /// 屏蔽英文歌（用户 2026-12-22 要求）：歌名+歌手没有中日韩文字、
    /// 且歌名含英文字母的，不进漫游/每日列表。
    /// 注意：只过滤不兜底。build158 实测 Apple 每日推荐基本全是英文，
    /// 过滤后只剩 1 首——不够时由调用方去其它栏目/歌单补中文歌，
    /// 不能只剩一首就交差，也不能把英文歌放回来凑数。
    static func nonEnglishSongs(_ songs: [Song]) -> [Song] {
        songs.filter { song in
            let text = song.name + song.artist
            let hasCJK = text.unicodeScalars.contains {
                (0x4E00...0x9FFF).contains(Int($0.value))
                    || (0x3040...0x30FF).contains(Int($0.value))
                    || (0xAC00...0xD7AF).contains(Int($0.value))
            }
            if hasCJK { return true }
            return !song.name.unicodeScalars.contains {
                (65...90).contains(Int($0.value)) || (97...122).contains(Int($0.value))
            }
        }
    }

    /// 把一批歌过滤英文、去重后并入结果，凑够 target 首为止。
    /// 漫游过滤英文歌开关（聚合漫游设置页，默认开）：关掉就
    /// 不再屏蔽英文歌，各平台漫游/每日/聚合漫游一起生效。
    static var filterEnglishSongs: Bool {
        UserDefaults.standard.object(
            forKey: "soda.roaming.filterEnglish") as? Bool ?? true
    }

    static func collectNonEnglish(_ songs: [Song], into result: inout [Song],
                                  seen: inout Set<String>, target: Int) {
        for song in (filterEnglishSongs ? nonEnglishSongs(songs) : songs) {
            if result.count >= target { return }
            let key = (song.name + "|" + song.artist).lowercased()
            if seen.insert(key).inserted { result.append(song) }
        }
    }

    /// 首页栏目歌单按「像华语歌单的排前面」排序，补歌时先拉这些。
    static func chinesePlaylistsFirst(_ playlists: [HomePlaylist]) -> [HomePlaylist] {
        let hints = ["华语", "中文", "国语", "粤语", "放松", "能量", "每日", "推荐"]
        return playlists.sorted { a, b in
            let sa = hints.contains { a.title.contains($0) } ? 0 : 1
            let sb = hints.contains { b.title.contains($0) } ? 0 : 1
            return sa < sb
        }
    }

    /// 从首页栏目歌曲 + 歌单里补非英文歌，直到凑够 target。
    func supplementNonEnglish(platformID: String, into result: inout [Song],
                              seen: inout Set<String>, target: Int) async {
        // 没开英文过滤也要补：漫游流本身拉不到歌时（汽水实测）
        // 靠首页栏目/歌单兜底，不能点了只弹没拉到歌。
        if result.count >= target { return }
        let shelves = await homeShelves(onlyPlatformID: platformID)
        for shelf in shelves {
            Self.collectNonEnglish(shelf.songs, into: &result, seen: &seen, target: target)
            if result.count >= target { return }
        }
        // 歌单逐个拉，最多拉 10 个，免得等太久；华语向歌单优先。
        var fetched = 0
        for playlist in Self.chinesePlaylistsFirst(shelves.flatMap(\.playlists)) {
            if result.count >= target || fetched >= 10 { return }
            fetched += 1
            let songs = await playlistSongs(playlist)
            Self.collectNonEnglish(songs, into: &result, seen: &seen, target: target)
        }
        if result.count >= target { return }
        // 首页栏目补不到（Apple 每日实测只剩 1 首）再走推荐歌单集合，
        // 还不够就用自己喜欢/最近播放里的中文歌兜底，不能只剩一首。
        guard let platform = platform(id: platformID),
              let runtime = runtime(for: platform) else { return }
        await pushSessionIfNeeded(platform)
        if registration(for: platform)?.has("recommendations@1",
                                            "getRecommendedCollections") == true,
           let value = try? await runtime.invoke(
            source: platform.id, capability: "recommendations@1",
            member: "getRecommendedCollections", [.number(20)]),
           let items = value.array {
            let playlists = items.compactMap { item -> HomePlaylist? in
                let name = item["title"]?.string ?? item["name"]?.string ?? ""
                guard !name.isEmpty else { return nil }
                return HomePlaylist(platformID: platformID, title: name,
                                    cover: item["coverUrl"]?.string, item: item)
            }
            for playlist in Self.chinesePlaylistsFirst(playlists) {
                if result.count >= target || fetched >= 20 { break }
                fetched += 1
                let songs = await playlistSongs(playlist)
                Self.collectNonEnglish(songs, into: &result,
                                       seen: &seen, target: target)
            }
        }
        for member in ["getLikedSongs", "getRecentSongs"] {
            if result.count >= target { return }
            guard registration(for: platform)?.has("library@1", member) == true,
                  let value = try? await runtime.invoke(
                    source: platform.id, capability: "library@1",
                    member: member, []),
                  let items = value.array ?? value["songs"]?.array
                    ?? value["items"]?.array
            else { continue }
            // 最近播放可能是 {song, playedAt} 包装，拆一层。
            let songs = items.compactMap {
                Self.pluginSong($0["song"] ?? $0, platformID: platformID)
            }
            Self.collectNonEnglish(songs, into: &result, seen: &seen, target: target)
        }
    }

    /// 漫游：点开直放。推荐流优先，其次首页栏目歌曲/歌单。
    /// quick=true 是聚合漫游专用（build185）：单平台够 8 首就
    /// 立刻返回开播，不等推荐/首页补歌整条串行链走完。原来
    /// 聚合也走完整链，8 秒超时一到整批丢弃，六个平台一起
    /// 慢就一首都拉不到（2026-12-25 实测弹窗）。补歌链只在
    /// 几乎没歌时才走。
    func roamingSongs(platformID: String, quick: Bool = false) async -> [Song] {
        // 每次打乱再播：插件拉回的列表顺序固定（Apple Music 实测），
        // 不打乱就每次点漫游都是同一首起播。英文歌屏蔽，过滤后太少
        // 就去首页补中文歌，不能只剩一首反复播。
        var result: [Song] = []
        var seen = Set<String>()
        let target = 30
        let fm = await recommendationSongs(platformID: platformID,
                                           member: "getPersonalFm")
        Self.collectNonEnglish(fm, into: &result, seen: &seen, target: target)
        if quick && result.count >= 8 { return result.shuffled() }
        if result.count < 15 {
            let recommended = await recommendedSongs(platformID: platformID)
            Self.collectNonEnglish(recommended, into: &result, seen: &seen, target: target)
        }
        if quick && result.count >= 8 { return result.shuffled() }
        if result.count < 15 {
            await supplementNonEnglish(platformID: platformID, into: &result,
                                       seen: &seen,
                                       target: quick ? 15 : target)
        }
        // 全平台一首中文歌都补不到时才退回原列表，免得点了没反应。
        if result.isEmpty { return fm.shuffled() }
        return result.shuffled()
    }

    /// 聚合漫游专用拉歌：单平台最多等 15 秒（build185 放回，
    /// build184 砍到 8 秒后六平台并行全超时、一首都拉不到）。
    /// 漫游/每日走 quick 快速路：够 8 首立刻返回，不等补歌
    /// 串行链；先到先播，后到的交错进队列，队列满 60 就
    /// 取消还没回来的（SodaPluginViews），慢平台不会久抢
    /// 播放带宽。超时就放弃这个平台这一批，其它平台先播。
    func aggregateSongs(platformID: String, daily: Bool) async -> [Song] {
        await withTaskGroup(of: [Song]?.self) { group in
            group.addTask { @MainActor in
                daily ? await self.dailySongs(platformID: platformID,
                                              quick: true)
                      : await self.roamingSongs(platformID: platformID,
                                                quick: true)
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 15_000_000_000)
                return nil
            }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first ?? []
        }
    }

    /// 每日：进列表自己挑，和漫游不是一回事。每日推荐优先，
    /// 英文歌屏蔽后不够一页（Apple 实测只剩 1 首）就去首页
    /// 栏目/华语歌单补中文歌，凑够再显示。
    func dailySongs(platformID: String, quick: Bool = false) async -> [Song] {
        var result: [Song] = []
        var seen = Set<String>()
        let target = 30
        let daily = await recommendationSongs(platformID: platformID,
                                              member: "getDailySongs")
        Self.collectNonEnglish(daily, into: &result, seen: &seen, target: target)
        // build185: 聚合漫游快速路，够 8 首就先播，不走补歌链。
        if result.count >= (quick ? 8 : 15) { return result }
        let shelves = await homeShelves(onlyPlatformID: platformID)
        for shelf in shelves where shelf.title.contains("每日")
            || shelf.title.contains("日推") || shelf.title.lowercased().contains("daily") {
            Self.collectNonEnglish(shelf.songs, into: &result, seen: &seen, target: target)
            for playlist in shelf.playlists where result.count < target {
                let songs = await playlistSongs(playlist)
                Self.collectNonEnglish(songs, into: &result, seen: &seen, target: target)
            }
        }
        if result.count < target {
            await supplementNonEnglish(platformID: platformID, into: &result,
                                       seen: &seen, target: target)
        }
        if result.count < 15 {
            let recommended = await recommendedSongs(platformID: platformID)
            Self.collectNonEnglish(recommended, into: &result, seen: &seen, target: target)
        }
        if result.isEmpty { return daily }
        return result
    }
}

// MARK: - 插件源（锅小洋的 coda 插件源，jsDelivr 镜像 + sha256 校验）

struct SodaPluginSourceEntry: Identifiable {
    let id: String; let name: String; let version: String
    let description: String; let url: String; let sha256: String
}

enum SodaPluginStore {
    static let defaultSourceURL =
        "https://raw.githubusercontent.com/GJY1026/coda-plugins/main/index.json"

    static func candidateURLs(for url: URL) -> [URL] {
        var candidates: [URL] = []
        if url.host == "raw.githubusercontent.com" {
            let parts = url.pathComponents.filter { $0 != "/" }
            if parts.count >= 4 {
                let path = parts[3...].joined(separator: "/")
                for host in ["cdn.jsdelivr.net", "fastly.jsdelivr.net"] {
                    if let mirror = URL(string:
                        "https://\(host)/gh/\(parts[0])/\(parts[1])@\(parts[2])/\(path)") {
                        candidates.append(mirror)
                    }
                }
            }
        }
        if !candidates.contains(url) { candidates.append(url) }
        return candidates
    }

    /// 只下这一个地址，不展开镜像（install 逐个候选校验时用，
    /// 否则 raw 地址又会展开回镜像、永远下到旧版）。
    static func fetchSingle(_ candidate: URL) async throws -> Data {
        var request = URLRequest(url: candidate)
        request.timeoutInterval = 15
        request.cachePolicy = .reloadIgnoringLocalCacheData
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15",
                         forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse,
           !(200..<300).contains(http.statusCode) {
            throw NSError(domain: "SodaPlugin", code: http.statusCode,
                userInfo: [NSLocalizedDescriptionKey:
                    "\(candidate.host ?? "服务器") 返回 \(http.statusCode)"])
        }
        guard !data.isEmpty else {
            throw NSError(domain: "SodaPlugin", code: -2,
                userInfo: [NSLocalizedDescriptionKey: "返回空内容"])
        }
        return data
    }

    static func fetchData(from url: URL) async throws -> Data {
        var lastError: Error?
        for candidate in candidateURLs(for: url) {
            do { return try await fetchSingle(candidate) }
            catch { lastError = error }
        }
        throw lastError ?? NSError(domain: "SodaPlugin", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "网络拉不到插件源"])
    }

    @MainActor
    static func install(from url: URL, expectedSHA256: String = "") async throws -> String {
        // 逐个候选地址下、逐个校验：jsDelivr 镜像缓存可能还是旧版插件，
        // 索引已是新版时 sha 对不上就直接失败——有更新却更新不了
        // （2026-12-22 实测 Apple Music）。镜像校验不过就换下一个地址，
        // 直到 raw 原址，都不过才报错。
        var lastError: Error?
        for candidate in candidateURLs(for: url) {
            do {
                let data = try await fetchSingle(candidate)
                guard data.count > 4, data[0] == 0x50, data[1] == 0x4B else {
                    throw NSError(domain: "SodaPlugin", code: -3,
                        userInfo: [NSLocalizedDescriptionKey: "下载到的不是插件文件"])
                }
                if !expectedSHA256.isEmpty {
                    let digest = SHA256.hash(data: data)
                        .map { String(format: "%02x", $0) }.joined()
                    guard digest.lowercased() == expectedSHA256.lowercased() else {
                        throw NSError(domain: "SodaPlugin", code: -4,
                            userInfo: [NSLocalizedDescriptionKey:
                                "插件文件校验不通过（\(candidate.host ?? "镜像") 还是旧版），已换地址重试"])
                    }
                }
                return try SodaPluginRegistry.shared.installPackage(data: data)
            } catch { lastError = error }
        }
        throw lastError ?? NSError(domain: "SodaPlugin", code: -1,
            userInfo: [NSLocalizedDescriptionKey: "插件下载失败"])
    }

    static func fetchSourceEntries(from url: URL) async throws -> [SodaPluginSourceEntry] {
        let data = try await fetchData(from: url)
        let root = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let plugins = root["plugins"] as? [[String: Any]] ?? []
        return plugins.compactMap { item in
            let id = item["id"] as? String ?? ""
            let name = item["name"] as? String ?? ""
            let downloadURL = item["url"] as? String ?? ""
            guard !name.isEmpty, !downloadURL.isEmpty,
                  !id.lowercased().contains("spotify"),
                  !name.lowercased().contains("spotify") else { return nil }
            return SodaPluginSourceEntry(
                id: id.isEmpty ? name : id, name: name,
                version: item["version"] as? String ?? "",
                description: item["description"] as? String ?? "",
                url: downloadURL, sha256: item["sha256"] as? String ?? "")
        }
    }
}
