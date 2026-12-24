import SwiftUI
import AVFoundation
import CoreMedia
import UniformTypeIdentifiers

// Soda 3.0 Audio Lab, Smart Library and backup surfaces.
// Audio facts come from the current song, the resolved tier and
// the actual local or cached file when one exists; anything the
// app cannot measure is labelled unknown instead of guessed.

// MARK: - Audio Lab

struct SodaAudioLabView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @ObservedObject private var presetStore = SodaEQPresetStore.shared
    @State private var gains: [Double] = [0, 0, 0, 0, 0]
    @State private var presetName = ""
    @State private var message: String?
    @State private var shareURL: URL?
    @State private var fileFacts: [String: String] = [:]
    @State private var fileFactsTask: Task<Void, Never>?
    @State private var showVisualizer = false

    private let bandLabels = ["60Hz", "230Hz", "910Hz", "3.6kHz", "14kHz"]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "音频实验室",
                               subtitle: "正在播放的真实音频信息，和可以保存的均衡器。")
                audioInfoSection
                eqSection
                presetSection
                chainSection
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("音频实验室")
        .navigationBarTitleDisplayMode(.inline)
        .onAppear {
            gains = player.eqCustomName != nil
                ? SodaEQPresetFile.sanitized(player.eqCustomGains)
                : player.eqPreset.gains
            loadFileFacts()
        }
        .onChange(of: player.current?.id) { _ in loadFileFacts() }
        .onDisappear {
            fileFactsTask?.cancel()
            fileFactsTask = nil
        }
        .fullScreenCover(isPresented: $showVisualizer) {
            SodaVisualizerView()
                .environmentObject(player)
                .environmentObject(library)
                .sodaDragDismiss()
        }
        .sheet(isPresented: Binding(get: { shareURL != nil },
                                     set: { if !$0 { shareURL = nil } })) {
            if let shareURL {
                VStack(spacing: 18) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 40)).foregroundStyle(sodaColor)
                    Text("均衡器预设已生成").font(.headline)
                    ShareLink(item: shareURL, preview: SharePreview("Soda 均衡器预设")) {
                        Label("保存或分享预设文件", systemImage: "square.and.arrow.up")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .foregroundStyle(sodaOnAccent)
                            .background(sodaGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    SodaButton(title: "关闭", kind: .ghost, expands: false) {
                        self.shareURL = nil
                    }
                }
                .padding(24)
                .sodaBottomSheet(.compact)
            }
        }
    }

    private var localFileURL: URL? {
        guard let song = player.current else { return nil }
        if song.hasLocalFile { return song.localFileURL }
        for tier in Quality.allCases {
            if let cached = StreamCache.completeFile(songID: song.id, tier: tier.rawValue) {
                return cached
            }
        }
        return nil
    }

    private var audioInfoSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "音频信息",
                              subtitle: player.current.map { "\($0.name) · \($0.artist)" }
                                ?? "还没有在播放的歌")
            VStack(spacing: 0) {
                infoRow("线路", player.current?.platform.name ?? "未知")
                infoRow("音质档", player.current == nil ? "未知"
                        : "\(player.activeQuality.name)（\(player.activeQuality.detail)）")
                infoRow("来源", sourceText)
                infoRow("文件格式", fileFacts["format"] ?? "未知")
                infoRow("码率", fileFacts["bitrate"] ?? "未知")
                infoRow("采样率", fileFacts["sampleRate"] ?? "未知")
                infoRow("声道", fileFacts["channels"] ?? "未知")
                infoRow("位深", fileFacts["bits"] ?? "未知")
                infoRow("时长", player.current.map { $0.durationText } ?? "未知")
            }
            .padding(.horizontal, SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
            Text("在线播放时拿不到编码细节的项会写未知；下载或缓存到本机后会读真实文件。")
                .font(.caption).foregroundStyle(.tertiary)
            SodaButton(title: "打开律动工坊", icon: "waveform", kind: .secondary) {
                showVisualizer = true
            }
        }
    }

    private var sourceText: String {
        guard let song = player.current else { return "未知" }
        if song.hasLocalFile { return "本地文件" }
        if localFileURL != nil { return "已缓存到本机" }
        return "在线播放"
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            Text(value).font(.body.weight(.medium)).lineLimit(1)
        }
        .padding(.vertical, 10)
        .overlay(alignment: .bottom) {
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 0.5)
        }
    }

    private func loadFileFacts() {
        fileFactsTask?.cancel()
        fileFactsTask = nil
        fileFacts = [:]
        guard let url = localFileURL, let song = player.current else { return }
        let ext = url.pathExtension.lowercased()
        var facts: [String: String] = ["format": ext.isEmpty ? "未知" : ext.uppercased()]
        if let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? NSNumber,
           song.durationMS > 0 {
            let kbps = Double(bytes.int64Value) * 8 / (Double(song.durationMS) / 1000) / 1000
            facts["bitrate"] = "约 \(Int(kbps.rounded())) kbps（按文件大小估算）"
        }
        fileFacts = facts
        fileFactsTask = Task { @MainActor in
            let asset = AVURLAsset(url: url)
            guard let track = try? await asset.loadTracks(withMediaType: .audio).first,
                  let descriptions = try? await track.load(.formatDescriptions),
                  let description = descriptions.first,
                  let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee
            else { return }
            guard !Task.isCancelled, player.current?.id == song.id else { return }
            var updated = facts
            if basic.mSampleRate > 0 {
                updated["sampleRate"] = "\(Int(basic.mSampleRate)) Hz"
            }
            if basic.mChannelsPerFrame > 0 {
                updated["channels"] = "\(basic.mChannelsPerFrame) 声道"
            }
            if basic.mBitsPerChannel > 0 {
                updated["bits"] = "\(basic.mBitsPerChannel) bit"
            }
            guard !Task.isCancelled, player.current?.id == song.id else { return }
            fileFacts = updated
            fileFactsTask = nil
        }
    }

    private var eqSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "均衡器",
                              subtitle: player.eqCustomName.map { "自定义：\($0)" }
                                ?? "当前预设：\(player.eqPreset.name)")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SodaSpacing.sm) {
                    ForEach(EQPreset.allCases) { preset in
                        Button {
                            player.eqPreset = preset
                            gains = preset.gains
                        } label: {
                            SodaChip(title: preset.name,
                                     selected: player.eqCustomName == nil
                                        && player.eqPreset == preset)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
            VStack(spacing: 14) {
                ForEach(0..<5, id: \.self) { band in
                    HStack(spacing: 12) {
                        Text(bandLabels[band]).font(.caption.weight(.semibold))
                            .frame(width: 52, alignment: .leading)
                            .monospacedDigit()
                        Slider(value: gainBinding(band), in: -12...12, step: 0.5)
                            .tint(sodaColor)
                        Text(String(format: "%+.1f", gains[band]))
                            .font(.caption.monospacedDigit())
                            .frame(width: 44, alignment: .trailing)
                    }
                }
            }
            .padding(SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
            HStack(spacing: SodaSpacing.sm) {
                SodaButton(title: "应用这条曲线", icon: "checkmark", kind: .primary) {
                    player.applyCustomEQ(gains: gains, name: "我的曲线")
                    message = "已应用自定义均衡器，正在播放的歌会平滑过渡。"
                }
                SodaButton(title: "恢复默认", icon: "arrow.uturn.backward", kind: .secondary) {
                    player.clearCustomEQ()
                    player.eqPreset = .off
                    gains = EQPreset.off.gains
                    message = "均衡器已恢复默认（关闭）。"
                }
            }
            Toggle("音量均衡", isOn: $player.loudnessNormalize)
                .font(.body)
            Text("音量均衡让不同线路的歌音量接近，切歌不忽大忽小。")
                .font(.caption).foregroundStyle(.tertiary)
        }
    }

    private func gainBinding(_ band: Int) -> Binding<Double> {
        return Binding(
            get: { gains.indices.contains(band) ? gains[band] : 0 },
            set: { value in
                if gains.indices.contains(band) { gains[band] = value }
            })
    }

    private var presetSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "我的预设", subtitle: "保存、导出和导入均衡器曲线")
            HStack(spacing: SodaSpacing.sm) {
                TextField("预设名", text: $presetName)
                    .textFieldStyle(.roundedBorder)
                SodaButton(title: "保存当前", icon: "plus", kind: .primary, expands: false) {
                    presetStore.save(name: presetName, gains: gains)
                    presetName = ""
                    message = "预设已保存。"
                }
            }
            ForEach(presetStore.presets) { preset in
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(preset.name).font(.body.weight(.semibold)).lineLimit(1)
                        Text(preset.gains.map { String(format: "%+.0f", $0) }
                            .joined(separator: " / "))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("应用") {
                        gains = preset.gains
                        player.applyCustomEQ(gains: preset.gains, name: preset.name)
                    }
                    .font(.subheadline.weight(.semibold))
                    Button { exportPreset(preset) } label: {
                        Image(systemName: "square.and.arrow.up")
                    }
                    .accessibilityLabel("导出 \(preset.name)")
                    Button(role: .destructive) {
                        presetStore.delete(preset)
                    } label: {
                        Image(systemName: "trash")
                    }
                    .accessibilityLabel("删除 \(preset.name)")
                }
                .padding(SodaSpacing.md)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
            }
            SodaButton(title: "导入预设文件", icon: "square.and.arrow.down", kind: .secondary) {
                importPreset()
            }
        }
    }

    private func exportPreset(_ preset: SodaEQPresetFile) {
        do {
            let data = try presetStore.exportData(preset)
            let url = FileManager.default.temporaryDirectory
                .appendingPathComponent("Soda均衡器-\(preset.name).json")
            try data.write(to: url, options: .atomic)
            shareURL = url
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }

    private func importPreset() {
        LocalAudioPicker.present(types: [.json, .plainText, .data], multiple: false) { urls in
            guard let url = urls.first else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                do {
                    let data = try Data(contentsOf: url)
                    let preset = try presetStore.importPreset(data: data)
                    message = "已导入预设「\(preset.name)」。"
                } catch {
                    message = "导入失败，这个文件不是 Soda 均衡器预设。"
                }
            }
        }
    }

    private var chainSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "链路诊断", subtitle: "输出设备和播放状态")
            VStack(spacing: 0) {
                infoRow("输出设备", outputDeviceText)
                infoRow("系统音量", "\(Int((AVAudioSession.sharedInstance().outputVolume * 100).rounded()))%")
                infoRow("播放状态", player.current == nil ? "未播放"
                        : (player.isLoading ? "加载中" : (player.isPlaying ? "播放中" : "已暂停")))
                infoRow("缓冲时长", String(format: "%.2f 秒",
                                            AVAudioSession.sharedInstance().ioBufferDuration))
                infoRow("最近错误", player.error ?? "无")
                infoRow("AutoMix", player.autoMix ? "已开" : "已关")
            }
            Text(SodaAutoMixLogic.verdict(
                enabled: player.autoMix, duration: player.duration,
                repeatOne: player.repeatOne,
                sleepAfterCurrent: player.sleepAfterCurrent,
                hasNext: player.queue.count > 1))
                .font(.caption).foregroundStyle(.tertiary)
            Toggle("AutoMix 交叉淡化", isOn: $player.autoMix)
                .font(.body)
            Text("关掉后立刻回到普通切歌；开着但下一首没准备好时也普通切歌，不会停住等。")
                .font(.caption).foregroundStyle(.tertiary)
            .padding(.horizontal, SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
            NavigationLink {
                DiagnosticsView()
            } label: {
                HStack {
                    Label("反馈与诊断", systemImage: "stethoscope")
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(SodaSpacing.lg)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
            }
            .buttonStyle(.plain)
        }
    }

    private var outputDeviceText: String {
        let outputs = AVAudioSession.sharedInstance().currentRoute.outputs
        guard let first = outputs.first else { return "未知" }
        return first.portName
    }
}

