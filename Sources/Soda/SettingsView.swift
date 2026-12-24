import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


struct SodaUpdate {
    let versionLabel: String
    let notes: String?
    let downloadURL: URL
    let releaseURL: URL
}

enum SodaUpdateChecker {
    static let websiteURL = URL(string: "https://lauranthao.github.io/Soda/")!
    static let repositoryURL = URL(string: "https://github.com/lauranthao/Soda")!
    private static let latestReleaseURL =
        URL(string: "https://api.github.com/repos/lauranthao/Soda/releases?per_page=10")!

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.1.1"
    }
    static var currentBuild: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }

    private struct Release: Decodable {
        struct Asset: Decodable {
            let name: String
            let browserDownloadURL: URL
            enum CodingKeys: String, CodingKey {
                case name
                case browserDownloadURL = "browser_download_url"
            }
        }
        let tagName: String
        let draft: Bool?
        let prerelease: Bool?
        let name: String?
        let body: String?
        let htmlURL: URL
        let assets: [Asset]
        enum CodingKeys: String, CodingKey {
            case tagName = "tag_name"
            case draft, prerelease
            case name, body, assets
            case htmlURL = "html_url"
        }
    }

    enum CheckError: LocalizedError {
        case noRelease
        case badResponse(Int)
        var errorDescription: String? {
            switch self {
            case .noRelease: return "还没有发布过发行版。"
            case .badResponse(let code): return "GitHub 返回了 \(code)，稍后再试。"
            }
        }
    }

    /// Returns the newer release, or nil when already up to date.
    static func check() async throws -> SodaUpdate? {
        // Never serve a cached answer: a stale "latest" from before a
        // release was published reads as already up to date.
        var request = URLRequest(
            url: latestReleaseURL,
            cachePolicy: .reloadIgnoringLocalAndRemoteCacheData,
            timeoutInterval: 15)
        request.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Soda/\(currentVersion)", forHTTPHeaderField: "User-Agent")
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            if http.statusCode == 404 { throw CheckError.noRelease }
            throw CheckError.badResponse(http.statusCode)
        }
        let releases = try JSONDecoder().decode([Release].self, from: data)
        // Pick the highest version/build among published releases
        // instead of trusting list order or a single latest pointer.
        let published = releases.filter { $0.draft != true && $0.prerelease != true }
        guard let release = published.max(by: {
            rank(tag: $0.tagName).lexicographicallyPrecedes(rank(tag: $1.tagName))
        })
        else { throw CheckError.noRelease }
        guard isNewer(tag: release.tagName) else { return nil }
        let package = release.assets.first { $0.name.lowercased().hasSuffix(".ipa") }
        let notes = release.body.map {
            $0.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return SodaUpdate(
            versionLabel: release.name?.isEmpty == false ? release.name! : release.tagName,
            notes: notes?.isEmpty == true ? nil : notes,
            downloadURL: package?.browserDownloadURL ?? release.htmlURL,
            releaseURL: release.htmlURL)
    }

    private static func rank(tag: String) -> [Int] {
        let lowered = tag.lowercased()
        let core = versionCore(in: lowered) ?? [0, 0, 0]
        let build = firstNumber(in: lowered, pattern: #"build[-_ ]?(\d+)"#) ?? 0
        return core + [build]
    }

    private static func isNewer(tag: String) -> Bool {
        let lowered = tag.lowercased()
        let releaseBuild = firstNumber(in: lowered, pattern: #"build[-_ ]?(\d+)"#)
        let currentBuildNumber = Int(currentBuild) ?? 0
        if let core = versionCore(in: lowered) {
            let current = versionCore(in: currentVersion) ?? [0, 0, 0]
            if core != current { return core.lexicographicallyPrecedes(current) == false }
            // Same version: only a higher build number is an update.
            guard let releaseBuild else { return false }
            return releaseBuild > currentBuildNumber
        }
        if let releaseBuild { return releaseBuild > currentBuildNumber }
        // Unrecognised tag shape: surface it rather than hide a release.
        return lowered != "v\(currentVersion)" && lowered != currentVersion
    }

    private static func versionCore(in text: String) -> [Int]? {
        guard let match = firstMatch(in: text, pattern: #"(\d+)\.(\d+)(?:\.(\d+))?"#) else {
            return nil
        }
        var parts = [match[1], match[2]].compactMap { $0.flatMap(Int.init) }
        parts.append(match.count > 3 ? (match[3].flatMap(Int.init) ?? 0) : 0)
        return parts
    }

    private static func firstNumber(in text: String, pattern: String) -> Int? {
        firstMatch(in: text, pattern: pattern)?[1].flatMap(Int.init)
    }

    private static func firstMatch(in text: String, pattern: String) -> [String?]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(
                in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        return (0..<match.numberOfRanges).map { index in
            let range = match.range(at: index)
            guard range.location != NSNotFound,
                  let swiftRange = Range(range, in: text) else { return nil }
            return String(text[swiftRange])
        }
    }
}

struct SettingsView: View {
    var fixtureAppearanceOnly = false
    @EnvironmentObject var player: Player
    @Environment(\.openURL) private var openURL
    @State private var message: String?
    @State private var checkingUpdate = false
    @State private var availableUpdate: SodaUpdate?
    @State private var updatingSource = false
    @State private var checkingLines = false
    @State private var updateTask: Task<Void, Never>?
    @State private var sourceTask: Task<Void, Never>?
    @State private var lineTask: Task<Void, Never>?
    @State private var lineResults: [NativeLine: NativeLineProbeResult] = [:]
    @State private var lastSourceUpdate: Date? = NativeSourceProvider.lastConfigurationUpdate
    @State private var sourceConfig: NativeSourceConfig = .current
    @State private var expandedSections: Set<String>
    init(fixtureAppearanceOnly: Bool = false) {
        self.fixtureAppearanceOnly = fixtureAppearanceOnly
        _expandedSections = State(initialValue: fixtureAppearanceOnly
            ? ["外观"] : ["音质", "播放", "外观"])
    }
    @State private var showCarMode = false
    @State private var exportURL: URL?
    @State private var showExportShare = false
    @AppStorage("showTranslation") private var showTranslation = true
    @AppStorage("showRomaji") private var showRomaji = true
    @AppStorage("offlineMode") private var offlineMode = false
    @AppStorage("soda.weeklyReport") private var weeklyReport = false
    @ObservedObject private var themeStore = ThemeStore.shared
    @AppStorage("soda.lyricFontScale") private var lyricFontScale = 1.0
    @AppStorage("soda.playerStyle") private var playerStyleRaw = PlayerStyle.classic.rawValue
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private func sectionBinding(_ name: String) -> Binding<Bool> {
        Binding(get: { expandedSections.contains(name) },
                set: { if $0 { expandedSections.insert(name) } else { expandedSections.remove(name) } })
    }
    private func sectionLabel(_ title: String, _ icon: String) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: 28, height: 28)
                .background(LinearGradient(colors: [sodaLight, sodaMuted],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(title).font(.headline)
        }
    }
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    NavigationLink { SodaPluginPage() } label: {
                        sectionLabel("插件 / 登录（平台+音源）", "puzzlepiece.extension.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("音质")) {
                    Picker("播放音质", selection: Binding(
                        get: { player.quality },
                        set: { player.setQuality($0) })) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    Picker("下载音质", selection: $player.downloadQuality) {
                        ForEach(Quality.allCases) { q in Text(q.name).tag(q) }
                    }
                    Text("这首歌拿不到所选音质时自动降到能播的档，不会把低档冒充高档。")
                        .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        sectionLabel("音质", "waveform")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("播放")) {
                    Toggle("AutoMix 交叉淡化", isOn: $player.autoMix).controlSize(.small)
                    Toggle("动态封面（播放页 + 锁屏）", isOn: $player.dynamicCover).controlSize(.small)
                    Toggle("锁屏显示歌词", isOn: $player.lockLyrics).controlSize(.small)
                    Toggle("音量均衡", isOn: $player.loudnessNormalize).controlSize(.small)
                    Toggle("智能音频引擎", isOn: $player.smartAudio).controlSize(.small)
                    Text("播不了时自动换线路、降音质继续播；卡顿时更快恢复；会记住哪条线路最近更稳。所选音质仍是上限，不会冒充高档。")
                        .font(.caption).foregroundStyle(.secondary)
                    Toggle("歌词翻译", isOn: $showTranslation).controlSize(.small)
                    Toggle("歌词罗马音", isOn: $showRomaji).controlSize(.small)
                    Stepper(value: Binding(
                        get: { player.lyricOffset },
                        set: { player.setLyricOffset($0) }),
                            in: -5...5, step: 0.5) {
                        HStack {
                            Text("歌词偏移")
                            Spacer()
                            Text(player.lyricOffset == 0
                                 ? "无偏移"
                                 : String(format: "%+.1f 秒",
                                          player.lyricOffset))
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                    }
                    Text("歌词对不上时微调：正数让歌词提前，负数让歌词延后，每步 0.5 秒。")
                        .font(.caption).foregroundStyle(.secondary)
                    Menu {
                        Button("15 分钟") { player.setSleep(minutes: 15) }
                        Button("30 分钟") { player.setSleep(minutes: 30) }
                        Button("60 分钟") { player.setSleep(minutes: 60) }
                        Button("播完这首停") { player.setSleepAfterCurrent() }
                        if player.sleepLabel != nil {
                            Button("取消定时", role: .destructive) { player.clearSleep() }
                        }
                    } label: {
                        HStack {
                            Text("睡眠定时").foregroundStyle(.primary)
                            Spacer()
                            Text(player.sleepLabel ?? "关").foregroundStyle(.secondary)
                        }
                    }
                    } label: {
                        sectionLabel("播放", "play.circle.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("外观")) {
                    if !fixtureAppearanceOnly {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("播放器样式").font(.body)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                            ForEach(PlayerStyle.allCases) { style in
                                Button { withAnimation(.easeInOut(duration: 0.3)) { playerStyleRaw = style.rawValue } } label: {
                                    VStack(spacing: 6) {
                                        PlayerStylePreview(style: style)
                                        Text(style.name).font(.caption.weight(playerStyleRaw == style.rawValue ? .bold : .regular)).lineLimit(1)
                                    }.frame(maxWidth: .infinity).padding(.vertical, 8)
                                    .background(playerStyleRaw == style.rawValue ? SodaThemeTokens.accentSoft.opacity(0.7) : Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                                    .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous).strokeBorder(playerStyleRaw == style.rawValue ? sodaColor : Color.primary.opacity(0.08), lineWidth: playerStyleRaw == style.rawValue ? 1.5 : 0.5))
                                }.buttonStyle(SodaPressButtonStyle()).accessibilityLabel("播放器样式 \(style.name)").accessibilityAddTraits(playerStyleRaw == style.rawValue ? [.isSelected] : [])
                            }
                        }
                    }
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        Text("主题").font(.body)
                        Picker("外观模式", selection: Binding(
                            get: { themeStore.appearance },
                            set: { themeStore.setAppearance($0) })) {
                            Text("跟随系统").tag(ThemeStore.systemSelection)
                            Text("浅色").tag("light")
                            Text("深色").tag("dark")
                        }
                        .pickerStyle(.segmented)
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                            ForEach(SodaThemes.all) { theme in
                                ThemePreviewCell(
                                    name: theme.name,
                                    palette: theme.palette(
                                        isDark: themeStore.effectiveIsDark),
                                    selected: themeStore.selection
                                        == theme.id) {
                                    themeStore.select(theme)
                                }
                            }
                            ThemePreviewCell(
                                name: "自定义",
                                palette: SodaThemes.custom(
                                    accentHex: themeStore.customAccentHex,
                                    backgroundHex: themeStore
                                        .customBackgroundHex),
                                selected: themeStore.selection
                                    == ThemeStore.customSelection) {
                                themeStore.selection
                                    = ThemeStore.customSelection
                            }
                        }
                        ColorPicker("自定义强调色", selection: Binding(
                            get: { themeStore.customAccentColor },
                            set: { themeStore.setCustomAccent($0) }),
                            supportsOpacity: false)
                        ColorPicker("自定义背景色", selection: Binding(
                            get: { themeStore.customBackgroundColor },
                            set: { themeStore.setCustomBackground($0) }),
                            supportsOpacity: false)
                        Text("每个主题都有浅色和深色两套；跟随系统时随设备明暗切换，也可以固定浅色或深色。自定义颜色选好立刻生效。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("歌词字号")
                            Spacer()
                            Text("\(Int(lyricFontScale * 100))%")
                                .foregroundStyle(.secondary).monospacedDigit()
                        }
                        Slider(value: $lyricFontScale, in: 0.8...1.6, step: 0.05) {
                            Text("歌词字号")
                        } minimumValueLabel: {
                            Text("小").font(.caption).foregroundStyle(.secondary)
                        } maximumValueLabel: {
                            Text("大").font(.caption).foregroundStyle(.secondary)
                        }
                        Text("歌词预览这一行")
                            .font(.system(size: 20 * lyricFontScale, weight: .bold))
                            .lineLimit(1)
                    }
                    } label: {
                        sectionLabel("外观", "paintpalette.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("音效")) {
                    Picker("均衡器", selection: $player.eqPreset) {
                        ForEach(EQPreset.allCases) { preset in Text(preset.name).tag(preset) }
                    }
                    } label: {
                        sectionLabel("音效", "slider.horizontal.3")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("解析服务")) {
                    Button {
                        updateSource()
                    } label: {
                        HStack {
                            Text(updatingSource ? "更新中…" : "更新线路配置")
                            Spacer()
                            if updatingSource { ProgressView() }
                        }
                    }.disabled(updatingSource)
                    SodaSettingsRow(title: "配置版本",
                                    value: "v\(sourceConfig.version)")
                    SodaSettingsRow(title: "同歌匹配容差",
                                    value: "\(sourceConfig.matchTier1Seconds) 秒 / \(sourceConfig.matchTier2Seconds) 秒")
                    SodaSettingsRow(title: "歌手匹配",
                                    value: sourceConfig.artistMode == "exact" ? "精确" : "任一名")
                    SodaSettingsRow(title: "竞速对冲",
                                    value: "\(sourceConfig.hedgeFastMS)/\(sourceConfig.hedgeNormalMS)ms")
                    SodaSettingsRow(title: "下一首预解析",
                                    value: "提前 \(sourceConfig.preresolveLeadSeconds) 秒")
                    if let lastSourceUpdate {
                        HStack {
                            Text("上次更新").foregroundStyle(.secondary)
                            Spacer()
                            Text(lastSourceUpdate.formatted(date: .abbreviated, time: .shortened))
                                .foregroundStyle(.secondary)
                        }
                    }
                    SodaSettingsRow(title: "配置校验",
                                    value: NativeSourceProvider.lastConfigurationValidation == nil
                                        ? "内置配置" : "已通过签名校验")
                    Button(role: .destructive) {
                        sourceConfig = NativeSourceConfig.resetToDefaults()
                        message = "已恢复内置线路配置 v\(sourceConfig.version)，点更新线路配置可重新拉取。"
                    } label: {
                        Text("恢复内置线路配置")
                    }
                    Button {
                        checkLines()
                    } label: {
                        HStack {
                            Text(checkingLines ? "检测中…" : "检测线路")
                            Spacer()
                            if checkingLines { ProgressView() }
                        }
                    }.disabled(checkingLines)
                    Text("检测的是固定测试歌能不能拿到播放地址和耗时，不代表每首歌都能播；不通时下面写明原因。")
                        .font(.caption).foregroundStyle(.secondary)
                    ForEach(NativeLine.allCases) { line in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack {
                                Text(line.displayName)
                                Spacer()
                                if let result = lineResults[line] {
                                    Text(result.isReachable ? "测试歌通 \(result.milliseconds)ms" : "测试歌不通 \(result.milliseconds)ms")
                                        .foregroundStyle(result.isReachable ? Color.green : sodaColor)
                                } else {
                                    Text(checkingLines ? "检测中" : "未检测")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            if let result = lineResults[line], !result.isReachable {
                                Text(result.displayReason)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    } label: {
                        sectionLabel("解析服务", "antenna.radiowaves.left.and.right")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("通用")) {
                    NavigationLink {
                        StorageSpaceView()
                    } label: {
                        Label("存储空间", systemImage: "internaldrive")
                    }
                    Button { showCarMode = true } label: {
                        Label("车载模式", systemImage: "car.fill")
                    }
                    Toggle("离线模式", isOn: $offlineMode).controlSize(.small)
                    Toggle("听歌周报推送（每周一）", isOn: $weeklyReport).controlSize(.small)
                        .onChange(of: weeklyReport) { on in
                            if on { Library.shared.scheduleWeeklyReport() }
                            else { Library.shared.cancelWeeklyReport() }
                        }
                    Button { exportBackup() } label: {
                        Label("导出歌单数据", systemImage: "square.and.arrow.up")
                    }
                    NavigationLink {
                        SodaBackupView()
                    } label: {
                        Label("导入歌单数据", systemImage: "square.and.arrow.down")
                    }
                    Text("导出包含我喜欢、本地歌单、最近播放、听歌记录和收藏的歌手专辑，存成文件换手机也不丢。导入先预览校验，再合并去重，不覆盖现有数据。")
                        .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        sectionLabel("通用", "gearshape.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("帮助与隐私")) {
                    Text("导入歌单：在资料库点导入，粘贴歌单链接即可，导入的歌会合并进本机歌单。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("备份：在通用里导出歌单数据，换手机或重装前先导出，导入时合并去重，不覆盖现有数据。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("离线播放：先把歌曲下载到本机，再打开通用里的离线模式，已下载的歌断网也能播。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    Text("收藏、歌单、最近播放和听歌记录都存在本机，不用注册账号。搜索和播放时只向解析服务发送歌曲名、歌手名等找歌必需的信息。")
                        .font(.subheadline).foregroundStyle(.secondary)
                    NavigationLink {
                        DiagnosticsView()
                    } label: {
                        Label("反馈与诊断", systemImage: "stethoscope")
                            .frame(minHeight: SodaLayout.touchTarget)
                    }
                    } label: {
                        sectionLabel("帮助与隐私", "questionmark.circle.fill")
                    }
                }
                .themeCardRow()
                Section {
                    DisclosureGroup(isExpanded: sectionBinding("关于")) {
                    SodaSettingsRow(title: "Soda",
                                    value: "\(SodaUpdateChecker.currentVersion) (\(SodaUpdateChecker.currentBuild))")
                    SodaSettingsRow(title: "发行人", value: "HAo Studio")
                    Link(destination: SodaUpdateChecker.websiteURL) {
                        HStack {
                            Text("官网"); Spacer()
                            Text("lauranthao.github.io/Soda")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    Link(destination: SodaUpdateChecker.repositoryURL) {
                        HStack {
                            Text("GitHub"); Spacer()
                            Text("github.com/lauranthao/Soda")
                                .font(.subheadline).foregroundStyle(.secondary)
                                .lineLimit(1)
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        }
                    }
                    .foregroundStyle(.primary)
                    Button {
                        checkForUpdate()
                    } label: {
                        HStack {
                            Label("检查更新", systemImage: "arrow.down.circle")
                            Spacer()
                            if checkingUpdate { ProgressView() }
                        }
                    }.disabled(checkingUpdate)
                    if let availableUpdate {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("新版本 \(availableUpdate.versionLabel)")
                                .font(.headline)
                            if let notes = availableUpdate.notes, !notes.isEmpty {
                                Text(notes)
                                    .font(.caption).foregroundStyle(.secondary)
                                    .lineLimit(6)
                            }
                            HStack(spacing: SodaSpacing.md) {
                                SodaButton(title: "下载更新",
                                           icon: "arrow.down.to.line",
                                           kind: .primary) {
                                    openURL(availableUpdate.downloadURL)
                                }
                                SodaButton(title: "查看发行页",
                                           kind: .secondary) {
                                    openURL(availableUpdate.releaseURL)
                                }
                            }
                            Text("下载后用 TrollStore 或自签工具安装，覆盖旧版即可，歌单和喜欢不会丢。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                    Text("无登录，歌单和喜欢都存在本机。")
                        .font(.caption).foregroundStyle(.secondary)
                    } label: {
                        sectionLabel("关于", "info.circle.fill")
                    }
                }
                .themeCardRow()
            }
            .themeBackground()
            .onDisappear {
                updateTask?.cancel()
                updateTask = nil
                sourceTask?.cancel()
                sourceTask = nil
                lineTask?.cancel()
                lineTask = nil
                checkingUpdate = false
                updatingSource = false
                checkingLines = false
            }
            .tint(sodaMuted)
            .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .standard), value: expandedSections)
            .sheet(isPresented: $showExportShare) {
                VStack(spacing: 18) {
                    Image(systemName: "music.note.list")
                        .font(.system(size: 40)).foregroundStyle(sodaColor)
                    Text("歌单备份已生成").font(.headline)
                    Text(exportURL?.lastPathComponent ?? "")
                        .font(.caption).foregroundStyle(.secondary)
                    if let exportURL {
                        ShareLink(item: exportURL,
                                  preview: SharePreview("Soda 歌单备份")) {
                            Label("保存或分享备份文件", systemImage: "square.and.arrow.up")
                                .font(.body.weight(.semibold))
                                .frame(maxWidth: .infinity).frame(height: 50)
                                .foregroundStyle(.white)
                                .background(sodaGradient, in: Capsule())
                        }
                        .buttonStyle(SodaPressButtonStyle())
                    }
                    SodaButton(title: "关闭", kind: .ghost, expands: false) {
                        showExportShare = false
                    }
                }
                .padding(24)
                .sodaBottomSheet(.compact)
            }
            .fullScreenCover(isPresented: $showCarMode) {
                CarModeView().environmentObject(player).environmentObject(Library.shared)
                    .sodaDragDismiss()
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.large)
            .background {
                Color.clear
                    .alert("提示", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                        Button("好") { message = nil }
                    } message: { Text(message ?? "") }
            }
        }
    }
    private func exportBackup() {
        do {
            exportURL = try Library.shared.exportBackupFile()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: "soda.lastBackupExport")
            showExportShare = true
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }
    private func checkForUpdate() {
        checkingUpdate = true
        updateTask?.cancel()
        updateTask = Task {
            do {
                if let update = try await SodaUpdateChecker.check() {
                    guard !Task.isCancelled else { return }
                    availableUpdate = update
                } else {
                    guard !Task.isCancelled else { return }
                    availableUpdate = nil
                    message = "已是最新版（\(SodaUpdateChecker.currentVersion) build \(SodaUpdateChecker.currentBuild)）。"
                }
            } catch {
                guard !Task.isCancelled else { return }
                message = "检查更新失败：\(error.localizedDescription)"
            }
            guard !Task.isCancelled else { return }
            checkingUpdate = false
            updateTask = nil
        }
    }
    private func updateSource() {
        updatingSource = true
        sourceTask?.cancel()
        sourceTask = Task {
            do {
                let update = try await NativeSourceProvider.refreshConfiguration()
                guard !Task.isCancelled else { return }
                lastSourceUpdate = update.updatedAt
                sourceConfig = update.config
                message = "已更新到配置 v\(update.config.version)，线路 \(update.lines.count) 条，匹配容差 \(update.config.matchTier1Seconds)/\(update.config.matchTier2Seconds) 秒"
                updatingSource = false
                sourceTask = nil
                checkLines()
                return
            } catch {
                guard !Task.isCancelled else { return }
                message = "更新失败：\(error.localizedDescription)"
            }
            guard !Task.isCancelled else { return }
            updatingSource = false
            sourceTask = nil
        }
    }
    private func checkLines() {
        checkingLines = true
        lineResults = [:]
        lineTask?.cancel()
        lineTask = Task {
            await withTaskGroup(of: NativeLineProbeResult.self) { group in
                for line in NativeLine.allCases {
                    group.addTask { await NativeSourceProvider.probe(line: line) }
                }
                for await result in group {
                    guard !Task.isCancelled else {
                        group.cancelAll()
                        return
                    }
                    lineResults[result.line] = result
                }
            }
            guard !Task.isCancelled else { return }
            checkingLines = false
            lineTask = nil
        }
    }
}

struct EmptyState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String; let icon: String; var detail: String? = nil
    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 38, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 88, height: 88)
                .background(sodaGradient, in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.30), lineWidth: 0.5))
                .shadow(color: sodaColor.opacity(0.32), radius: 16, y: 8)
            Text(title).font(.title3.weight(.bold)).tracking(-0.3)
            if let detail {
                Text(detail).font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center).padding(.horizontal, 32)
            }
        }.frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


