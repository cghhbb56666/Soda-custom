import SwiftUI

// Soda home (centre tab): six sections — 发现 / 场景 / 画像 /
// 记忆 / 音频实验室 / 智能资料库. Every entry reuses the
// existing destination view unchanged; this page only arranges
// the doors. There is no hub card stacking the same discovery /
// radio / mood entries a second time, and backup / EQ /
// AutoMix are direct cards here instead of buried in settings.

struct SodaHomeView: View {
    @EnvironmentObject var library: Library
    @EnvironmentObject var player: Player
    // One cover slot for both immersive surfaces: two separate
    // fullScreenCover modifiers on one view can swallow each
    // other's presentation, the same trap SongRow avoids.
    private enum HomeCover: Identifiable {
        case visualizer, coverFlow
        var id: String {
            switch self {
            case .visualizer: return "visualizer"
            case .coverFlow: return "coverFlow"
            }
        }
    }
    @State private var cover: HomeCover?

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: SodaSpacing.xxl) {
                    SodaPageHeader(eyebrow: "Soda 5.0", title: "Soda",
                                   subtitle: "发现、场景、画像、记忆和工坊，都在这里。")
                    SodaHomeDynamicStrip()
                    CodaCardsSection()
                    discoverySection
                    sceneSection
                    profileSection
                    memorySection
                    audioLabSection
                    smartLibrarySection
                    Color.clear.frame(height: 96)
                }
                .padding(.horizontal, SodaLayout.inset)
                .padding(.top, SodaSpacing.sm)
            }
            .themeBackground()
            .navigationTitle("Soda")
            .navigationBarTitleDisplayMode(.inline)
        }
        .fullScreenCover(item: $cover) { item in
            switch item {
            case .visualizer:
                SodaVisualizerView()
                    .environmentObject(player)
                    .environmentObject(library)
            case .coverFlow:
                CoverFlowView()
                    .environmentObject(player)
                    .environmentObject(library)
            }
        }
    }

    private func grid<Content: View>(
        @ViewBuilder content: () -> Content) -> some View {
        return LazyVGrid(
            columns: [GridItem(.adaptive(minimum: 160),
                               spacing: SodaSpacing.md)],
            spacing: SodaSpacing.md) {
            content()
        }
    }

    private var discoverySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "发现",
                              subtitle: "从你的听歌记录出发，接着往下听")
            NavigationLink { SodaNowView() } label: {
                SodaQuickAction(
                    title: "Soda Now",
                    detail: player.current.map {
                        "正在播放 \($0.name) · \($0.artist)"
                    } ?? "现在听什么，一眼看清",
                    icon: "waveform.circle.fill", emphasized: true)
                    .contentShape(Rectangle())
            }.buttonStyle(.plain)
            grid {
                NavigationLink { SodaDiscoveryView() } label: {
                    SodaQuickAction(title: "智能发现",
                                    detail: "每日推荐与相似歌曲",
                                    icon: "sparkles")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaRadioView() } label: {
                    SodaQuickAction(title: "Soda 电台",
                                    detail: "一直播下去",
                                    icon: "dot.radiowaves.left.and.right")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var sceneSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "场景",
                              subtitle: "按现在的状态选歌、看歌")
            grid {
                NavigationLink { SodaMoodView() } label: {
                    SodaQuickAction(title: "心情",
                                    detail: "按现在的心情选歌",
                                    icon: "face.smiling")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { cover = .visualizer } label: {
                    SodaQuickAction(title: "律动工坊",
                                    detail: "跟着真实声音律动",
                                    icon: "waveform")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                Button { cover = .coverFlow } label: {
                    SodaQuickAction(title: "Cover Flow",
                                    detail: "翻封面找歌",
                                    icon: "rectangle.stack.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var profileSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "画像",
                              subtitle: "只用这台手机上的听歌记录")
            grid {
                NavigationLink { SodaDNAView() } label: {
                    SodaQuickAction(title: "音乐基因",
                                    detail: "你的听歌画像",
                                    icon: "waveform.path.ecg")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaIntelligenceView() } label: {
                    SodaQuickAction(title: "听歌洞察",
                                    detail: "日周月趋势",
                                    icon: "chart.bar.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { ReportView() } label: {
                    SodaQuickAction(title: "听歌报告",
                                    detail: "你的听歌足迹",
                                    icon: "chart.bar.doc.horizontal.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var memorySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "记忆",
                              subtitle: "以前听过的歌，还在这里")
            grid {
                NavigationLink { SodaMemoriesView() } label: {
                    SodaQuickAction(title: "音乐回忆",
                                    detail: "以前听过的歌",
                                    icon: "clock.arrow.circlepath")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }

    private var audioLabSection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "音频实验室",
                              subtitle: "均衡器和切歌方式，直接在这里调")
            grid {
                NavigationLink { SodaAudioLabView() } label: {
                    SodaQuickAction(title: "均衡器",
                                    detail: "音质信息与均衡器",
                                    icon: "slider.horizontal.3")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                // AutoMix is a switch, not a page: the card
                // itself toggles it, no trip into settings.
                VStack(alignment: .leading, spacing: SodaSpacing.md) {
                    HStack {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.headline.weight(.semibold))
                            .foregroundStyle(sodaColor)
                            .frame(width: 38, height: 38)
                        Spacer()
                        Toggle("AutoMix", isOn: $player.autoMix)
                            .labelsHidden()
                            .controlSize(.small)
                    }
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AutoMix").font(.headline)
                            .foregroundStyle(.primary).lineLimit(1)
                        Text(player.autoMix ? "切歌交叉淡化已开"
                             : "切歌交叉淡化已关")
                            .font(.caption).foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(SodaSpacing.lg)
                .frame(maxWidth: .infinity, minHeight: 112,
                       alignment: .leading)
                .background(Color.primary.opacity(0.04),
                            in: RoundedRectangle(
                                cornerRadius: SodaRadius.card,
                                style: .continuous))
                .overlay(RoundedRectangle(
                    cornerRadius: SodaRadius.card, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.08),
                                  lineWidth: 0.5))
            }
        }
    }

    private var smartLibrarySection: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            SodaSectionHeader(title: "智能资料库",
                              subtitle: "整理、智能歌单和备份")
            grid {
                NavigationLink { SodaSmartLibraryView() } label: {
                    SodaQuickAction(title: "智能资料库",
                                    detail: "整理与智能歌单",
                                    icon: "music.note.list")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
                NavigationLink { SodaBackupView() } label: {
                    SodaQuickAction(title: "备份",
                                    detail: "导出、预览与恢复",
                                    icon: "externaldrive.fill")
                        .contentShape(Rectangle())
                }.buttonStyle(.plain)
            }
        }
    }
}