// MARK: - Smart Library

struct SodaSmartLibraryView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    @State private var tab = 0
    @State private var sort: SodaLibrarySort = .added
    @State private var selecting = false
    @State private var selectedIDs: Set<String> = []
    @State private var message: String?
    @State private var confirmDelete = false
    @State private var showPlaylistPicker = false
    @State private var undoSnapshot: SodaReferenceSnapshot?
    @State private var correcting: Song?
    @State private var refreshTick = 0

    private let tabs = ["智能歌单", "歌手", "专辑", "来源", "整理"]

    private var allSongs: [Song] {
        return SodaLibraryLogic.allSongs(
            liked: library.liked, recent: library.recent,
            downloads: library.downloads, playlists: library.playlists,
            stats: library.stats)
    }

    private var selectedSongs: [Song] {
        return allSongs.filter { selectedIDs.contains($0.id) }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "智能资料库",
                               subtitle: "共 \(allSongs.count) 首歌，按歌手、专辑、来源和规则整理。")
                SodaSegmentedControl(titles: tabs, selection: $tab)
                sortRow
                HStack(spacing: SodaSpacing.sm) {
                    SodaButton(title: "刷新整理", icon: "arrow.clockwise",
                               kind: .ghost, expands: false) {
                        refreshTick += 1
                        message = "已按最新资料库重新整理（共 \(allSongs.count) 首）。"
                    }
                    if undoSnapshot != nil {
                        SodaButton(title: "撤销删除", icon: "arrow.uturn.backward",
                                   kind: .secondary, expands: false) {
                            if let undoSnapshot {
                                library.restoreReferences(undoSnapshot)
                            }
                            undoSnapshot = nil
                            message = "已恢复删除前的收藏和歌单。"
                        }
                    }
                }
                .id(refreshTick)
                if selecting { batchBar }
                tabContent
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("智能资料库")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button(selecting ? "完成" : "批量") {
                    selecting.toggle()
                    if !selecting { selectedIDs = [] }
                }
            }
        }
        .alert("删除所选歌曲的引用？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("删除引用", role: .destructive) { deleteSelectedReferences() }
        } message: {
            Text("会从我喜欢和歌单里移除所选 \(selectedSongs.count) 首。已下载的本地文件不会被删除，要删文件请到已下载页面。")
        }
        .sheet(item: $correcting) { song in
            SodaCorrectionEditor(song: song)
                .environmentObject(library)
                .sodaBottomSheet(.medium)
        }
        .sheet(isPresented: $showPlaylistPicker) {
            NavigationStack {
                List {
                    if library.playlists.isEmpty {
                        Text("还没有歌单，先在资料库新建一个。")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(library.playlists) { playlist in
                        Button {
                            for song in selectedSongs {
                                library.addToPlaylist(playlist.id, song: song)
                            }
                            message = "已加入「\(playlist.name)」。"
                            showPlaylistPicker = false
                        } label: {
                            HStack {
                                Text(playlist.name).foregroundStyle(.primary)
                                Spacer()
                                Text("\(playlist.songs.count) 首")
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                }
                .navigationTitle("加入歌单")
                .navigationBarTitleDisplayMode(.inline)
            }
            .sodaBottomSheet(.medium)
        }
    }

    private var sortRow: some View {
        HStack(spacing: SodaSpacing.sm) {
            Text("排序").font(.subheadline.weight(.semibold))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: SodaSpacing.sm) {
                    ForEach(SodaLibrarySort.allCases) { option in
                        Button { sort = option } label: {
                            SodaChip(title: option.title, selected: sort == option)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }
        }
    }

    private var batchBar: some View {
        VStack(spacing: SodaSpacing.sm) {
            Text("已选 \(selectedSongs.count) 首，点歌曲行勾选")
                .font(.subheadline.weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: SodaSpacing.sm) {
                SodaButton(title: "收藏", icon: "heart", kind: .secondary) {
                    for song in selectedSongs where !library.isLiked(song) {
                        library.toggleLike(song)
                    }
                    message = "已收藏所选歌曲。"
                }
                SodaButton(title: "加歌单", icon: "music.note.list", kind: .secondary) {
                    showPlaylistPicker = true
                }
            }
            HStack(spacing: SodaSpacing.sm) {
                SodaButton(title: "下载", icon: "arrow.down.circle", kind: .secondary) {
                    downloadSelected()
                }
                SodaButton(title: "删除引用", icon: "trash", kind: .destructive) {
                    confirmDelete = true
                }
            }
        }
        .padding(SodaSpacing.lg)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
    }

    @ViewBuilder
    private var tabContent: some View {
        switch tab {
        case 1:
            groupList(SodaLibraryLogic.groupedByArtist(allSongs)
                .map { (title: $0.artist, songs: $0.songs) })
        case 2:
            groupList(SodaLibraryLogic.groupedByAlbum(allSongs)
                .map { (title: $0.album, songs: $0.songs) })
            Text("年代需要歌曲的发行年份，现有记录里没有这一项，所以按专辑整理。")
                .font(.caption).foregroundStyle(.tertiary)
        case 3:
            groupList(SodaLibraryLogic.groupedBySource(allSongs)
                .map { (title: $0.source, songs: $0.songs) })
        case 4:
            organizeContent
        default:
            smartContent
        }
    }

    private var smartContent: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.lg) {
            ForEach(SodaSmartPlaylist.allCases) { kind in
                SodaSmartPlaylistRow(kind: kind, sort: sort)
            }
            SodaRulePlaylistsSection()
            if selecting {
                selectableList(sort.sorted(allSongs, stats: library.stats))
            }
        }
    }

    private func groupList(_ groups: [(title: String, songs: [Song])]) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.lg) {
            if groups.isEmpty {
                SodaEmptyState(title: "还没有歌", icon: "music.note.list",
                               message: "收藏、下载或导入歌单后，这里会自动整理。")
            }
            ForEach(groups, id: \.title) { group in
                NavigationLink {
                    Soda30SongListPage(title: group.title,
                                       subtitle: "\(group.songs.count) 首",
                                       songs: sort.sorted(group.songs, stats: library.stats))
                } label: {
                    HStack(spacing: 12) {
                        if let first = group.songs.first {
                            CoverView(song: first, size: 48)
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(group.title).font(.headline).foregroundStyle(.primary)
                                .lineLimit(1)
                            Text("\(group.songs.count) 首").font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                    }
                    .padding(SodaSpacing.md)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            if selecting {
                selectableList(sort.sorted(allSongs, stats: library.stats))
            }
        }
    }

    private var organizeContent: some View {
        let duplicates = SodaLibraryLogic.duplicateGroups(allSongs)
        let missing = SodaLibraryLogic.missingCover(allSongs)
        let suggestions = SodaLibrarySuggestions.suggestions(
            liked: library.liked, recent: library.recent,
            downloads: library.downloads, playlists: library.playlists,
            stats: library.stats)
        let incomplete = SodaLibrarySuggestions.incomplete(allSongs)
        return VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
            if !suggestions.isEmpty {
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    SodaSectionHeader(title: "分类建议",
                                      subtitle: "按歌手和专辑的真实分组")
                    ForEach(suggestions) { suggestion in
                        HStack(spacing: 12) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(suggestion.title).font(.headline)
                                    .lineLimit(1)
                                Text(suggestion.detail).font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            Button("建歌单") {
                                library.addPlaylist(
                                    name: suggestion.title
                                        .replacingOccurrences(of: "把「", with: "")
                                        .replacingOccurrences(of: "」建成歌单", with: "")
                                        .replacingOccurrences(of: "把专辑「", with: ""),
                                    songs: suggestion.songs)
                                message = "歌单已建好，可以在资料库里改名和调整。"
                            }
                            .font(.subheadline.weight(.semibold))
                        }
                        .padding(SodaSpacing.lg)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                    }
                }
            }
            VStack(alignment: .leading, spacing: SodaSpacing.md) {
                SodaSectionHeader(title: "重复歌曲",
                                  subtitle: duplicates.isEmpty
                                    ? "没有发现重复" : "\(duplicates.count) 组同名同歌手")
                ForEach(Array(duplicates.enumerated()), id: \.offset) { _, group in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(group.first?.name ?? "").font(.headline).lineLimit(1)
                        ForEach(group) { song in
                            HStack {
                                Text("\(song.artist) · \(song.platform.name)")
                                    .font(.subheadline).foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer()
                                Button("播放") { player.play(song, in: group) }
                                    .font(.subheadline.weight(.semibold))
                            }
                        }
                        Button("只留第一首，其余移出收藏和歌单") {
                            undoSnapshot = library.referenceSnapshot()
                            library.removeReferences(
                                ids: Set(group.dropFirst().map(\.id)))
                            message = "重复引用已清理，本地文件没动；点上方撤销删除可恢复。"
                        }
                        .font(.subheadline.weight(.semibold))
                    }
                    .padding(SodaSpacing.lg)
                    .background(Color.primary.opacity(0.04),
                                in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                }
            }
            Soda30SongSection(title: "缺失封面",
                              subtitle: missing.isEmpty ? "每首歌都有封面" : "\(missing.count) 首没有封面",
                              items: missing.prefix(50).map {
                                  RoamItem(song: $0, reason: "")
                              })
            if !incomplete.isEmpty {
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    SodaSectionHeader(title: "信息不全，手动纠正",
                                      subtitle: "\(incomplete.count) 首缺歌手、专辑或封面")
                    ForEach(Array(incomplete.prefix(20))) { song in
                        HStack(spacing: 8) {
                            SongRow(song: song, list: incomplete)
                            Button("纠正") { correcting = song }
                                .font(.subheadline.weight(.semibold))
                        }
                    }
                }
            }
            if selecting {
                selectableList(sort.sorted(allSongs, stats: library.stats))
            }
        }
    }

    private func selectableList(_ songs: [Song]) -> some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "选择歌曲", subtitle: "点行勾选或取消")
            VStack(spacing: SodaSpacing.sm) {
                ForEach(songs) { song in
                    Button {
                        if selectedIDs.contains(song.id) {
                            selectedIDs.remove(song.id)
                        } else {
                            selectedIDs.insert(song.id)
                        }
                    } label: {
                        HStack(spacing: 12) {
                            Image(systemName: selectedIDs.contains(song.id)
                                  ? "checkmark.circle.fill" : "circle")
                                .foregroundStyle(selectedIDs.contains(song.id)
                                                 ? sodaColor : .secondary)
                            CoverView(song: song, size: 44)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(song.name).font(.body.weight(.medium))
                                    .foregroundStyle(.primary).lineLimit(1)
                                Text(song.artist).font(.footnote)
                                    .foregroundStyle(.secondary).lineLimit(1)
                            }
                            Spacer()
                        }
                        .padding(SodaSpacing.md)
                        .background(Color.primary.opacity(0.04),
                                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private func downloadSelected() {
        let targets = selectedSongs.filter { $0.localFile == nil }
        guard !targets.isEmpty else {
            message = "所选歌曲都已经在本机了。"
            return
        }
        message = "开始下载 \(targets.count) 首，进度看歌曲行。"
        Task { @MainActor in
            var done = 0
            for song in targets {
                if let downloaded = try? await player.download(song) {
                    library.addDownload(downloaded)
                    done += 1
                }
            }
            message = "下载完成 \(done)/\(targets.count) 首。"
        }
    }

    private func deleteSelectedReferences() {
        undoSnapshot = library.referenceSnapshot()
        library.removeReferences(ids: selectedIDs)
        selectedIDs = []
        message = "已从我喜欢和歌单移除，本地文件没有动；点上方撤销删除可恢复。"
    }
}


struct SodaSmartPlaylistRow: View {
    let kind: SodaSmartPlaylist
    let sort: SodaLibrarySort
    @EnvironmentObject var library: Library

    private var songs: [Song] {
        let found = kind.songs(liked: library.liked, recent: library.recent,
                               downloads: library.downloads,
                               playlists: library.playlists,
                               stats: library.stats, now: Date())
        return sort.sorted(found, stats: library.stats)
    }

    var body: some View {
        NavigationLink {
            Soda30SongListPage(title: kind.title, subtitle: kind.detail,
                               songs: songs)
        } label: {
            HStack(spacing: 12) {
                Image(systemName: kind.icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(sodaColor)
                    .frame(width: 38, height: 38)
                    .background(sodaColor.opacity(0.12),
                                in: RoundedRectangle(cornerRadius: SodaRadius.control, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(kind.title).font(.headline).foregroundStyle(.primary)
                    Text(kind.detail).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(songs.count) 首").font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Image(systemName: "chevron.right")
                    .font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .padding(SodaSpacing.lg)
            .background(Color.primary.opacity(0.04),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        }
        .buttonStyle(.plain)
    }
}

struct Soda30SongListPage: View {
    let title: String
    var subtitle: String? = nil
    let songs: [Song]
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "智能资料库", title: title, subtitle: subtitle)
                Soda30SongSection(title: "\(songs.count) 首",
                                  items: songs.map { RoamItem(song: $0, reason: "") })
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Backup

struct SodaBackupView: View {
    @EnvironmentObject var library: Library
    @State private var message: String?
    @State private var shareURL: URL?
    @State private var pendingData: Data?
    @State private var preview: SodaBackupPreview?
    @State private var confirmReplace = false

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                SodaPageHeader(eyebrow: "Soda 3.0", title: "备份",
                               subtitle: "导出带校验和，恢复前先预览，冲突由你决定怎么处理。")
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    SodaSectionHeader(title: "导出", subtitle: "我喜欢、歌单、最近播放和听歌记录")
                    SodaButton(title: "导出备份文件", icon: "square.and.arrow.up",
                               kind: .primary) { exportBackup() }
                    if library.backupDue {
                        Text("距离上次导出已经有一阵子了，建议导出一份。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    SodaSectionHeader(title: "恢复", subtitle: "先预览内容，再决定合并还是以备份为准")
                    SodaButton(title: "选择备份文件", icon: "square.and.arrow.down",
                               kind: .secondary) { pickBackup() }
                    if let preview {
                        previewCard(preview)
                        SodaButton(title: "合并恢复（推荐）", icon: "arrow.triangle.merge",
                                   kind: .primary) { apply(strategy: .merge) }
                            .disabled(preview.checksumPresent && !preview.checksumValid)
                        SodaButton(title: "以备份为准", icon: "exclamationmark.triangle",
                                   kind: .destructive) { confirmReplace = true }
                            .disabled(preview.checksumPresent && !preview.checksumValid)
                        if preview.checksumPresent && !preview.checksumValid {
                            Label("校验失败，已禁止恢复。请重新导出或选择其他备份文件。",
                                  systemImage: "lock.shield")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.red)
                        } else {
                            Text("合并：新增和补齐，不覆盖现有收藏。 以备份为准：我喜欢和歌单换成备份里的，听歌记录仍合并保留。")
                                .font(.caption).foregroundStyle(.tertiary)
                        }
                    }
                }
                if let message {
                    Text(message).font(.footnote).foregroundStyle(.secondary)
                }
                Color.clear.frame(height: 96)
            }
            .padding(.horizontal, SodaLayout.inset)
            .padding(.top, SodaSpacing.sm)
        }
        .themeBackground()
        .navigationTitle("备份")
        .navigationBarTitleDisplayMode(.inline)
        .alert("以备份为准恢复？", isPresented: $confirmReplace) {
            Button("取消", role: .cancel) {}
            Button("以备份为准", role: .destructive) {
                apply(strategy: .replaceCollections)
            }
        } message: {
            Text("我喜欢和歌单会换成备份文件里的内容，听歌记录仍会合并保留。")
        }
        .sheet(isPresented: Binding(get: { shareURL != nil },
                                     set: { if !$0 { shareURL = nil } })) {
            if let shareURL {
                VStack(spacing: 18) {
                    Image(systemName: "externaldrive.fill")
                        .font(.system(size: 40)).foregroundStyle(sodaColor)
                    Text("备份文件已生成").font(.headline)
                    Text(shareURL.lastPathComponent).font(.caption)
                        .foregroundStyle(.secondary)
                    ShareLink(item: shareURL, preview: SharePreview("Soda 歌单备份")) {
                        Label("保存或分享备份文件", systemImage: "square.and.arrow.up")
                            .font(.body.weight(.semibold))
                            .frame(maxWidth: .infinity).frame(height: 50)
                            .foregroundStyle(sodaOnAccent)
                            .background(sodaGradient, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    SodaButton(title: "关闭", kind: .ghost, expands: false) {
                        self.shareURL = nil
                    }
                }
                .padding(24)
                .sodaBottomSheet(.compact)
            }
        }
    }

    private func previewCard(_ preview: SodaBackupPreview) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("备份预览").font(.headline)
            Text("版本 v\(preview.version) · 导出于 \(preview.exportedAt.isEmpty ? "未知" : preview.exportedAt)")
                .font(.subheadline).foregroundStyle(.secondary)
            Text("我喜欢 \(preview.likedCount) 首（新增 \(preview.newLikedCount) 首）· 歌单 \(preview.playlistCount) 个共 \(preview.playlistSongCount) 首 · 最近播放 \(preview.recentCount) 首 · 听歌记录 \(preview.statsCount) 首 · 收藏歌手 \(preview.favouriteArtistCount) 位 · 收藏专辑 \(preview.favouriteAlbumCount) 张")
                .font(.subheadline)
            if preview.checksumPresent {
                Label(preview.checksumValid ? "校验和正确，文件完整" : "校验和不对，文件可能损坏",
                      systemImage: preview.checksumValid
                        ? "checkmark.shield.fill" : "exclamationmark.shield.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(preview.checksumValid ? Color.green : Color.red)
            } else {
                Text("旧版备份，没有校验和。").font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            if !preview.conflictingPlaylists.isEmpty {
                Text("同名歌单：\(preview.conflictingPlaylists.joined(separator: "、"))。合并时会把歌曲并进现有歌单。")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
        }
        .padding(SodaSpacing.lg)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
    }

    private func exportBackup() {
        do {
            shareURL = try library.exportBackupFile()
            UserDefaults.standard.set(Date().timeIntervalSince1970,
                                      forKey: "soda.lastBackupExport")
        } catch {
            message = "导出失败：\(error.localizedDescription)"
        }
    }

    private func pickBackup() {
        LocalAudioPicker.present(types: [.json, .plainText, .data], multiple: false) { urls in
            guard let url = urls.first else { return }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 400_000_000)
                do {
                    let data = try Data(contentsOf: url)
                    preview = try library.previewBackup(data: data)
                    pendingData = data
                    message = nil
                } catch {
                    preview = nil
                    pendingData = nil
                    message = "这个文件读不了：\(error.localizedDescription)"
                }
            }
        }
    }

    private func apply(strategy: SodaBackupStrategy) {
        guard let pendingData else { return }
        do {
            let result = try library.importBackup(data: pendingData, strategy: strategy)
            message = result.summary
            preview = nil
            self.pendingData = nil
        } catch {
            message = "恢复失败：\(error.localizedDescription)"
        }
    }
}