struct PlayerStylePreview: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let style: PlayerStyle
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(previewColors.0)
            VStack(spacing: 4) {
                switch style {
                case .classic: RoundedRectangle(cornerRadius: 6).fill(.white.opacity(0.9)).frame(width: 34, height: 34)
                case .fullscreen: Image(systemName: "music.note").font(.title3).foregroundStyle(.white)
                case .poster: Text("SODA").font(.caption2.weight(.bold)).tracking(2).foregroundStyle(.white)
                case .turntable, .vinyl: Circle().fill(.black).frame(width: 36, height: 36).overlay(Circle().fill(sodaColor).frame(width: 12, height: 12))
                case .glass: RoundedRectangle(cornerRadius: 10).fill(.white.opacity(0.35)).frame(width: 40, height: 30).overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(0.6), lineWidth: 0.5))
                }
                Capsule().fill(.white.opacity(0.85)).frame(width: 30, height: 3)
                Capsule().fill(.white.opacity(0.45)).frame(width: 22, height: 3)
            }
        }.frame(height: 64).accessibilityHidden(true)
    }
    private var previewColors: (Color, Color) {
        switch style {
        case .classic: return (sodaDeep, sodaColor); case .fullscreen: return (.black, .gray)
        case .poster: return (Color(red: 0.12, green: 0.12, blue: 0.18), .black)
        case .turntable: return (Color(red: 0.55, green: 0.38, blue: 0.22), .brown)
        case .glass: return (Color(red: 0.35, green: 0.55, blue: 0.75), .blue)
        case .vinyl: return (Color(red: 0.92, green: 0.88, blue: 0.78), .white)
        }
    }
}

/// One theme in the appearance grid: page colour, card strip and
/// accent dot, with the name under it and a ring when selected.
struct ThemePreviewCell: View {
    let name: String
    let palette: SodaPalette
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack(alignment: .bottomLeading) {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(palette.background)
                    VStack(alignment: .leading, spacing: 4) {
                        Capsule().fill(palette.text.opacity(0.75))
                            .frame(width: 26, height: 5)
                        Capsule().fill(palette.card)
                            .overlay(Capsule().strokeBorder(
                                palette.separator, lineWidth: 0.5))
                            .frame(width: 40, height: 12)
                    }
                    .padding(8)
                    Circle().fill(palette.accent)
                        .frame(width: 16, height: 16)
                        .overlay(Circle().strokeBorder(
                            palette.background, lineWidth: 2))
                        .frame(maxWidth: .infinity, maxHeight: .infinity,
                               alignment: .bottomTrailing)
                        .padding(6)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.body.weight(.bold))
                            .foregroundStyle(palette.accent)
                            .background(Circle().fill(palette.background))
                            .frame(maxWidth: .infinity,
                                   maxHeight: .infinity,
                                   alignment: .topTrailing)
                            .padding(5)
                    }
                }
                .frame(height: 56)
                .overlay(RoundedRectangle(cornerRadius: 12,
                                          style: .continuous)
                    .strokeBorder(selected ? palette.accent
                                  : Color.primary.opacity(0.10),
                                  lineWidth: selected ? 2 : 0.5))
                Text(name)
                    .font(.caption.weight(selected ? .bold : .regular))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(SodaPressButtonStyle())
        .accessibilityLabel("主题 \(name)")
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }
}
