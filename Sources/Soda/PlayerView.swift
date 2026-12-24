import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import CoreImage
import PhotosUI


private struct AppleControlMetrics {
    let scale: CGFloat
    // Width sets the natural size; height caps it on short screens
    // and lets the rhythm breathe a little on tall ones, so the
    // page adapts instead of stretching one fixed layout.
    init(width: CGFloat, height: CGFloat) {
        let widthScale = min(1.15, max(0.90, width / 356))
        let heightScale = min(1.14, max(0.78, height / 740))
        scale = min(widthScale, heightScale)
    }
    var progressHeight: CGFloat { 52 * scale }
    var progressGap: CGFloat { 24 * scale }
    var transportHeight: CGFloat { 82 * scale }
    var transportGap: CGFloat { 36 * scale }
    var volumeHeight: CGFloat { 32 * scale }
    var utilityGap: CGFloat { 4 * scale }
    var utilityHeight: CGFloat { 50 * scale }
    var trackHeight: CGFloat { 7 * scale }
    var totalHeight: CGFloat { 280 * scale }
    var controlsHeight: CGFloat {
        progressHeight + progressGap + transportHeight + transportGap
            + volumeHeight + utilityGap + utilityHeight
    }
}

// System volume, one source of truth: the value shown is always
// AVAudioSession.outputVolume, observed live so hardware buttons
// and Control Center move the bar too. Dragging writes back
// through a real MPVolumeView slider (the only public route to
// the device volume). The bare MPVolumeView alone could sit at
// zero on entry: created before the session was active, its
// internal slider never refreshed until first touched.
@MainActor
final class SystemVolume: ObservableObject {
    static let shared = SystemVolume()
    @Published private(set) var value: Float
    private var observation: NSKeyValueObservation?

    init() {
        let session = AVAudioSession.sharedInstance()
        value = session.outputVolume
        observation = session.observe(\.outputVolume, options: [.initial, .new]) { [weak self] session, _ in
            let level = session.outputVolume
            Task { @MainActor in self?.value = level }
        }
    }

    func refresh() {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        value = AVAudioSession.sharedInstance().outputVolume
    }

    func show(_ level: Float) { value = min(max(level, 0), 1) }
}

/// Hidden MPVolumeView kept in the hierarchy purely as the write
/// path to the device volume; the visible bar is drawn by
/// SystemVolumeSlider from the observed system value.
private struct VolumeWriteBridge: UIViewRepresentable {
    final class Writer {
        weak var slider: UISlider?
        func set(_ level: Float) {
            guard let slider else { return }
            slider.setValue(level, animated: false)
            slider.sendActions(for: .valueChanged)
        }
    }
    let writer: Writer
    func makeUIView(context: Context) -> MPVolumeView {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, policy: .longFormAudio, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
        let view = MPVolumeView(frame: CGRect(x: 0, y: 0, width: 120, height: 32))
        view.showsRouteButton = false
        view.showsVolumeSlider = true
        view.alpha = 0.01
        view.isUserInteractionEnabled = false
        writer.slider = view.subviews.first { $0 is UISlider } as? UISlider
        return view
    }
    func updateUIView(_ uiView: MPVolumeView, context: Context) {
        if writer.slider == nil {
            writer.slider = uiView.subviews.first { $0 is UISlider } as? UISlider
        }
    }
}

struct SystemVolumeSlider: View {
    var trackHeight: CGFloat = AppleSliderStyle.trackHeight
    @ObservedObject private var volume = SystemVolume.shared
    @State private var bridge = VolumeWriteBridge.Writer()

    var body: some View {
        AppleSlider(fraction: Double(volume.value), accessibilityTitle: "系统音量",
                    trackHeight: trackHeight) { fraction in
            let level = Float(fraction)
            volume.show(level)
            bridge.set(level)
        } onEnded: { fraction in
            bridge.set(Float(fraction))
            volume.refresh()
        }
        .background {
            VolumeWriteBridge(writer: bridge)
                .frame(width: 120, height: 32)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        .onAppear { volume.refresh() }
    }
}

private struct RoutePicker: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.tintColor = .white
        picker.activeTintColor = UIColor(sodaColor)
        return picker
    }
    func updateUIView(_ uiView: AVRoutePickerView, context: Context) {
        uiView.tintColor = .white
        uiView.activeTintColor = UIColor(sodaColor)
    }
}

private enum AppleSliderStyle {
    static let trackHeight: CGFloat = 5
    static let trackOpacity: Double = 0.25
    static let draggingThumbDiameter: CGFloat = 13
    static let hoveringThumbDiameter: CGFloat = 11
    static let thumbShadowOpacity: Double = 0.3
    static let thumbShadowRadius: CGFloat = 2
    static let thumbShadowOffset: CGFloat = 1
}

private struct AppleSliderRail: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var fraction: Double
    var fillColor: Color = .white
    var trackColor: Color = .white.opacity(AppleSliderStyle.trackOpacity)
    var trackHeight: CGFloat = AppleSliderStyle.trackHeight
    var thumbDiameter: CGFloat = AppleSliderStyle.draggingThumbDiameter
    var showsThumb = false

    var body: some View {
        GeometryReader { geometry in
            let length = max(0, geometry.size.width)
            let value = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let filledLength = length * value
            ZStack(alignment: .leading) {
                Capsule()
                    .fill(trackColor)
                    .frame(width: length, height: trackHeight)
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [fillColor, fillColor.opacity(0.82)],
                            startPoint: .leading, endPoint: .trailing)
                    )
                    .frame(width: filledLength, height: trackHeight)
                    .opacity(value > 0 ? 1 : 0)
                Circle()
                    .fill(.white)
                    .frame(width: thumbDiameter, height: thumbDiameter)
                    .overlay(Circle().strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .primary.opacity(0.05)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 0.5))
                    .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .standard), value: thumbDiameter)
                    .shadow(color: .black.opacity(AppleSliderStyle.thumbShadowOpacity),
                            radius: AppleSliderStyle.thumbShadowRadius,
                            y: AppleSliderStyle.thumbShadowOffset)
                    .offset(x: filledLength - thumbDiameter / 2)
                    .opacity(showsThumb ? 1 : 0)
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
        }
        .accessibilityHidden(true)
    }
}

private struct AppleSlider: View {
    var fraction: Double
    var accessibilityTitle: String = "播放进度"
    var fillColor: Color = .white
    var trackColor: Color = .white.opacity(AppleSliderStyle.trackOpacity)
    var trackHeight: CGFloat = AppleSliderStyle.trackHeight
    var alwaysShowThumb = false
    var onChanged: (Double) -> Void
    var onEnded: (Double) -> Void = { _ in }
    var onCancelled: () -> Void = { }

    @State private var isHovering = false
    @State private var isDragging = false
    @State private var acceptedGesture = false
    @GestureState private var gestureIsActive = false

    var body: some View {
        GeometryReader { geometry in
            AppleSliderRail(
                fraction: fraction, fillColor: fillColor, trackColor: trackColor,
                trackHeight: trackHeight,
                thumbDiameter: isDragging ? AppleSliderStyle.draggingThumbDiameter
                    : AppleSliderStyle.hoveringThumbDiameter,
                showsThumb: alwaysShowThumb || isDragging || isHovering
            )
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .updating($gestureIsActive) { _, active, _ in active = true }
                    .onChanged { value in
                        guard acceptedGesture || CGRect(origin: .zero, size: geometry.size)
                            .contains(value.startLocation),
                              let fraction = fraction(at: value.location, size: geometry.size) else { return }
                        acceptedGesture = true
                        isDragging = true
                        onChanged(fraction)
                    }
                    .onEnded { value in
                        if acceptedGesture, let fraction = fraction(at: value.location, size: geometry.size) {
                            onEnded(fraction)
                        }
                        isDragging = false
                        acceptedGesture = false
                    }
            )
        }
        .onHover { isHovering = $0 }
        .onChange(of: gestureIsActive) { active in
            guard !active else { return }
            DispatchQueue.main.async {
                guard !gestureIsActive else { return }
                if acceptedGesture { onCancelled() }
                acceptedGesture = false
                isDragging = false
            }
        }
        .onDisappear {
            if acceptedGesture { onCancelled() }
            acceptedGesture = false
            isDragging = false
        }
        .accessibilityElement()
        .accessibilityLabel(accessibilityTitle)
        .accessibilityValue("\(Int((fraction.isFinite ? min(max(fraction, 0), 1) : 0) * 100))%")
        .accessibilityHint("上下滑动调整")
        .accessibilityAdjustableAction { direction in
            let current = fraction.isFinite ? min(max(fraction, 0), 1) : 0
            let next: Double
            switch direction {
            case .increment: next = min(current + 0.05, 1)
            case .decrement: next = max(current - 0.05, 0)
            @unknown default: return
            }
            onChanged(next)
            onEnded(next)
        }
    }

    private func fraction(at point: CGPoint, size: CGSize) -> Double? {
        let length = size.width
        let position = point.x
        guard length.isFinite, length > 0, position.isFinite else { return nil }
        return Double(min(max(position / length, 0), 1))
    }
}


// Player page styles, picked in Settings > Appearance. Classic
// is the original page; each other style restyles the whole page
// (backdrop, artwork, title, scrubber, transport, utility row)
// after its reference render.
enum PlayerStyle: String, CaseIterable, Identifiable {
    case classic, fullscreen, poster, turntable, glass, vinyl
    var id: String { rawValue }
    var name: String {
        switch self {
        case .classic: return "经典"
        case .fullscreen: return "全屏封面"
        case .poster: return "海报"
        case .turntable: return "唱机俯视"
        case .glass: return "毛玻璃卡片"
        case .vinyl: return "黑胶唱片"
        }
    }
    /// What makes this style's lyrics its own, shown in the
    /// in-player style menu so switching is a real choice.
    var lyricFeature: String {
        switch self {
        case .classic: return "左对齐大字，当前行圆点标记"
        case .fullscreen: return "居中舞台大字，逐字点亮带进度"
        case .poster: return "衬线海报字，当前行带时间标记"
        case .turntable: return "金色时间轴节点，紧凑衬线字"
        case .glass: return "每行毛玻璃卡片，当前行最亮"
        case .vinyl: return "轨道编号与唱片环，分隔线排版"
        }
    }
}

// Spinning record wrapper. The angle state lives here, not in
// PlayerView: updating it 20 times a second used to re-render
// the whole player page, which broke the top-bar menu in the
// vinyl and turntable styles (items would not respond).
struct DiscSpin<Content: View>: View {
    let spinning: Bool
    @ViewBuilder var content: () -> Content
    @State private var angle: Double = 0

    var body: some View {
        content()
            .rotationEffect(.degrees(angle))
            .task(id: spinning) {
                guard spinning else { return }
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .milliseconds(50)) }
                    catch { return }
                    // Keep the animation phase bounded during long sessions.
                    angle = (angle + 2.25).truncatingRemainder(dividingBy: 360)
                }
            }
    }
}

/// Average cover colour for the dynamic backdrop, cached per
/// cover so swiping back and forth never recomputes it.
final class CoverColourCache {
    static let shared = CoverColourCache()
    private let cache = NSCache<NSString, UIColor>()
    private let context = CIContext(options: [.useSoftwareRenderer: false])

    func cached(_ key: String) -> Color? {
        cache.object(forKey: key as NSString).map { Color($0) }
    }

    func colour(for song: Song) async -> Color? {
        await colour(key: song.cover ?? song.id, cover: song.cover)
    }



    private func colour(key: String, cover: String?) async -> Color? {
        if let hit = cached(key) { return hit }
        guard let image = await CoverCache.shared.image(for: cover),
              let cg = image.cgImage else { return nil }
        let context = self.context
        let colour = await Task.detached(priority: .userInitiated) { () -> UIColor? in
            let ci = CIImage(cgImage: cg)
            guard let filter = CIFilter(name: "CIAreaAverage",
                                        parameters: [kCIInputImageKey: ci,
                                                     kCIInputExtentKey: CIVector(cgRect: ci.extent)]),
                  let output = filter.outputImage else { return nil }
            var pixel = [UInt8](repeating: 0, count: 4)
            context.render(output, toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                           format: .RGBA8,
                           colorSpace: CGColorSpaceCreateDeviceRGB())
            return UIColor(red: CGFloat(pixel[0]) / 255,
                           green: CGFloat(pixel[1]) / 255,
                           blue: CGFloat(pixel[2]) / 255, alpha: 1)
        }.value
        if let colour { cache.setObject(colour, forKey: key as NSString) }
        return colour.map { Color($0) }
    }
}

struct PlayerView: View {
    /// True when presented with the system zoom transition
    /// (Coda-style, iOS 18+ from the mini player): the system
    /// owns the drag-to-dismiss, so the hand-written right-swipe
    /// below must stand down or the two fight over the finger.
    var systemZoomExit = false
    @EnvironmentObject var player: Player
    @EnvironmentObject var library: Library
    @Environment(\.dismiss) var dismiss
    @Environment(\.accessibilityReduceMotion) var reduceMotion

    // Apple-mode structure: one page, three panels
    // (lyrics / queue / comments) behind the controls. The artwork
    // state and the lyrics state share the same controls tree; queue
    // and comments replace the artwork area in-page (no sheets) and
    // leave only the utility bar at the bottom. No top chrome: the
    // page dismisses by swiping down, like the reference.
    private enum Panel { case lyrics, queue, comments }
    private enum ImmersiveCover: Identifiable {
        case carMode
        var id: String {
            switch self {
            case .carMode: return "carMode"
            }
        }
    }
    @State private var panel: Panel = .lyrics
    @State private var immersiveCover: ImmersiveCover?
    @State private var showLyrics = false
    @State private var controlsCollapsed = false
    @State private var controlsGeneration = 0
    @State private var scrubbing: Double?
    // While the progress bar is being dragged (and briefly after it
    // ends, whichever gesture reports first), the page-level swipe
    // that closes the player must not fire: a rightward scrub is
    // not a request to leave the page.
    @State private var scrubGestureActive = false
    @State private var scrubGestureEndedAt: Date?
    // 照 Coda 退出播放页（用户 2026-12-22 澄清）：从左向右滑，
    // 整页跟手往右移、露出底下的首页，松手过阈值滑出屏幕，
    // 没过就弹回去。以前只有松手过阈值才关，页面不动，不顺手。
    @State private var exitDragX: CGFloat = 0
    @State private var exitDragLocked = false
    @State private var exitDismissing = false
    @State private var bounceScale: CGFloat = 1
    /// Downward drag offset while closing, following the
    /// finger like HAoMusic; springs back under threshold.
    @State private var dismissOffset: CGFloat = 0
    @State private var dismissOffsetX: CGFloat = 0
    @State private var breathScale: CGFloat = 1
    @State private var artistHit: ArtistHit?
    @State private var showPoster = false
    @State private var showRingtone = false
    @State private var editingQueue = false
    @State private var showClearQueueConfirm = false
    @State private var queueMessage: String?
    @State private var resolvingArtist = false
    @State private var artistResolveTask: Task<Void, Never>?
    @State private var artistMessage: String?
    @State private var comments: [SongComment] = []
    @State private var commentsLoading = false
    @ObservedObject private var themeStore = ThemeStore.shared
    // Backdrop glow follows the theme accent; the cover
    // wash sits under it (see coverBackdrop).
    private var backdropPrimary: Color { themeStore.palette.accent }
    private var backdropSecondary: Color { themeStore.palette.accentDeep }
    @State private var backdropDrift = false
    /// Average colour of the current cover, cross-faded on
    /// track change so the backdrop follows the artwork
    /// smoothly instead of snapping or staying theme-only.
    @State private var coverBackdropColour: Color?
    @AppStorage("soda.playerStyle") private var playerStyleRaw = PlayerStyle.classic.rawValue
    @ObservedObject private var systemVolume = SystemVolume.shared
    @State private var knobWriter = VolumeWriteBridge.Writer()
    @State private var knobStartLevel: Float?
    @Environment(\.scenePhase) private var scenePhase
    private var playerStyle: PlayerStyle { PlayerStyle(rawValue: playerStyleRaw) ?? .classic }

    private var glassRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .primary.opacity(0.05)],
                       startPoint: .top, endPoint: .bottom)
    }
    private var onDarkGlassFill: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.16), .white.opacity(0.07)],
                       startPoint: .top, endPoint: .bottom)
    }

    var body: some View {
        GeometryReader { geo in
            // 右滑退出照 Coda 视频：整页先变卡片（缩小+圆角）
            // 再跟手往右滑出，露出底下的首页。
            let exitProgress = min(max(
                exitDragX / max(geo.size.width, 1), 0), 1)
            let exitCard = min(exitProgress * 3, 1)
            // 下滑退出（官方 0.1.1）也走同一套变卡片效果。
            let dragCard = max(exitCard, min(dismissProgress(
                width: geo.size.width, height: geo.size.height) * 3, 1))
            let metrics = AppleControlMetrics(
                width: max(0, min(max(0, min(geo.size.width - 48, 960)) - 16, 420)),
                height: geo.size.height)
            ZStack(alignment: .topLeading) {
                Color.black
                    .frame(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                           height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
                // Backdrop fills the whole screen edge to
                // edge, status bar and home indicator
                // included, like Apple Music: no black
                // band top or bottom. It is centred on
                // the page and only grows past the safe
                // area; shifting it by the insets (the
                // old code) pushed it off one edge.
                backdrop(size: CGSize(
                    width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                    height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom),
                    styled: playerStyle != .classic)
                if let song = player.current {
                    page(song, size: geo.size, metrics: metrics)
                        // Style switches cross-fade the whole
                        // page instead of snapping between the
                        // classic and styled trees.
                        .id(playerStyle)
                        .transition(.opacity.combined(
                            with: .scale(scale: 0.985)))
                        .offset(x: geo.safeAreaInsets.leading,
                                y: geo.safeAreaInsets.top)
                } else {
                    EmptyState(title: "还没播放", icon: "music.note")
                        .foregroundStyle(.white)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .offset(x: geo.safeAreaInsets.leading,
                                y: geo.safeAreaInsets.top)
                }
            }
            // Frame spans the full screen including safe
            // areas: framing to the safe area clipped the
            // backdrop to it, leaving black bands top and
            // bottom (官方 0.1.1 全屏修复).
            .frame(width: geo.size.width + geo.safeAreaInsets.leading + geo.safeAreaInsets.trailing,
                   height: geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom)
            .overlay(alignment: .leading) {
                // 右滑时左边缘一道阴影，和底下首页分开
                // （用渐变不用 shadow，免得整页重绘卡顿）。
                if exitDragX > 0 {
                    LinearGradient(
                        colors: [.black.opacity(0.28), .clear],
                        startPoint: .leading, endPoint: .trailing)
                        .frame(width: 24)
                        .allowsHitTesting(false)
                }
            }
            .overlay(alignment: .top) {
                Capsule()
                    .fill(.white.opacity(0.45))
                    .frame(width: SodaDragMetrics.indicatorWidth,
                           height: SodaDragMetrics.indicatorHeight)
                    .padding(.top, geo.safeAreaInsets.top + 8)
                    .accessibilityHidden(true)
            }
            .clipShape(RoundedRectangle(
                cornerRadius: 38 * dragCard, style: .continuous)
                .inset(by: -80 * (1 - dragCard)))
            .scaleEffect(1 - 0.08 * dragCard)
            // The enlarged frame starts at the safe area
            // origin, so shift it back by the insets to
            // reach the screen edge; exitDragX / dismissOffset
            // are the finger-following exit offsets.
            .offset(x: exitDragX - geo.safeAreaInsets.leading,
                    y: dismissOffset - geo.safeAreaInsets.top)
            .animation(reduceMotion ? nil
                       : .easeInOut(duration: 0.38), value: playerStyle)
            // The close swipe covers the page but never starts in
            // the bottom controls: dragging the progress bar (or the
            // volume slider) rightward used to close the player.
            .simultaneousGesture(dismissDrag(
                pageWidth: geo.size.width,
                pageHeight: geo.size.height,
                excludedBottomHeight: (panel == .lyrics
                    ? metrics.controlsHeight : metrics.utilityHeight) + 32,
                // Down-swipe closes only from the cover state; in
                // lyrics/queue/comments a downward drag is scroll.
                allowDown: panel == .lyrics && !showLyrics),
                including: systemZoomExit ? .none : .all)
        }
        // Player controls are white on the deepened theme backdrop,
        // whatever the theme's own text colour is.
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        // A single presentation slot avoids competing full-screen
        // covers on the same player view (Home uses the same pattern).
        .fullScreenCover(item: $immersiveCover) { destination in
            switch destination {
            case .carMode:
                CarModeView()
                    .environmentObject(player)
                    .environmentObject(library)
                    .sodaDragDismiss()
            }
        }
        .sheet(isPresented: $showPoster) {
            LyricPosterView().environmentObject(player)
                .sodaBottomSheet(.large)
        }
        .sheet(isPresented: $showRingtone) {
            RingtoneView().environmentObject(player).environmentObject(library)
                .sodaBottomSheet(.large)
        }
        .sheet(item: $artistHit) { artist in
            NavigationStack {
                ArtistView(artist: artist)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { artistHit = nil }
                        }
                    }
            }
            .environmentObject(player)
            .environmentObject(library)
            .tint(sodaColor)
            .sodaBottomSheet(.large)
        }
        // Playback failures surface on the player page itself;
        // the root alert sits under this full-screen cover.
        .alert("播放失败", isPresented: Binding(get: { player.error != nil },
                                              set: { if !$0 { player.error = nil } })) {
            Button("一键换线") { player.switchSource() }
            Button("好", role: .cancel) { player.error = nil }
        } message: { Text(player.error ?? "") }
        .alert("提示", isPresented: Binding(get: { artistMessage != nil },
                                           set: { if !$0 { artistMessage = nil } })) {
            Button("好") { artistMessage = nil }
        } message: { Text(artistMessage ?? "") }
        .alert("提示", isPresented: Binding(get: { queueMessage != nil },
                                           set: { if !$0 { queueMessage = nil } })) {
            Button("好") { queueMessage = nil }
        } message: { Text(queueMessage ?? "") }
        .confirmationDialog("清空播放队列？",
                            isPresented: $showClearQueueConfirm,
                            titleVisibility: .visible) {
            Button("清空队列", role: .destructive) {
                player.clearQueue()
                editingQueue = false
            }
            Button("取消", role: .cancel) {}
        } message: {
            Text("正在播放的这首会保留，其他歌曲会从队列移除。")
        }
        .onDisappear {
            artistResolveTask?.cancel()
            artistResolveTask = nil
            resolvingArtist = false
        }
        .onChange(of: player.current?.id) { _ in
            scrubbing = nil
            artistResolveTask?.cancel()
            artistResolveTask = nil
            resolvingArtist = false
            registerControlsActivity()
        }
        .onChange(of: scenePhase) { phase in
            // A system interruption can cancel an in-flight volume drag
            // without delivering DragGesture.onEnded. Release the player
            // page's scrub guard so the next navigation gesture still works.
            if phase != .active, knobStartLevel != nil {
                knobStartLevel = nil
                noteScrubGesture(active: false)
            }
        }
        .onChange(of: player.isPlaying) { _ in registerControlsActivity() }
        .onChange(of: panel) { _ in registerControlsActivity() }
        .task(id: controlsGeneration) {
            guard showLyrics, panel == .lyrics, player.isPlaying, !controlsCollapsed else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            guard !Task.isCancelled, showLyrics, panel == .lyrics, player.isPlaying else { return }
            withAnimation(smoothAnim(0.34)) {
                controlsCollapsed = true
            }
        }
    }

    private func smoothAnim(_ duration: Double) -> Animation? {
        guard !reduceMotion else { return nil }
        if #available(iOS 17, *) { return .smooth(duration: duration) }
        return .spring(response: duration, dampingFraction: 1)
    }

    private func registerControlsActivity() {
        if controlsCollapsed {
            withAnimation(smoothAnim(0.34)) {
                controlsCollapsed = false
            }
        }
        controlsGeneration += 1
    }

    /// Tapping blank lyric space toggles the floating controls.
    private func toggleControlsFromLyrics() {
        if controlsCollapsed {
            registerControlsActivity()
        } else {
            withAnimation(smoothAnim(0.24)) {
                controlsCollapsed = true
            }
        }
    }

    // Backdrop: the theme deepened toward black (white controls
    // stay readable on light themes too) with a slow accent glow.
    private func backdrop(size: CGSize, styled: Bool) -> some View {
        ZStack {
            if styled {
                styledBackdrop(size: size)
                // The five styled pages keep their own backdrop
                // but take a light wash of the cover's average
                // colour, so the page still follows the artwork.
                // Same cached colour the classic backdrop uses.
                LinearGradient(
                    colors: [(coverBackdropColour ?? .clear)
                                .opacity(coverBackdropColour == nil
                                         ? 0 : 0.20),
                             Color.clear],
                    startPoint: .top, endPoint: .bottom)
                    .allowsHitTesting(false)
            } else {
            ThemeBackdrop()
                .frame(width: size.width, height: size.height)
            coverBackdrop(size: size)
            backdropFlowLight(size: size)
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.18), location: 0),
                    .init(color: .black.opacity(0.04), location: 0.5),
                    .init(color: .black.opacity(0.42), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
        // Load the cover colour for every style, not only the
        // classic backdrop that used to own this task.
        .task(id: player.current?.id) {
            guard let song = player.current else { return }
            if let colour = await CoverColourCache.shared
                .colour(for: song), player.current?.id == song.id {
                withAnimation(reduceMotion ? nil
                              : .easeInOut(duration: 0.6)) {
                    coverBackdropColour = colour
                }
            }
        }
    }

    /// Dynamic cover backdrop: the artwork itself, heavily
    /// blurred, under its own average-colour wash. Keyed by
    /// song id with an ease so a track change dissolves from
    /// one cover to the next; the colour is cached per cover,
    /// so skipping back is instant. Reduce Motion keeps the
    /// colour but drops the dissolve.
    @ViewBuilder
    private func coverBackdrop(size: CGSize) -> some View {
        if let song = player.current {
            ZStack {
                CoverImage(cover: song.cover, large: true)
                    .frame(width: size.width, height: size.height)
                    .clipped()
                    .blur(radius: 80)
                    .opacity(0.55)
                    .scaleEffect(1.3)
                LinearGradient(
                    colors: [(coverBackdropColour ?? backdropPrimary)
                                .opacity(0.55),
                             Color.black.opacity(0.55)],
                    startPoint: .top, endPoint: .bottom)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
            .id(song.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.6),
                       value: song.id)
            .task(id: song.id) {
                if let colour = await CoverColourCache.shared
                    .colour(for: song), player.current?.id == song.id {
                    withAnimation(reduceMotion ? nil
                                  : .easeInOut(duration: 0.6)) {
                        coverBackdropColour = colour
                    }
                }
            }
        }
    }

    private var backdropShouldDrift: Bool {
        !reduceMotion && !ProcessInfo.processInfo.isLowPowerModeEnabled
            && scenePhase == .active
    }

    private func backdropFlowLight(size: CGSize) -> some View {
        ZStack {
            Ellipse()
                .fill(RadialGradient(colors: [backdropPrimary, backdropPrimary.opacity(0)],
                                     center: .center, startRadius: 0,
                                     endRadius: size.width * 0.45))
                .frame(width: size.width * 0.9, height: size.height * 0.6)
                .offset(x: -size.width * 0.18 + (backdropDrift ? 24 : -24),
                        y: -size.height * 0.22 + (backdropDrift ? -16 : 16))
            Ellipse()
                .fill(RadialGradient(colors: [backdropSecondary, backdropSecondary.opacity(0)],
                                     center: .center, startRadius: 0,
                                     endRadius: size.width * 0.42))
                .frame(width: size.width * 0.85, height: size.height * 0.55)
                .offset(x: size.width * 0.22 + (backdropDrift ? -24 : 24),
                        y: size.height * 0.2 + (backdropDrift ? 16 : -16))
            Ellipse()
                .fill(RadialGradient(colors: [.white, .white.opacity(0)],
                                     center: .center, startRadius: 0,
                                     endRadius: size.width * 0.28))
                .frame(width: size.width * 0.55, height: size.height * 0.38)
                .offset(x: size.width * 0.05 + (backdropDrift ? 18 : -18),
                        y: -size.height * 0.05 + (backdropDrift ? -12 : 12))
        }
        .frame(width: size.width, height: size.height)
        .opacity(0.36)
        .clipped()
        .onAppear { backdropDrift = backdropShouldDrift }
        .onChange(of: scenePhase) { _ in backdropDrift = backdropShouldDrift }
        .onChange(of: reduceMotion) { _ in backdropDrift = backdropShouldDrift }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.6),
                   value: backdropDrift)
    }

    @ViewBuilder
    private func page(_ song: Song, size: CGSize, metrics: AppleControlMetrics) -> some View {
        let inset = min(24, max(16, size.width * 0.06))
        let width = max(0, min(size.width - inset * 2, 960))
        let controlsWidth = max(0, min(width - 16, 420))
        // Vertical rhythm follows the actual height: compact on
        // short screens, a little more air on tall ones, and the
        // utility row never hugs the bottom edge.
        let topPadding = min(34, max(10, size.height * 0.038))
        let bottomPadding = min(20, max(8, size.height * 0.02))
        let titleTop = min(22, max(8, size.height * 0.024))
        let titleBottom = min(14, max(4, size.height * 0.014))
        let titleBlockHeight = 56 + titleTop + titleBottom
        let availableHeight = size.height - topPadding - bottomPadding
        let coverSize = max(0, min(width,
            availableHeight - metrics.controlsHeight - titleBlockHeight))
        let showsArtwork = panel == .lyrics && !showLyrics
        let showsFullControls = panel == .lyrics
        if size.width > size.height {
            landscapePage(song, size: size, metrics: metrics)
        } else if playerStyle != .classic {
            if showsArtwork {
                styledPage(song, size: size, metrics: metrics)
            } else {
                styledPanelPage(song, size: size, metrics: metrics)
            }
        } else {
        ZStack(alignment: .bottom) {
            // Header + panel layer (lyrics / queue / comments). The
            // header slides away in the artwork state.
            VStack(spacing: 8) {
                HStack(spacing: 12) {
                    artworkPlaceholder(side: 72, expanded: false)
                    titleRow(song).frame(maxWidth: .infinity)
                }
                .frame(width: controlsWidth)
                .frame(minHeight: 72)
                .fixedSize(horizontal: false, vertical: true)
                .offset(y: showsArtwork && !reduceMotion ? 40 : 0)
                .opacity(showsArtwork ? 0 : 1)
                .animation(reduceMotion ? nil : (showsArtwork ? smoothAnim(0.24) : smoothAnim(0.40)?.delay(0.08)), value: showsArtwork)

                panelContent(song, metrics: metrics)
                    .frame(width: controlsWidth)
                    .frame(maxHeight: .infinity)
                    .padding(.bottom, showsFullControls ? 0 : metrics.utilityHeight)
                    .scaleEffect(!showsArtwork || reduceMotion ? 1 : 0.90)
                    .animation(reduceMotion ? nil : .interpolatingSpring(mass: 1, stiffness: 350, damping: 40, initialVelocity: 0), value: showsArtwork)
                    .opacity(showsArtwork ? 0 : 1)
                    .animation(reduceMotion ? nil : .timingCurve(0.42, 0, 0.58, 1, duration: 0.18), value: showsArtwork)
            }
            .frame(width: controlsWidth)
            .allowsHitTesting(!showsArtwork)
            .accessibilityHidden(showsArtwork)

            // Artwork layer: cover fills the space above the title
            // row; the controls' height is reserved underneath.
            VStack(spacing: 0) {
                artworkPlaceholder(side: coverSize, expanded: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                titleRow(song)
                    .frame(width: controlsWidth, alignment: .leading)
                    .frame(minHeight: 56)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.top, titleTop)
                    .padding(.bottom, titleBottom)
                Color.clear.frame(height: metrics.controlsHeight)
                    .accessibilityHidden(true)
            }
            .frame(width: width)
            .offset(y: showsArtwork || reduceMotion ? 0 : -300)
            .opacity(showsArtwork ? 1 : 0)
            .allowsHitTesting(showsArtwork)
            .accessibilityHidden(!showsArtwork)
            .animation(smoothAnim(showsArtwork ? 0.22 : 0.24)?.delay(showsArtwork ? 0.07 : 0),
                value: showsArtwork)

            sharedArtwork(song, width: width, controlsWidth: controlsWidth,
                          coverSize: coverSize, availableHeight: availableHeight,
                          titleBlockHeight: titleBlockHeight,
                          metrics: metrics, expanded: showsArtwork)

            // One controls tree for both presentations. Queue and
            // comments keep only the utility bar.
            Group {
                if showsFullControls {
                    controls(width: controlsWidth, metrics: metrics)
                } else {
                    utilityBar
                        .frame(width: controlsWidth, height: metrics.utilityHeight)
                }
            }
            .allowsHitTesting(!showsFullControls || !controlsCollapsed)
            .accessibilityHidden(showsFullControls && controlsCollapsed)
        }
        .frame(width: width)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        // Cap the page at the safe-area size the GeometryReader
        // reported. The backdrop ignores the safe area and
        // expands the surrounding stack to the full screen; without
        // this cap the page stretches with it, the utility row ends
        // up 8pt from the screen edge instead of 8pt above the home
        // indicator, and the cover floats far above the title.
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
        }
    }


    // Landscape player: artwork on the left, title and controls
    // on the right, the same two-column shape as the reference
    // landscape page. Every style uses it: the styled pages are
    // portrait compositions and clipped sideways, and a listener
    // who turns the phone must keep cover, title, scrubber,
    // transport, lyrics, queue and comments all reachable.
    private func landscapePage(_ song: Song, size: CGSize,
                               metrics: AppleControlMetrics) -> some View {
        let side = max(120, min(size.height - 64, size.width * 0.40))
        let rightWidth = max(260, size.width - side - 72)
        let showsArtwork = panel == .lyrics && !showLyrics
        return HStack(spacing: 24) {
            VStack(spacing: 12) {
                artwork(song, side: side, expanded: true)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                            if panel == .lyrics {
                                showLyrics.toggle()
                            } else {
                                panel = .lyrics
                                showLyrics = false
                            }
                        }
                        registerControlsActivity()
                    }
                    .accessibilityLabel(showsArtwork ? "显示歌词" : "显示封面")
                qualityPill(border: .white.opacity(0.28), text: .white.opacity(0.92))
            }
            .frame(width: side)
            VStack(spacing: 8) {
                titleRow(song)
                if showsArtwork {
                    Spacer(minLength: 0)
                    controls(width: rightWidth, metrics: metrics)
                } else {
                    panelContent(song, metrics: metrics)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    if panel == .lyrics {
                        scrubber(metrics: metrics)
                        transport(width: rightWidth, height: metrics.transportHeight)
                    }
                    utilityBar.frame(height: metrics.utilityHeight)
                }
            }
            .frame(width: rightWidth)
        }
        .padding(.horizontal, 24)
        .frame(width: size.width, height: size.height)
        .foregroundStyle(.white)
    }

    private func dismissProgress(width: CGFloat,
                                 height: CGFloat) -> CGFloat {
        max(SodaMotion.dragProgress(offset: dismissOffset,
                                    pageLength: height),
            SodaMotion.dragProgress(offset: dismissOffsetX,
                                    pageLength: width))
    }

    private func dismissDrag(pageWidth: CGFloat = 0,
                             pageHeight: CGFloat = 0,
                             excludedBottomHeight: CGFloat = 0,
                             allowDown: Bool = true) -> some Gesture {
        // 右滑跟手（照 Coda）：拖动中整页 1:1 跟着手指往右，
        // 松手滑过约 1/4 屏宽或快速右甩就滑出屏幕退出，
        // 不够就弹回原位。竖直方向占主导时不接管，歌词照常滚。
        func excluded(_ value: DragGesture.Value) -> Bool {
            if scrubGestureActive { return true }
            if let endedAt = scrubGestureEndedAt,
               Date().timeIntervalSince(endedAt) < 0.6 { return true }
            if excludedBottomHeight > 0, pageHeight > 0,
               value.startLocation.y >= pageHeight - excludedBottomHeight {
                return true
            }
            return false
        }
        // 全局坐标：页面本身在跟手移动，用本地坐标 translation
        // 会被页面位移反馈抵消，越滑越不跟手（build169 实测
        // 和 Coda 差很多）。方向一旦锁定为右滑就一直跟手，
        // 中途竖直分量变大也不停。
        return DragGesture(minimumDistance: 0, coordinateSpace: .global)
            .onChanged { value in
                guard !exitDismissing, !excluded(value) else { return }
                let w = value.translation.width
                let h = value.translation.height
                if !exitDragLocked {
                    // 下滑跟手（官方 0.1.1）：竖直占主导时整页
                    // 跟着手指往下，松手过阈值关闭、没过弹回。
                    if allowDown, h > 0, h > abs(w) {
                        dismissOffset = h
                        return
                    }
                    guard w > 8, w > abs(h) * 1.15 else { return }
                    exitDragLocked = true
                    dismissOffset = 0
                }
                exitDragX = max(0, w - 8)
            }
            .onEnded { value in
                // A drag that started on the progress bar is a scrub,
                // however far right it travelled (see excluded()).
                if excluded(value) {
                    exitDragLocked = false
                    if exitDragX != 0 {
                        withAnimation(.spring(response: 0.32,
                                              dampingFraction: 0.86)) {
                            exitDragX = 0
                        }
                    }
                    return
                }
                let w = value.translation.width, h = value.translation.height
                let width = pageWidth > 0
                    ? pageWidth : UIScreen.main.bounds.width
                let flick = value.predictedEndTranslation.width
                let wasLocked = exitDragLocked
                exitDragLocked = false
                if wasLocked,
                   (exitDragX > max(70, width * 0.22)
                    || flick > width * 0.55) {
                    // 先把整页滑出屏幕再无动画关掉 cover，
                    // 不然系统还会再播一遍下滑关闭动画。
                    exitDismissing = true
                    withAnimation(.easeOut(duration: 0.22)) {
                        exitDragX = width + 40
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.23) {
                        var transaction = Transaction()
                        transaction.disablesAnimations = true
                        withTransaction(transaction) { dismiss() }
                    }
                } else if allowDown, h > 90, h > abs(w), exitDragX == 0 {
                    dismiss()
                } else if exitDragX != 0 || dismissOffset != 0 {
                    withAnimation(.spring(response: 0.32,
                                          dampingFraction: 0.86)) {
                        exitDragX = 0
                        dismissOffset = 0
                    }
                }
            }
    }

    private func noteScrubGesture(active: Bool) {
        if active {
            scrubGestureActive = true
            scrubGestureEndedAt = nil
        } else {
            scrubGestureActive = false
            scrubGestureEndedAt = Date()
        }
    }

    @ViewBuilder
    private func panelContent(_ song: Song, metrics: AppleControlMetrics) -> some View {
        switch panel {
        case .lyrics:
            if player.lyrics.isInstrumental {
                VStack(spacing: 12) {
                    Image(systemName: "music.quarternote.3")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 56, height: 56)
                        .background(onDarkGlassFill, in: Circle())
                        .overlay(Circle().strokeBorder(glassRim, lineWidth: 0.5))
                    Text("纯音乐，请欣赏")
                        .font(.system(size: 15))
                        .foregroundStyle(.white.opacity(0.55))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !player.lyrics.isEmpty {
                LyricsView(presentation: playerStyle.lyricsPresentation, bottomOverlayHeight: controlsCollapsed ? 0 : metrics.controlsHeight,
                           onTapBlank: { toggleControlsFromLyrics() },
                           onSeek: { registerControlsActivity() },
                           onControlsVisibility: { visible in
                               if visible {
                                   registerControlsActivity()
                               } else if !controlsCollapsed {
                                   withAnimation(smoothAnim(0.24)) {
                                       controlsCollapsed = true
                                   }
                               }
                           })
                    .id(song.id)
            } else if player.lyricsLoading {
                ProgressView().controlSize(.small).tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if player.lyrics.loadFailed {
                VStack(spacing: 12) {
                    Text("歌词加载失败")
                        .foregroundStyle(.white.opacity(0.7))
                    Button("重试") { player.retryLyrics() }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 20).padding(.vertical, 9)
                        .background(onDarkGlassFill, in: Capsule())
                        .overlay(Capsule().strokeBorder(glassRim,
                                                        lineWidth: 0.5))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Text("暂无歌词")
                    .foregroundStyle(.white.opacity(0.45))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        case .queue:
            queuePanel(accent: sodaColor)
        case .comments:
            commentsPanel(song)
        }
    }

    private func queuePanel(accent: Color) -> some View {
        // Header stays fixed; only the rows scroll. The editing
        // List must not nest inside a ScrollView: nested scrolling
        // broke row dragging and deletion gestures.
        VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                queueModeButton(icon: "arrow.right", label: "顺序播放",
                                active: !player.shuffle && !player.repeatOne) {
                    player.shuffle = false; player.repeatOne = false
                }
                queueModeButton(icon: "shuffle", label: "随机播放",
                                active: player.shuffle) {
                    player.shuffle.toggle()
                    if player.shuffle { player.repeatOne = false }
                }
                queueModeButton(icon: "repeat.1", label: "单曲循环",
                                active: player.repeatOne) {
                    player.repeatOne.toggle()
                    if player.repeatOne { player.shuffle = false }
                }
                Spacer()
            }
            HStack(spacing: 8) {
                Toggle("AutoMix", isOn: $player.autoMix)
                    .toggleStyle(.switch)
                    .tint(accent)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.8))
                Spacer()
            }
            HStack {
                Text(player.queue.isEmpty ? "继续播放"
                     : "继续播放 · \(player.queue.count) 首")
                    .font(.title3.bold()).tracking(-0.4)
                    .foregroundStyle(.white)
                Spacer()
                if player.queue.count > 1 {
                    Button("清空队列") { showClearQueueConfirm = true }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white.opacity(0.85))
                }
                Button(editingQueue ? "完成" : "编辑队列") { editingQueue.toggle() }
                    .font(.caption.weight(.semibold)).foregroundStyle(.white.opacity(0.85))
            }
            if editingQueue {
                List {
                    // Offset identity: the same song can sit in
                    // the queue twice, and song-id identity made
                    // those rows collide.
                    ForEach(Array(player.queue.enumerated()),
                            id: \.offset) { _, song in
                        queueRow(song, accent: accent)
                    }
                    .onMove { player.moveQueue(from: $0, to: $1) }
                    .onDelete { offsets in
                        // Deleting the playing song used to do
                        // nothing silently; say why instead.
                        if offsets.contains(where: {
                            player.queue.indices.contains($0)
                                && player.queue[$0].id == player.current?.id
                        }) {
                            queueMessage = "正在播放的歌曲不能从队列删除，先切到下一首再删。"
                        }
                        player.removeFromQueue(at: offsets)
                    }
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets())
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .environment(\.editMode, .constant(.active))
                .frame(maxHeight: .infinity)
            } else {
                // Long-press drag reorders without entering
                // edit mode, and rows swipe for next/delete,
                // like the system queue. The move writes the
                // real queue, never a display copy.
                List {
                    ForEach(Array(player.queue.enumerated()),
                            id: \.offset) { index, song in
                        queueRow(song, accent: accent)
                            .listRowBackground(Color.clear)
                            .listRowInsets(EdgeInsets())
                            .listRowSeparator(.hidden)
                            .swipeActions(edge: .trailing,
                                          allowsFullSwipe: false) {
                                Button(role: .destructive) {
                                    if song.id == player.current?.id {
                                        queueMessage = "正在播放的歌曲不能从队列删除，先切到下一首再删。"
                                    }
                                    player.removeFromQueue(
                                        at: IndexSet([index]))
                                } label: {
                                    Label("移出队列",
                                          systemImage: "trash")
                                }
                                Button {
                                    player.playNext(song)
                                } label: {
                                    Label("下一首播放",
                                          systemImage: "text.line.first.and.arrowtriangle.forward")
                                }
                                .tint(accent)
                            }
                    }
                    .onMove { player.moveQueue(from: $0, to: $1) }
                }
                .listStyle(.plain)
                .scrollContentBackground(.hidden)
                .frame(maxHeight: .infinity)
            }
        }
    }

    private func queueModeButton(icon: String, label: String, active: Bool,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(label, systemImage: icon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(active ? Color.black.opacity(0.85) : .white.opacity(0.8))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(active ? AnyShapeStyle(Color.white.opacity(0.85))
                                   : AnyShapeStyle(onDarkGlassFill),
                            in: Capsule())
                .overlay(Capsule().strokeBorder(glassRim, lineWidth: 0.5))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }

    private func queueRow(_ song: Song, accent: Color) -> some View {
        let isCurrent = player.current?.id == song.id
        return Button {
            // While editing, a tap is for dragging/deleting, not
            // for switching songs.
            guard !editingQueue else { return }
            registerControlsActivity()
            player.play(song, in: player.queue)
        } label: {
            HStack(spacing: 12) {
                CoverImage(cover: song.cover)
                    .frame(width: 48, height: 48).clipped()
                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .font(.body.weight(.semibold))
                        .foregroundStyle(isCurrent ? accent : .white)
                        .lineLimit(1)
                    Text(song.artist)
                        .font(.footnote)
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                Spacer()
                if isCurrent {
                    Image(systemName: "waveform")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accent)
                }
                Text(song.durationText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.white.opacity(0.45))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 8)
            .background {
                if isCurrent {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(LinearGradient(
                            colors: [accent.opacity(0.16), accent.opacity(0.05)],
                            startPoint: .leading, endPoint: .trailing))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func commentsPanel(_ song: Song) -> some View {
        Group {
            if commentsLoading {
                ProgressView().tint(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if comments.isEmpty {
                VStack(spacing: 12) {
                    Image(systemName: "text.bubble")
                        .font(.system(size: 24, weight: .light))
                        .foregroundStyle(.white.opacity(0.8))
                        .frame(width: 56, height: 56)
                        .background(onDarkGlassFill, in: Circle())
                        .overlay(Circle().strokeBorder(glassRim, lineWidth: 0.5))
                    Text("暂无评论")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.45))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView(showsIndicators: false) {
                    LazyVStack(alignment: .leading, spacing: 18) {
                        ForEach(comments) { comment in
                            HStack(alignment: .top, spacing: 10) {
                                CoverImage(cover: comment.avatar)
                                    .frame(width: 36, height: 36).clipped()
                                    .clipShape(Circle())
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack {
                                        Text(comment.nickname)
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Spacer()
                                        Label("\(comment.liked)", systemImage: "hand.thumbsup")
                                            .font(.caption)
                                            .foregroundStyle(.white.opacity(0.6))
                                    }
                                    Text(comment.content)
                                        .font(.body)
                                        .foregroundStyle(.white.opacity(0.9))
                                    Text(comment.timeText)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.45))
                                }
                            }
                        }
                    }
                    .padding(.bottom, 16)
                }
            }
        }
        .task(id: song.id) {
            guard panel == .comments else { return }
            commentsLoading = true
            comments = []
            let loaded = await SearchService.comments(for: song)
            if !Task.isCancelled {
                comments = loaded
                commentsLoading = false
            }
        }
    }

    private func artworkPlaceholder(side: CGFloat, expanded: Bool) -> some View {
        Color.clear
            .frame(width: side, height: side)
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .onTapGesture {
                registerControlsActivity()
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    if expanded {
                        showLyrics = true
                    } else {
                        panel = .lyrics
                        showLyrics = false
                    }
                }
            }
            .accessibilityLabel(expanded ? "显示歌词" : "显示大封面")
    }

    // One artwork overlay travels between the large page frame and
    // the 72pt header frame; page details animate underneath it.
    private func sharedArtwork(_ song: Song, width: CGFloat, controlsWidth: CGFloat,
                               coverSize: CGFloat, availableHeight: CGFloat,
                               titleBlockHeight: CGFloat,
                               metrics: AppleControlMetrics, expanded: Bool) -> some View {
        let areaHeight = max(0, availableHeight - metrics.controlsHeight - titleBlockHeight)
        // Extra height goes a little more above the cover than
        // below it, keeping cover and title grouped on tall screens.
        let largeFrame = CGRect(x: (width - coverSize) / 2,
                                y: max(0, (areaHeight - coverSize) * 0.58),
                                width: coverSize, height: coverSize)
        let frame = expanded ? largeFrame
            : CGRect(x: (width - controlsWidth) / 2, y: 0, width: 72, height: 72)
        let pausedInset = expanded && !player.isPlaying ? frame.width * (1 - 0.74) / 2 : 0
        let displayed = frame.insetBy(dx: pausedInset, dy: pausedInset)
        return artwork(song, side: displayed.width, expanded: expanded)
            .position(x: displayed.midX, y: displayed.midY)
            .animation(smoothAnim(0.30), value: expanded)
            .animation(smoothAnim(0.48), value: player.isPlaying)
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    // Artwork card: square, radius 12, placeholder white 0.06 +
    // music.note 48pt, shadow by play state (playing 0.34/26/15,
    // paused 0.18/14/8), paused shrink to 0.74, bounce on play.
    private func artwork(_ song: Song, side: CGFloat, expanded: Bool) -> some View {
        let displayed = side
        return ZStack {
            Rectangle().fill(.white.opacity(0.06))
                .overlay {
                    if song.cover == nil {
                        Image(systemName: "music.note")
                            .font(.system(size: 48, weight: .light))
                            .foregroundStyle(.white.opacity(0.32))
                    }
                }
            if song.cover != nil {
                CoverImage(cover: song.cover, large: true)
                    .id(song.id)
                    .transition(.opacity)
                    // Dynamic cover on the player page: a slow push
                    // inside the frame while playing (the same
                    // motion as the lock-screen loop), still when
                    // paused, off, or Reduce Motion is on.
                    .scaleEffect(expanded && player.dynamicCover && !reduceMotion ? breathScale : 1)
            }
        }
        .frame(width: displayed, height: displayed)
        .clipped()
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .strokeBorder(glassRim, lineWidth: 0.5))
        .background {
            if expanded {
                Ellipse()
                    .fill(RadialGradient(
                        colors: [backdropPrimary
                                     .opacity(player.isPlaying ? 0.45 : 0.25),
                                 backdropPrimary.opacity(0)],
                        center: .center, startRadius: 0,
                        endRadius: displayed * 0.55))
                    .frame(width: displayed, height: displayed)
                    .scaleEffect(0.92)
                    .offset(y: 18)
            }
        }
        .shadow(color: .black.opacity(expanded ? (player.isPlaying ? 0.34 : 0.18) : 0),
                radius: expanded ? (player.isPlaying ? 26 : 14) : 0,
                y: expanded ? (player.isPlaying ? 15 : 8) : 0)
        .scaleEffect(expanded ? bounceScale : 1)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: song.id)
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.3), value: player.isPlaying)
        .task(id: expanded && player.isPlaying && !reduceMotion) { await bounce() }
        .task(id: expanded && player.isPlaying && player.dynamicCover && !reduceMotion) {
            await breathe()
        }
    }

    private func breathe() async {
        breathScale = 1
        guard player.isPlaying, player.dynamicCover, !reduceMotion else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeInOut(duration: 6).repeatForever(autoreverses: true)) {
            breathScale = 1.08
        }
    }

    private func bounce() async {
        bounceScale = 1
        guard player.isPlaying, !reduceMotion else { return }
        await Task.yield()
        guard !Task.isCancelled else { return }
        withAnimation(.easeOut(duration: 0.17)) { bounceScale = 1.055 }
        do { try await Task.sleep(for: .milliseconds(170)) } catch { return }
        guard !Task.isCancelled else { return }
        if #available(iOS 17, *) {
            withAnimation(.spring(duration: 0.42, bounce: 0.24)) { bounceScale = 1 }
        } else {
            withAnimation(.spring(response: 0.42, dampingFraction: 0.76)) { bounceScale = 1 }
        }
    }


    // MARK: - Player styles (whole page, after the reference renders)

    private var cream: Color { Color(red: 0.96, green: 0.92, blue: 0.85) }
    private var amber: Color { Color(red: 0.98, green: 0.62, blue: 0.25) }
    private var gold: Color { Color(red: 0.85, green: 0.68, blue: 0.42) }

    private func styledBackdrop(size: CGSize) -> some View {
        Group {
            switch playerStyle {
            case .vinyl:
                ZStack {
                    Color(red: 0.035, green: 0.030, blue: 0.028)
                    RadialGradient(colors: [amber.opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.18, y: 0.10),
                                   startRadius: 0, endRadius: size.width * 0.85)
                    RadialGradient(colors: [backdropPrimary.opacity(0.20), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.38),
                                   startRadius: 0, endRadius: size.width * 0.75)
                    RadialGradient(colors: [.clear, .black.opacity(0.55)],
                                   center: .center,
                                   startRadius: size.width * 0.42,
                                   endRadius: size.height * 0.72)
                }
            case .poster:
                ZStack {
                    Color(red: 0.02, green: 0.02, blue: 0.02)
                    RadialGradient(colors: [Color(red: 0.45, green: 0.36, blue: 0.26).opacity(0.16), .clear],
                                   center: UnitPoint(x: 0.5, y: 0.34),
                                   startRadius: 0, endRadius: size.width * 0.8)
                }
            case .turntable:
                woodBackground(size: size)
            case .glass:
                bokehBackdrop(size: size)
            case .fullscreen:
                ZStack {
                    Color.black
                    if let song = player.current, song.cover != nil {
                        CoverImage(cover: song.cover, large: true)
                            .frame(width: size.width, height: size.height)
                            .clipped()
                            .id(song.id)
                            .transition(.opacity)
                    }
                    LinearGradient(
                        stops: [
                            .init(color: .black.opacity(0.38), location: 0),
                            .init(color: .black.opacity(0.04), location: 0.32),
                            .init(color: .black.opacity(0.10), location: 0.62),
                            .init(color: .black.opacity(0.62), location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
            case .classic:
                Color.black
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    // Walnut plinth: horizontal grain drawn once per size, warm
    // browns with darker streaks and a soft top light.
    private func woodBackground(size: CGSize) -> some View {
        Canvas { context, canvasSize in
            let rect = CGRect(origin: .zero, size: canvasSize)
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [
                    Color(red: 0.47, green: 0.29, blue: 0.17),
                    Color(red: 0.39, green: 0.23, blue: 0.13),
                    Color(red: 0.31, green: 0.18, blue: 0.10),
                ]),
                startPoint: .zero,
                endPoint: CGPoint(x: canvasSize.width * 0.3, y: canvasSize.height)))
            func rnd(_ i: Int) -> Double {
                let v = sin(Double(i) * 127.1 + 311.7) * 43758.5453
                return v - floor(v)
            }
            for i in 0..<120 {
                let baseY = canvasSize.height * CGFloat(i) / 120
                    + CGFloat(rnd(i)) * 6 - 3
                let phase = rnd(i + 500) * 6.28
                let amp = 1.5 + rnd(i + 900) * 3.5
                var path = Path()
                path.move(to: CGPoint(x: -12, y: baseY))
                var x: CGFloat = -12
                while x < canvasSize.width + 12 {
                    x += 26
                    let y = baseY + CGFloat(sin(Double(x) * 0.012 + phase)) * amp
                        + CGFloat(sin(Double(x) * 0.003 + phase * 2)) * amp * 1.6
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                let dark = i % 3 != 0
                context.stroke(path, with: .color(
                    dark ? Color(red: 0.16, green: 0.08, blue: 0.04)
                        .opacity(0.10 + rnd(i + 77) * 0.16)
                        : Color(red: 0.62, green: 0.42, blue: 0.26)
                        .opacity(0.06 + rnd(i + 31) * 0.08)),
                    lineWidth: i % 9 == 0 ? 2.0 : 0.9)
            }
            // A few grain knots.
            for i in 0..<5 {
                let cx = canvasSize.width * CGFloat(0.15 + rnd(i + 41) * 0.7)
                let cy = canvasSize.height * CGFloat(0.12 + rnd(i + 63) * 0.76)
                for ring in 0..<4 {
                    let w = CGFloat(26 + ring * 18)
                    let h = w * 0.36
                    context.stroke(
                        Path(ellipseIn: CGRect(x: cx - w / 2, y: cy - h / 2,
                                               width: w, height: h)),
                        with: .color(Color(red: 0.15, green: 0.08, blue: 0.04)
                            .opacity(0.16 - Double(ring) * 0.03)),
                        lineWidth: 1.1)
                }
            }
            context.fill(Path(rect), with: .linearGradient(
                Gradient(colors: [.white.opacity(0.10), .clear, .black.opacity(0.28)]),
                startPoint: .zero,
                endPoint: CGPoint(x: 0, y: canvasSize.height)))
        }
    }

    // Theme backdrop with soft accent bokeh orbs, like the glass render.
    private func bokehBackdrop(size: CGSize) -> some View {
        let orbs: [(CGFloat, CGFloat, CGFloat, Double)] = [
            (0.12, 0.16, 0.34, 0.20), (0.86, 0.10, 0.26, 0.16),
            (0.78, 0.42, 0.40, 0.22), (0.08, 0.55, 0.30, 0.18),
            (0.30, 0.78, 0.44, 0.24), (0.92, 0.82, 0.32, 0.18),
            (0.55, 0.24, 0.22, 0.14), (0.18, 0.92, 0.28, 0.16),
        ]
        return ZStack {
            ThemeBackdrop()
                .frame(width: size.width, height: size.height)
            ForEach(Array(orbs.enumerated()), id: \.offset) { _, orb in
                Circle()
                    .fill(RadialGradient(
                        colors: [themeStore.palette.accentLight
                            .opacity(orb.3), .clear],
                        center: .center, startRadius: 0,
                        endRadius: size.width * orb.2 / 2))
                    .frame(width: size.width * orb.2, height: size.width * orb.2)
                    .position(x: size.width * orb.0, y: size.height * orb.1)
            }
            LinearGradient(
                stops: [
                    .init(color: .black.opacity(0.30), location: 0),
                    .init(color: .clear, location: 0.30),
                    .init(color: .black.opacity(0.18), location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
    }

    private func styledPage(_ song: Song, size: CGSize,
                            metrics: AppleControlMetrics) -> some View {
        Group {
            switch playerStyle {
            case .vinyl: vinylPage(song, size: size, metrics: metrics)
            case .fullscreen: fullscreenPage(song, size: size, metrics: metrics)
            case .poster: posterPage(song, size: size, metrics: metrics)
            case .turntable: turntablePage(song, size: size, metrics: metrics)
            case .glass: glassPage(song, size: size, metrics: metrics)
            case .classic: EmptyView()
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .foregroundStyle(.white)
        .onAppear { SystemVolume.shared.refresh() }
    }

    // MARK: - Styled lyrics / queue / comments pages
    //
    // The five styles keep their own page in every state: opening
    // lyrics or the queue no longer falls back to the classic
    // layout. Same backdrop, ink, accent and transport as the
    // artwork page of the chosen style.

    private var styledInk: Color {
        switch playerStyle {
        case .vinyl, .poster, .turntable: return cream
        default: return .white
        }
    }

    private var styledAccent: Color {
        switch playerStyle {
        case .vinyl: return amber
        case .turntable: return gold
        case .poster: return cream
        default: return .white
        }
    }

    private var styledPlayGlyph: Color {
        switch playerStyle {
        case .vinyl: return Color(red: 0.10, green: 0.08, blue: 0.06)
        case .turntable: return Color(red: 0.16, green: 0.10, blue: 0.05)
        default: return .black
        }
    }

    private var styledSerif: Bool {
        switch playerStyle {
        case .glass, .classic: return false
        default: return true
        }
    }

    private var styledPanelTitle: String {
        switch panel {
        case .lyrics: return "歌词"
        case .queue: return "播放列表"
        case .comments: return "评论"
        }
    }

    private var styledTopLabel: String {
        switch playerStyle {
        case .poster, .glass: return "NOW PLAYING"
        case .turntable: return "WALNUT TURNTABLE"
        case .vinyl: return "黑胶唱片"
        default: return "正在播放"
        }
    }

    private func styledPanelPage(_ song: Song, size: CGSize,
                                 metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        return VStack(spacing: 0) {
            styledTopBar(song, glassCircles: playerStyle == .glass) {
                VStack(spacing: 3) {
                    Text(styledTopLabel)
                        .font(.system(size: playerStyle == .poster || playerStyle == .glass
                                      ? 12 : 13, weight: .medium))
                        .tracking(playerStyle == .poster || playerStyle == .glass ? 4 : 1)
                        .foregroundStyle(styledInk.opacity(0.85))
                    Text(styledPanelTitle)
                        .font(.system(size: 15, weight: .semibold,
                                      design: styledSerif ? .serif : .default))
                        .foregroundStyle(styledInk)
                }
                .shadow(color: .black.opacity(0.4), radius: 6, y: 2)
            }
            .padding(.horizontal, 18)
            styledPanelHeader(song, s: s)
                .padding(.horizontal, 24)
                .padding(.top, 8 * s)
                .padding(.bottom, 12 * s)
            styledPanelContent(song, metrics: metrics)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .padding(.horizontal, 16)
            styledPanelBottom(song, metrics: metrics, s: s)
                .padding(.top, 12 * s)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .foregroundStyle(.white)
        .padding(.bottom, 10)
        .onAppear { SystemVolume.shared.refresh() }
    }

    private func styledPanelHeader(_ song: Song, s: CGFloat) -> some View {
        let thumbWidth: CGFloat = playerStyle == .poster ? 42 : 56
        let thumbRadius: CGFloat = playerStyle == .vinyl || playerStyle == .turntable
            ? 28 : playerStyle == .poster ? 6 : playerStyle == .glass ? 14 : 12
        return HStack(spacing: 14) {
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    panel = .lyrics
                    showLyrics = false
                }
            } label: {
                CoverImage(cover: song.cover)
                    .frame(width: thumbWidth, height: 56)
                    .clipped()
                    .clipShape(RoundedRectangle(cornerRadius: thumbRadius,
                                                style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: thumbRadius,
                                              style: .continuous)
                        .strokeBorder(styledAccent.opacity(0.45), lineWidth: 0.7)
                        .allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.4), radius: 10, y: 5)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("回到封面")
            VStack(alignment: .leading, spacing: 3) {
                Text(song.name)
                    .font(.system(size: 21 * s, weight: .semibold,
                                  design: styledSerif ? .serif : .default))
                    .foregroundStyle(styledInk)
                    .lineLimit(1).minimumScaleFactor(0.65)
                artistButton(song,
                             font: styledSerif
                                 ? .system(size: 14 * s, design: .serif).italic()
                                 : .system(size: 14 * s),
                             color: styledInk.opacity(0.78))
                if playerStyle == .turntable {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(player.isPlaying
                                  ? Color(red: 1.0, green: 0.82, blue: 0.45)
                                  : cream.opacity(0.35))
                            .frame(width: 6, height: 6)
                        Text("Model T-01 · 33⅓ RPM")
                            .font(.system(size: 10)).tracking(1.2)
                            .foregroundStyle(cream.opacity(0.65))
                    }
                }
            }
            .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            Spacer(minLength: 8)
            likeButton(song, color: styledInk,
                       filled: playerStyle == .vinyl || playerStyle == .turntable
                           ? styledAccent : sodaColor,
                       size: 21, glassCircle: playerStyle == .glass)
        }
    }

    @ViewBuilder
    private func styledPanelContent(_ song: Song,
                                    metrics: AppleControlMetrics) -> some View {
        Group {
            switch panel {
            case .lyrics:
                if player.lyrics.isInstrumental {
                    VStack(spacing: 12) {
                        Image(systemName: "music.quarternote.3")
                            .font(.system(size: 24, weight: .light))
                            .foregroundStyle(styledInk.opacity(0.85))
                        Text("纯音乐，请欣赏")
                            .font(.system(size: 15,
                                          design: styledSerif ? .serif : .default))
                            .foregroundStyle(styledInk.opacity(0.6))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if !player.lyrics.isEmpty {
                    LyricsView(presentation: playerStyle.lyricsPresentation, tint: styledInk, serif: styledSerif)
                        .id(song.id)
                        .padding(.horizontal, 14)
                } else if player.lyricsLoading {
                    ProgressView().controlSize(.small).tint(styledInk)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if player.lyrics.loadFailed {
                    VStack(spacing: 12) {
                        Text("歌词加载失败")
                            .font(.system(size: 15,
                                          design: styledSerif ? .serif : .default))
                            .foregroundStyle(styledInk.opacity(0.7))
                        Button("重试") { player.retryLyrics() }
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(styledInk)
                            .padding(.horizontal, 20).padding(.vertical, 9)
                            .background(Color.white.opacity(0.12),
                                        in: Capsule())
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    Text("暂无歌词")
                        .font(.system(size: 15,
                                      design: styledSerif ? .serif : .default))
                        .foregroundStyle(styledInk.opacity(0.5))
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            case .queue:
                queuePanel(accent: styledAccent)
                    .padding(.horizontal, 8)
            case .comments:
                commentsPanel(song)
                    .padding(.horizontal, 8)
            }
        }
        .background { styledPanelContainer }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(styledAccent.opacity(0.28), lineWidth: 0.6)
            .allowsHitTesting(false))
    }

    @ViewBuilder
    private var styledPanelContainer: some View {
        switch playerStyle {
        case .fullscreen, .glass:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(.ultraThinMaterial)
                .overlay(LinearGradient(
                    colors: [.black.opacity(0.22), .black.opacity(0.10)],
                    startPoint: .top, endPoint: .bottom)
                    .clipShape(RoundedRectangle(cornerRadius: 24,
                                                style: .continuous)))
                .allowsHitTesting(false)
        case .turntable:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color(red: 0.14, green: 0.08, blue: 0.05).opacity(0.62))
                .allowsHitTesting(false)
        case .vinyl:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.045))
                .allowsHitTesting(false)
        default:
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .fill(Color.white.opacity(0.04))
                .allowsHitTesting(false)
        }
    }

    private func styledPanelBottom(_ song: Song,
                                   metrics: AppleControlMetrics,
                                   s: CGFloat) -> some View {
        let controls = VStack(spacing: 0) {
            styledScrubber(metrics: metrics, fill: styledAccent,
                           thin: playerStyle != .glass)
                .padding(.horizontal, 10)
            styledTransport(s: s, icon: styledInk, playFill: styledInk,
                            playGlyph: styledPlayGlyph, accent: styledAccent)
            HStack(spacing: 0) {
                styledUtilityButton(
                    icon: "photo", label: "封面",
                    color: styledInk.opacity(0.55), s: s,
                    glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .lyrics
                        showLyrics = false
                    }
                }
                styledUtilityButton(
                    icon: "quote.bubble", label: "歌词",
                    color: panel == .lyrics ? styledAccent : styledInk.opacity(0.55),
                    s: s, glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .lyrics
                        showLyrics = true
                    }
                }
                styledUtilityButton(
                    icon: "list.bullet", label: "播放列表",
                    color: panel == .queue ? styledAccent : styledInk.opacity(0.55),
                    s: s, glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(
                    icon: "text.bubble", label: "评论",
                    color: panel == .comments ? styledAccent : styledInk.opacity(0.55),
                    s: s, glassCircle: playerStyle == .glass) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .comments
                    }
                }
                airplayUtility(label: "AirPlay", color: styledInk.opacity(0.8),
                               s: s, glassCircle: playerStyle == .glass)
            }
            .padding(.horizontal, 6)
        }
        return Group {
            if playerStyle == .fullscreen || playerStyle == .glass {
                controls
                    .padding(.horizontal, 10)
                    .padding(.top, 8 * s)
                    .padding(.bottom, 10 * s)
                    .background(.ultraThinMaterial,
                                in: RoundedRectangle(cornerRadius: 28,
                                                     style: .continuous))
                    .overlay {
                        LinearGradient(colors: [.white.opacity(0.14), .clear],
                                       startPoint: .topLeading, endPoint: .center)
                            .clipShape(RoundedRectangle(cornerRadius: 28,
                                                        style: .continuous))
                            .allowsHitTesting(false)
                    }
                    .overlay(RoundedRectangle(cornerRadius: 28,
                                              style: .continuous)
                        .strokeBorder(.white.opacity(0.38), lineWidth: 0.6)
                        .allowsHitTesting(false))
                    .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                    .padding(.horizontal, 16)
            } else {
                controls
                    .padding(.horizontal, 14)
            }
        }
    }

    private func showLyricsFromArtwork() {
        registerControlsActivity()
        withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
            showLyrics = true
        }
    }

    private func styledTopBar<Center: View>(
        _ song: Song, glassCircles: Bool = false,
        @ViewBuilder center: () -> Center
    ) -> some View {
        HStack(spacing: 0) {
            Button { dismiss() } label: {
                ZStack {
                    if glassCircles {
                        Circle().fill(.ultraThinMaterial).frame(width: 42, height: 42)
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 16, weight: .medium))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("收起播放页")
            Spacer(minLength: 8)
            center()
            Spacer(minLength: 8)
            Menu {
                moreMenuItems(song, includeAddPlaylist: true)
            } label: {
                ZStack {
                    if glassCircles {
                        Circle().fill(.ultraThinMaterial).frame(width: 42, height: 42)
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                    }
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .medium))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .frame(height: 48)
    }

    private func qualityPill(border: Color, text: Color, icon: String = "waveform") -> some View {
        Menu {
            ForEach(Quality.allCases) { q in
                Button { player.setQuality(q) } label: {
                    if player.quality == q {
                        Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                    } else { Text("\(q.name) · \(q.detail)") }
                }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 11, weight: .semibold))
                Text(player.activePlatformLabel.isEmpty
                     ? player.actualQualityLabel
                     : "\(player.actualQualityLabel) · \(player.activePlatformLabel)")
                    .font(.system(size: 12, weight: .semibold))
            }
            .foregroundStyle(text)
            .padding(.horizontal, 13)
            .frame(minHeight: SodaLayout.touchTarget)
            .contentShape(Capsule())
            .background {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(LinearGradient(
                    colors: [.white.opacity(0.30), .white.opacity(0.06)],
                    startPoint: .top, endPoint: .bottom))
            }
            .overlay(Capsule().strokeBorder(
                LinearGradient(colors: [.white.opacity(0.55), border],
                               startPoint: .top, endPoint: .bottom),
                lineWidth: 0.6))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .accessibilityLabel("选择音质，实际\(player.actualQualityLabel)，最高\(player.quality.name)，拿不到时自动降档")
    }

    private func styledScrubber(metrics: AppleControlMetrics, fill: Color,
                                thin: Bool = true) -> some View {
        PlayerScrubber(clock: player.clock, metrics: metrics,
                       scrubbing: $scrubbing,
                       onActivity: registerControlsActivity,
                       onScrubbingChanged: noteScrubGesture,
                       fillColor: fill,
                       trackHeightOverride: thin ? 3 : 6,
                       badgeCenter: false, rightTotal: true,
                       alwaysThumb: true, timeSize: 12.5)
    }

    private func styledTransport(s: CGFloat, icon: Color, playFill: Color,
                                 playGlyph: Color, accent: Color,
                                 height: CGFloat? = nil) -> some View {
        let h = height ?? 76 * s
        let playSide = min(68 * s, h - 6)
        return HStack(spacing: 0) {
            Button {
                registerControlsActivity(); player.shuffle.toggle()
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "shuffle")
                        .font(.system(size: 19 * s, weight: .medium))
                    Circle().fill(player.shuffle ? accent : .clear)
                        .frame(width: 4, height: 4)
                }
                .foregroundStyle(icon.opacity(player.shuffle ? 1 : 0.85))
                .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 52 * s))
            .accessibilityLabel("随机播放")
            .accessibilityValue(player.shuffle ? "已开启" : "")
            Button {
                registerControlsActivity(); player.previous()
            } label: {
                Image(systemName: "backward.fill")
                    .font(.system(size: 30 * s, weight: .medium))
                    .foregroundStyle(icon)
                    .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 56 * s))
            .accessibilityLabel("上一首")
            Button {
                registerControlsActivity(); player.toggle()
            } label: {
                ZStack {
                    Circle().fill(playFill)
                        .frame(width: playSide, height: playSide)
                        .shadow(color: playFill.opacity(0.35), radius: 18, y: 6)
                    if player.isLoading {
                        ProgressView().tint(playGlyph).scaleEffect(1.3)
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 26 * s, weight: .semibold))
                            .foregroundStyle(playGlyph)
                            .offset(x: player.isPlaying ? 0 : 2)
                    }
                }
                .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: playSide))
            .accessibilityLabel(player.isLoading ? "正在加载" : (player.isPlaying ? "暂停" : "播放"))
            Button {
                registerControlsActivity(); player.next()
            } label: {
                Image(systemName: "forward.fill")
                    .font(.system(size: 30 * s, weight: .medium))
                    .foregroundStyle(icon)
                    .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 56 * s))
            .accessibilityLabel("下一首")
            Button {
                registerControlsActivity(); player.repeatOne.toggle()
            } label: {
                VStack(spacing: 5) {
                    Image(systemName: "repeat")
                        .font(.system(size: 19 * s, weight: .medium))
                        .overlay(alignment: .bottomTrailing) {
                            if player.repeatOne {
                                Text("1")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(.black)
                                    .frame(width: 13, height: 13)
                                    .background(Circle().fill(icon))
                                    .offset(x: 7, y: 5)
                            }
                        }
                    Circle().fill(player.repeatOne ? accent : .clear)
                        .frame(width: 4, height: 4)
                }
                .foregroundStyle(icon.opacity(player.repeatOne ? 1 : 0.85))
                .frame(maxWidth: .infinity).frame(height: h).contentShape(Rectangle())
            }
            .buttonStyle(TransportButtonStyle(diameter: 52 * s))
            .accessibilityLabel("单曲循环")
            .accessibilityValue(player.repeatOne ? "已开启" : "")
        }
    }

    private func styledUtilityButton(icon: String, label: String, color: Color,
                                     s: CGFloat, glassCircle: Bool = false,
                                     action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 6) {
                ZStack {
                    if glassCircle {
                        Circle().fill(.ultraThinMaterial)
                            .frame(width: 46 * s, height: 46 * s)
                            .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                    }
                    Image(systemName: icon)
                        .font(.system(size: 20 * s, weight: .medium))
                }
                .frame(height: glassCircle ? 46 * s : 30 * s)
                if !label.isEmpty {
                    Text(label).font(.system(size: 11 * s))
                }
            }
            .foregroundStyle(color)
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label.isEmpty ? icon : label)
    }

    private func airplayUtility(label: String, color: Color, s: CGFloat,
                                glassCircle: Bool = false) -> some View {
        VStack(spacing: 6) {
            ZStack {
                if glassCircle {
                    Circle().fill(.ultraThinMaterial)
                        .frame(width: 56 * s, height: 56 * s)
                        .overlay(Circle().strokeBorder(.white.opacity(0.35), lineWidth: 0.5))
                }
                RoutePicker().frame(width: 36, height: 36)
            }
            .frame(height: glassCircle ? 46 * s : 30 * s)
            if !label.isEmpty {
                Text(label).font(.system(size: 11 * s))
            }
        }
        .foregroundStyle(color)
        .frame(maxWidth: .infinity)
        .accessibilityLabel("隔空播放")
    }

    private func likeButton(_ song: Song, color: Color, filled: Color,
                            size: CGFloat, glassCircle: Bool = false) -> some View {
        Button { library.toggleLike(song) } label: {
            ZStack {
                if glassCircle {
                    Circle().fill(.ultraThinMaterial)
                        .frame(width: 48, height: 48)
                        .overlay(Circle().strokeBorder(.white.opacity(0.4), lineWidth: 0.5))
                }
                Image(systemName: library.isLiked(song) ? "heart.fill" : "heart")
                    .font(.system(size: size, weight: .medium))
                    .foregroundStyle(library.isLiked(song) ? filled : color)
            }
            .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(library.isLiked(song) ? "取消喜欢" : "我喜欢")
    }

    // Current lyric line, observing the playback clock directly so
    // it advances without republishing the whole player.
    private struct StyledLyricLine: View {
        @ObservedObject var clock: PlaybackClock
        let lyrics: SodaLyrics
        var font: Font = .system(size: 14)
        var color: Color = .white.opacity(0.75)
        var body: some View {
            Text(currentText)
                .font(font).foregroundStyle(color)
                .lineLimit(1).minimumScaleFactor(0.7)
        }
        private var currentText: String {
            guard let i = clock.activeLyricIndex,
                  lyrics.lines.indices.contains(i) else { return "" }
            return lyrics.lines[i].text
        }
    }

    // A real record: grooved black disc, printed label from the
    // cover, rim lettering, fixed light sheen, metal spindle.
    // Grooves and label rotate; the sheen stays with the room.
    private func discView(_ song: Song, side: CGFloat,
                          creamLabel: Bool) -> some View {
        let labelSide = side * 0.35
        return ZStack {
            DiscSpin(spinning: player.isPlaying && !reduceMotion) {
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.17), Color(white: 0.05), .black],
                    center: .center, startRadius: 0, endRadius: side / 2))
                ForEach(0..<30, id: \.self) { i in
                    Circle()
                        .strokeBorder(.white.opacity(i % 5 == 0 ? 0.09 : 0.038),
                                      lineWidth: i % 5 == 0 ? 1.4 : 0.7)
                        .padding(side * (0.018 + CGFloat(i) * 0.0102))
                }
                ZStack {
                    CoverImage(cover: song.cover, large: true)
                        .frame(width: labelSide, height: labelSide)
                        .clipped()
                    (creamLabel
                        ? Color(red: 0.93, green: 0.85, blue: 0.70).opacity(0.52)
                        : Color(red: 0.55, green: 0.30, blue: 0.14).opacity(0.38))
                        .frame(width: labelSide, height: labelSide)
                    LinearGradient(colors: [.black.opacity(0.22), .clear, .black.opacity(0.30)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(width: labelSide, height: labelSide)
                    if creamLabel {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(song.artist)
                                .font(.system(size: max(9, side * 0.030), design: .serif))
                            Text(song.name)
                                .font(.system(size: max(9, side * 0.030), design: .serif))
                        }
                        .foregroundStyle(Color(red: 0.30, green: 0.20, blue: 0.12))
                        .lineLimit(1)
                        .frame(width: labelSide * 0.72, alignment: .leading)
                        .offset(x: -labelSide * 0.06, y: -labelSide * 0.24)
                        Text("SIDE A 33⅓ RPM STEREO")
                            .font(.system(size: max(6, side * 0.017)))
                            .tracking(1)
                            .foregroundStyle(Color(red: 0.35, green: 0.24, blue: 0.15).opacity(0.85))
                            .offset(y: labelSide * 0.34)
                    } else {
                        VStack(spacing: 2) {
                            Text(song.name)
                                .font(.system(size: max(10, side * 0.034), weight: .medium, design: .serif))
                            Text(song.artist)
                                .font(.system(size: max(8, side * 0.026), design: .serif).italic())
                                .opacity(0.85)
                        }
                        .foregroundStyle(cream)
                        .lineLimit(1)
                        .frame(width: labelSide * 0.8)
                        .offset(y: -labelSide * 0.26)
                    }
                    Circle().strokeBorder(.white.opacity(0.28), lineWidth: 0.6)
                        .padding(labelSide * 0.045)
                        .frame(width: labelSide, height: labelSide)
                }
                .frame(width: labelSide, height: labelSide)
                .clipShape(Circle())
                Text("STEREO 33⅓ RPM · SIDE A")
                    .font(.system(size: max(7, side * 0.021)))
                    .tracking(2)
                    .foregroundStyle(.white.opacity(0.38))
                    .rotationEffect(.degrees(90))
                    .offset(x: side * 0.435)
                Text("SODA RECORDS")
                    .font(.system(size: max(6, side * 0.018)))
                    .tracking(1.6)
                    .foregroundStyle(.white.opacity(0.30))
                    .rotationEffect(.degrees(-38))
                    .offset(x: -side * 0.335, y: side * 0.335)
            }
            .frame(width: side, height: side)
            }
            Circle().fill(AngularGradient(
                stops: [
                    .init(color: .clear, location: 0),
                    .init(color: .white.opacity(0.05), location: 0.16),
                    .init(color: .clear, location: 0.30),
                    .init(color: .clear, location: 0.58),
                    .init(color: .white.opacity(0.17), location: 0.74),
                    .init(color: .clear, location: 0.88),
                    .init(color: .clear, location: 1),
                ],
                center: .center))
                .frame(width: side, height: side)
            Circle().strokeBorder(.white.opacity(0.20), lineWidth: 1)
                .frame(width: side, height: side)
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.92), Color(white: 0.38)],
                    center: UnitPoint(x: 0.38, y: 0.36),
                    startRadius: 0, endRadius: side * 0.028))
                    .frame(width: side * 0.045, height: side * 0.045)
                    .overlay(Circle().strokeBorder(.black.opacity(0.45), lineWidth: 0.6))
                Circle().fill(Color(white: 0.06))
                    .frame(width: side * 0.016, height: side * 0.016)
            }
        }
        .frame(width: side, height: side)
        .shadow(color: .black.opacity(0.55), radius: 30, y: 18)
    }

    // Tonearm with pivot base, counterweight, metal tube and
    // headshell; parked outward when paused, on the record when
    // playing.
    private func tonearmView(pivot: CGPoint, needle: CGPoint, frame: CGSize,
                             s: CGFloat, bigBase: Bool) -> some View {
        let dx = needle.x - pivot.x
        let dy = needle.y - pivot.y
        let length = max(hypot(dx, dy), 1)
        let angle = atan2(dx, dy) * 180 / Double.pi
        let dirX = dx / length
        let dirY = dy / length
        let baseSide = (bigBase ? 94 : 66) * s
        return ZStack(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                Capsule()
                    .fill(LinearGradient(colors: [Color(white: 0.30), Color(white: 0.08)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(width: 23 * s, height: 42 * s)
                    .rotationEffect(.degrees(Double(angle)))
                    .position(x: pivot.x - dirX * 32 * s,
                              y: pivot.y - dirY * 32 * s)
                Capsule()
                    .fill(LinearGradient(
                        colors: [Color(white: 0.84), Color(white: 0.38), Color(white: 0.66)],
                        startPoint: .leading, endPoint: .trailing))
                    .frame(width: 6 * s, height: length)
                    .rotationEffect(.degrees(Double(angle)))
                    .position(x: pivot.x + dx / 2, y: pivot.y + dy / 2)
                ZStack {
                    RoundedRectangle(cornerRadius: 3, style: .continuous)
                        .fill(Color(white: 0.13))
                        .frame(width: 17 * s, height: 34 * s)
                        .overlay(RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .strokeBorder(.white.opacity(0.18), lineWidth: 0.5))
                    Circle().fill(.white.opacity(0.75))
                        .frame(width: 3.5 * s, height: 3.5 * s)
                        .offset(x: -4 * s, y: -9 * s)
                    Circle().fill(.white.opacity(0.75))
                        .frame(width: 3.5 * s, height: 3.5 * s)
                        .offset(x: 4 * s, y: -9 * s)
                    Circle().fill(Color(red: 0.98, green: 0.55, blue: 0.18))
                        .frame(width: 5 * s, height: 5 * s)
                        .offset(y: 19 * s)
                }
                .rotationEffect(.degrees(Double(angle) + 16))
                .position(x: needle.x + dirX * 8 * s,
                          y: needle.y + dirY * 8 * s)
            }
            .frame(width: frame.width, height: frame.height)
            .rotationEffect(.degrees(player.isPlaying ? 0 : 9),
                            anchor: UnitPoint(x: pivot.x / frame.width,
                                              y: pivot.y / frame.height))
            .animation(smoothAnim(0.55), value: player.isPlaying)
            ZStack {
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.34), Color(white: 0.10)],
                    center: .center, startRadius: 0, endRadius: baseSide / 2))
                    .frame(width: baseSide, height: baseSide)
                Circle().strokeBorder(.white.opacity(0.16), lineWidth: 1)
                    .frame(width: baseSide, height: baseSide)
                Circle().fill(AngularGradient(
                    colors: [Color(white: 0.78), Color(white: 0.36),
                             Color(white: 0.72), Color(white: 0.32),
                             Color(white: 0.78)],
                    center: .center))
                    .frame(width: baseSide * 0.62, height: baseSide * 0.62)
                Circle().fill(RadialGradient(
                    colors: [Color(white: 0.58), Color(white: 0.18)],
                    center: UnitPoint(x: 0.4, y: 0.38),
                    startRadius: 0, endRadius: baseSide * 0.2))
                    .frame(width: baseSide * 0.38, height: baseSide * 0.38)
                Circle().fill(Color(white: 0.08))
                    .frame(width: 8 * s, height: 8 * s)
                if bigBase {
                    Text("TONEARM")
                        .font(.system(size: 7 * s)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                        .offset(y: -baseSide * 0.40)
                    Text("AUTO")
                        .font(.system(size: 7 * s)).tracking(1.2)
                        .foregroundStyle(.white.opacity(0.5))
                        .offset(x: baseSide * 0.36, y: baseSide * 0.22)
                }
            }
            .position(pivot)
        }
        .frame(width: frame.width, height: frame.height)
        .shadow(color: .black.opacity(0.45), radius: 8, y: 5)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func vinylPage(_ song: Song, size: CGSize,
                           metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let discSide = min(size.width * 0.94, size.height * 0.455)
        let artHeight = discSide + 10
        return VStack(spacing: 0) {
            styledTopBar(song) {
                VStack(spacing: 2) {
                    Text("正在播放")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(cream)
                    Text("黑胶唱片 · \(player.actualQualityLabel)")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.55))
                }
            }
            .padding(.horizontal, 18)
            Color.clear.frame(height: 10)
            ZStack(alignment: .topLeading) {
                discView(song, side: discSide, creamLabel: false)
                    .position(x: size.width / 2, y: artHeight / 2)
                tonearmView(
                    pivot: CGPoint(x: size.width * 0.97, y: 24),
                    needle: CGPoint(x: size.width / 2 + discSide * 0.295,
                                    y: artHeight / 2 - discSide * 0.20),
                    frame: CGSize(width: size.width, height: artHeight),
                    s: s, bigBase: false)
            }
            .frame(width: size.width, height: artHeight)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            Spacer(minLength: 8)
            VStack(spacing: 7) {
                Text(song.name)
                    .font(.system(size: 38 * s, weight: .medium, design: .serif))
                    .foregroundStyle(cream)
                    .lineLimit(1).minimumScaleFactor(0.6)
                HStack(spacing: 0) {
                    Spacer()
                    artistButton(song,
                                 font: .system(size: 18 * s, design: .serif).italic(),
                                 color: cream.opacity(0.82))
                    Spacer()
                }
                qualityPill(border: .white.opacity(0.28), text: cream.opacity(0.9))
                    .padding(.top, 3)
            }
            .padding(.horizontal, 28)
            HStack(spacing: 14) {
                Rectangle().fill(.white.opacity(0.22)).frame(height: 0.6)
                StyledLyricLine(clock: player.clock, lyrics: player.lyrics,
                                font: .system(size: 14),
                                color: .white.opacity(0.72))
                    .layoutPriority(1)
                Rectangle().fill(.white.opacity(0.22)).frame(height: 0.6)
            }
            .frame(height: 30 * s)
            .padding(.horizontal, 34)
            .padding(.top, 6 * s)
            styledScrubber(metrics: metrics, fill: amber)
                .padding(.horizontal, 24)
            styledTransport(s: s, icon: cream, playFill: cream,
                            playGlyph: Color(red: 0.10, green: 0.08, blue: 0.06),
                            accent: amber)
                .padding(.horizontal, 14)
            HStack(spacing: 0) {
                likeButton(song, color: cream, filled: amber, size: 21)
                    .frame(maxWidth: .infinity)
                styledUtilityButton(icon: "quote.bubble", label: "", color: cream, s: s) {
                    showLyricsFromArtwork()
                }
                airplayUtility(label: "", color: cream, s: s)
                styledUtilityButton(icon: "list.bullet", label: "", color: cream, s: s) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "", color: cream, s: s) {
                    if let song = player.current { SodaShare.present(.song(song)) }
                }
            }
            .frame(height: 48 * s)
            .padding(.horizontal, 22)
        }
        .padding(.bottom, 10)
    }

    private func fullscreenPage(_ song: Song, size: CGSize,
                                metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        return VStack(spacing: 0) {
            styledTopBar(song) {
                VStack(spacing: 2) {
                    Text("正在播放")
                        .font(.system(size: 16, weight: .semibold))
                    Text(song.album.isEmpty ? song.artist : "\(song.name) · \(song.album)")
                        .font(.system(size: 12))
                        .foregroundStyle(.white.opacity(0.75))
                        .lineLimit(1)
                }
                .shadow(color: .black.opacity(0.45), radius: 6, y: 2)
            }
            .padding(.horizontal, 18)
            Color.clear
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .contentShape(Rectangle())
                .onTapGesture { showLyricsFromArtwork() }
                .accessibilityLabel("显示歌词")
            HStack(alignment: .bottom, spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(song.name)
                        .font(.system(size: 38 * s, weight: .semibold, design: .serif))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    artistButton(song,
                                 font: .system(size: 18 * s, design: .serif).italic(),
                                 color: .white.opacity(0.88))
                }
                .shadow(color: .black.opacity(0.5), radius: 8, y: 2)
                Spacer(minLength: 8)
                likeButton(song, color: .white, filled: sodaColor, size: 22)
                Button { SodaShare.present(.song(song)) } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 20, weight: .medium))
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("分享")
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 20 * s)
            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    styledTransport(s: s, icon: .white, playFill: .white,
                                    playGlyph: .black, accent: .white,
                                    height: 68 * s)
                        .padding(.horizontal, 8)
                    HStack(spacing: 0) {
                        styledUtilityButton(icon: "quote.bubble", label: "歌词",
                                            color: .white, s: s) {
                            showLyricsFromArtwork()
                        }
                        styledUtilityButton(icon: "list.bullet", label: "播放队列",
                                            color: .white, s: s) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                panel = .queue
                            }
                        }
                        airplayUtility(label: "AirPlay", color: .white, s: s)
                        Menu {
                            ForEach(EQPreset.allCases) { preset in
                                Button { player.eqPreset = preset } label: {
                                    if player.eqPreset == preset {
                                        Label(preset.name, systemImage: "checkmark")
                                    } else { Text(preset.name) }
                                }
                            }
                        } label: {
                            VStack(spacing: 6) {
                                Image(systemName: "slider.horizontal.3")
                                    .font(.system(size: 20 * s, weight: .medium))
                                    .frame(height: 30 * s)
                                Text("音效").font(.system(size: 11 * s))
                            }
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity)
                            .contentShape(Rectangle())
                        }
                        .accessibilityLabel("音效")
                        styledUtilityButton(icon: "text.bubble", label: "评论",
                                            color: .white, s: s) {
                            withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                                panel = .comments
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                }
                .padding(.top, 38 * s)
                .padding(.bottom, 14 * s)
                .background(.ultraThinMaterial,
                            in: RoundedRectangle(cornerRadius: 28, style: .continuous))
                // Sheen and rim are decoration only: as plain
                // overlays they cover the whole card and swallow
                // every tap meant for the buttons underneath.
                .overlay {
                    LinearGradient(colors: [.black.opacity(0.20), .white.opacity(0.08)],
                                   startPoint: .top, endPoint: .bottom)
                        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                        .allowsHitTesting(false)
                }
                .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous)
                    .strokeBorder(.white.opacity(0.38), lineWidth: 0.6)
                    .allowsHitTesting(false))
                .shadow(color: .black.opacity(0.35), radius: 24, y: 12)
                styledScrubber(metrics: metrics, fill: .white)
                    .padding(.horizontal, 20)
                    .offset(y: -13)
            }
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 12)
    }

    private func posterPage(_ song: Song, size: CGSize,
                            metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let posterHeight = min(size.height * 0.605, (size.width - 28) / 0.72)
        let posterWidth = posterHeight * 0.72
        let titleChars = Array(song.name.prefix(8))
        let verticalSize = min(46, max(24, posterHeight * 0.44
            / CGFloat(max(titleChars.count, 1))))
        let trackNumber = (player.queue.firstIndex { $0.id == song.id } ?? 0) + 1
        return VStack(spacing: 0) {
            styledTopBar(song) {
                VStack(spacing: 6) {
                    Text("NOW PLAYING")
                        .font(.system(size: 13, weight: .medium)).tracking(5)
                        .foregroundStyle(cream.opacity(0.92))
                    Rectangle().fill(cream.opacity(0.5))
                        .frame(width: 30, height: 1)
                }
            }
            .padding(.horizontal, 18)
            Spacer(minLength: 6)
            ZStack {
                CoverImage(cover: song.cover, large: true)
                    .frame(width: posterWidth, height: posterHeight)
                    .clipped()
                    .saturation(0.72)
                    .scaleEffect(player.dynamicCover && player.isPlaying && !reduceMotion ? breathScale : 1)
                    .task(id: player.isPlaying && player.dynamicCover && !reduceMotion) {
                        await breathe()
                    }
                LinearGradient(
                    stops: [
                        .init(color: Color(red: 0.36, green: 0.30, blue: 0.24).opacity(0.20), location: 0),
                        .init(color: .clear, location: 0.45),
                        .init(color: .black.opacity(0.62), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
                    .frame(width: posterWidth, height: posterHeight)
                    .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 7) {
                    Text("A SILENT FILM FOR LISTENING")
                        .font(.system(size: 9, weight: .medium)).tracking(2.2)
                    Rectangle().fill(cream.opacity(0.65)).frame(width: 26, height: 1)
                    Text("一张关于沉默的电影原声")
                        .font(.system(size: 11, design: .serif))
                }
                .foregroundStyle(cream.opacity(0.9))
                .frame(width: posterWidth, height: posterHeight,
                       alignment: .topLeading)
                .padding(18)
                .allowsHitTesting(false)
                VStack(alignment: .leading, spacing: 9) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("MUSIC BY").font(.system(size: 8)).tracking(1.6)
                            .opacity(0.75)
                        Text(song.artist).font(.system(size: 12, design: .serif))
                    }
                    if !song.album.isEmpty {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("ALBUM").font(.system(size: 8)).tracking(1.6)
                                .opacity(0.75)
                            Text(song.album).font(.system(size: 12, design: .serif))
                                .lineLimit(1)
                        }
                    }
                    Text("SODA · ORIGINAL SOUNDTRACK")
                        .font(.system(size: 8)).tracking(1.4).opacity(0.8)
                }
                .foregroundStyle(cream.opacity(0.92))
                .frame(width: posterWidth, height: posterHeight,
                       alignment: .bottomLeading)
                .padding(18)
                .allowsHitTesting(false)
                VStack(spacing: 10) {
                    VStack(spacing: 6) {
                        ForEach(Array(titleChars.enumerated()), id: \.offset) { _, ch in
                            Text(String(ch))
                                .font(.system(size: verticalSize, weight: .medium, design: .serif))
                        }
                    }
                    .foregroundStyle(cream)
                    .shadow(color: .black.opacity(0.5), radius: 6, y: 2)
                    Rectangle().fill(cream.opacity(0.6)).frame(width: 1, height: 54)
                    Text("IN THE SILENCE")
                        .font(.system(size: 9)).tracking(3)
                        .foregroundStyle(cream.opacity(0.85))
                        .fixedSize()
                        .rotationEffect(.degrees(90))
                        .frame(width: 14, height: 118)
                    Rectangle().fill(cream.opacity(0.6)).frame(width: 1, height: 40)
                    VStack(spacing: 1) {
                        Text("NO.").font(.system(size: 8)).tracking(1.4)
                        Text(String(format: "%02d", trackNumber))
                            .font(.system(size: 15, design: .serif))
                    }
                    .foregroundStyle(cream.opacity(0.92))
                    Text("✦ OFFICIAL SELECTION")
                        .font(.system(size: 7.5)).tracking(1.2)
                        .foregroundStyle(cream.opacity(0.8))
                        .fixedSize()
                }
                .frame(width: posterWidth, height: posterHeight,
                       alignment: .topTrailing)
                .padding(.top, 20)
                .padding(.trailing, 16)
                .allowsHitTesting(false)
            }
            .frame(width: posterWidth, height: posterHeight)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.14), lineWidth: 0.6)
                .allowsHitTesting(false))
            .shadow(color: .black.opacity(0.55), radius: 28, y: 16)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            Spacer(minLength: 8)
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(song.name)
                        .font(.system(size: 26 * s, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.65)
                    HStack(spacing: 4) {
                        artistButton(song, font: .system(size: 16 * s),
                                     color: .white.opacity(0.75))
                        if !song.album.isEmpty {
                            Text("— \(song.album)")
                                .font(.system(size: 16 * s))
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                    }
                    if !song.album.isEmpty {
                        Text("\(song.album) · \(player.actualQualityLabel)")
                            .font(.system(size: 14 * s))
                            .foregroundStyle(.white.opacity(0.5))
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                likeButton(song, color: cream, filled: sodaColor, size: 22)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6 * s)
            styledScrubber(metrics: metrics, fill: cream)
                .padding(.horizontal, 24)
            styledTransport(s: s, icon: cream, playFill: cream,
                            playGlyph: .black, accent: cream,
                            height: 64 * s)
                .padding(.horizontal, 14)
            HStack(spacing: 0) {
                styledUtilityButton(icon: "mic", label: "歌词", color: cream, s: s) {
                    showLyricsFromArtwork()
                }
                airplayUtility(label: "隔空播放", color: cream, s: s)
                styledUtilityButton(icon: "list.bullet", label: "播放队列",
                                    color: cream, s: s) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "分享",
                                    color: cream, s: s) {
                    if let song = player.current { SodaShare.present(.song(song)) }
                }
            }
            .padding(.horizontal, 26)
        }
        .padding(.bottom, 10)
    }

    private func turntablePage(_ song: Song, size: CGSize,
                               metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let platter = min(size.width * 0.90, size.height * 0.44)
        let artHeight = platter + 6
        return VStack(spacing: 0) {
            styledTopBar(song) {
                qualityPill(border: cream.opacity(0.45), text: cream)
            }
            .padding(.horizontal, 18)
            ZStack(alignment: .topLeading) {
                discView(song, side: platter, creamLabel: true)
                    .position(x: size.width * 0.375, y: artHeight / 2)
                tonearmView(
                    pivot: CGPoint(x: size.width * 0.86, y: platter * 0.28),
                    needle: CGPoint(x: size.width * 0.375 + platter * 0.32,
                                    y: platter * 0.62),
                    frame: CGSize(width: size.width, height: artHeight),
                    s: s, bigBase: true)
            }
            .frame(width: size.width, height: artHeight)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            HStack(alignment: .top, spacing: 0) {
                VStack(alignment: .leading, spacing: 7) {
                    HStack(spacing: 7) {
                        Circle()
                            .fill(player.isPlaying
                                  ? Color(red: 1.0, green: 0.82, blue: 0.45)
                                  : cream.opacity(0.35))
                            .frame(width: 7, height: 7)
                            .shadow(color: amber.opacity(player.isPlaying ? 0.9 : 0),
                                    radius: 6)
                        Text("POWER")
                            .font(.system(size: 10)).tracking(2)
                    }
                    Text("WALNUT\nTURNTABLE")
                        .font(.system(size: 13, weight: .medium)).tracking(2.4)
                        .lineSpacing(3)
                    Rectangle().fill(cream.opacity(0.45))
                        .frame(width: 118, height: 0.7)
                    Text("Model T-01\n33⅓ RPM")
                        .font(.system(size: 11)).lineSpacing(3)
                        .opacity(0.85)
                }
                .foregroundStyle(cream.opacity(0.92))
                .padding(.top, 8)
                Spacer(minLength: 8)
                volumeKnob(s: s)
            }
            .frame(height: 118 * s)
            .padding(.horizontal, 28)
            ZStack {
                VStack(spacing: 5) {
                    Text(song.name)
                        .font(.system(size: 34 * s, weight: .medium, design: .serif))
                        .foregroundStyle(cream)
                        .lineLimit(1).minimumScaleFactor(0.6)
                    artistButton(song, font: .system(size: 17 * s),
                                 color: cream.opacity(0.85))
                    Text(song.album.isEmpty ? "\(player.actualQualityLabel)"
                         : "《\(song.album)》 · \(player.actualQualityLabel)")
                        .font(.system(size: 14 * s))
                        .foregroundStyle(cream.opacity(0.65))
                        .lineLimit(1)
                }
                .padding(.horizontal, 64)
                HStack(spacing: 0) {
                    Spacer()
                    likeButton(song, color: cream, filled: amber, size: 21)
                }
                .padding(.trailing, 24)
            }
            .padding(.bottom, 6 * s)
            styledScrubber(metrics: metrics, fill: gold)
                .padding(.horizontal, 36)
            styledTransport(s: s, icon: cream, playFill: cream,
                            playGlyph: Color(red: 0.16, green: 0.10, blue: 0.05),
                            accent: gold, height: 70 * s)
                .padding(.horizontal, 14)
            HStack(spacing: 0) {
                styledUtilityButton(icon: "music.note.list", label: "歌词",
                                    color: cream, s: s) {
                    showLyricsFromArtwork()
                }
                airplayUtility(label: "AirPlay", color: cream, s: s)
                styledUtilityButton(icon: "list.bullet", label: "播放列表",
                                    color: cream, s: s) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "分享",
                                    color: cream, s: s) {
                    if let song = player.current { SodaShare.present(.song(song)) }
                }
            }
            .padding(.horizontal, 28)
        }
        .padding(.bottom, 10)
        .background {
            VolumeWriteBridge(writer: knobWriter)
                .frame(width: 120, height: 32)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // Brass-ringed volume knob: drag vertically to turn it, the
    // indicator and arc follow the real system volume.
    private func volumeKnob(s: CGFloat) -> some View {
        let level = Double(systemVolume.value)
        let angle = level * 270 - 135
        return VStack(spacing: 4) {
            ZStack {
                Circle()
                    .trim(from: 0, to: 0.75)
                    .stroke(gold.opacity(0.75),
                            style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                    .frame(width: 92 * s, height: 92 * s)
                    .rotationEffect(.degrees(135))
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 12 * s))
                    .foregroundStyle(cream.opacity(0.85))
                    .offset(x: 52 * s, y: -34 * s)
                Image(systemName: "speaker.fill")
                    .font(.system(size: 10 * s))
                    .foregroundStyle(cream.opacity(0.7))
                    .offset(x: -46 * s, y: 38 * s)
                ZStack {
                    Circle().fill(RadialGradient(
                        colors: [Color(white: 0.30), Color(white: 0.07)],
                        center: UnitPoint(x: 0.42, y: 0.38),
                        startRadius: 0, endRadius: 40 * s))
                    Circle().strokeBorder(
                        LinearGradient(colors: [gold, gold.opacity(0.45), gold],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 2.6)
                    Capsule().fill(cream)
                        .frame(width: 2.6, height: 13 * s)
                        .offset(y: -27 * s)
                        .rotationEffect(.degrees(angle))
                }
                .frame(width: 72 * s, height: 72 * s)
                .shadow(color: .black.opacity(0.5), radius: 10, y: 6)
            }
            .frame(width: 106 * s, height: 98 * s)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        if knobStartLevel == nil {
                            knobStartLevel = SystemVolume.shared.value
                            noteScrubGesture(active: true)
                        }
                        let start = knobStartLevel ?? 0.5
                        let next = min(max(start - Float(value.translation.height / 160), 0), 1)
                        SystemVolume.shared.show(next)
                        knobWriter.set(next)
                    }
                    .onEnded { _ in
                        knobStartLevel = nil
                        noteScrubGesture(active: false)
                        SystemVolume.shared.refresh()
                    }
            )
            .accessibilityElement()
            .accessibilityLabel("音量")
            .accessibilityValue("\(Int(level * 100))%")
            .accessibilityHint("上下滑动调整系统音量")
            .accessibilityAdjustableAction { direction in
                let step = 0.05
                let next: Double
                switch direction {
                case .increment: next = min(level + step, 1)
                case .decrement: next = max(level - step, 0)
                @unknown default: return
                }
                SystemVolume.shared.show(Float(next))
                knobWriter.set(Float(next))
            }
            VStack(spacing: 1) {
                Text("音量").font(.system(size: 12 * s))
                Text("VOLUME").font(.system(size: 8 * s)).tracking(2).opacity(0.75)
            }
            .foregroundStyle(cream.opacity(0.92))
        }
    }

    private func glassPage(_ song: Song, size: CGSize,
                           metrics: AppleControlMetrics) -> some View {
        let s = metrics.scale
        let coverSide = min(size.width * 0.62, size.height * 0.32)
        return VStack(spacing: 0) {
            styledTopBar(song, glassCircles: true) {
                VStack(spacing: 6) {
                    Text("NOW PLAYING")
                        .font(.system(size: 14, weight: .medium)).tracking(4)
                        .foregroundStyle(.white.opacity(0.92))
                    Rectangle().fill(.white.opacity(0.55))
                        .frame(width: 34, height: 1.4)
                }
            }
            .padding(.horizontal, 18)
            Color.clear.frame(height: 18)
            ZStack(alignment: .bottomLeading) {
                CoverImage(cover: song.cover, large: true)
                    .frame(width: coverSide, height: coverSide)
                    .clipped()
                    .scaleEffect(player.dynamicCover && player.isPlaying && !reduceMotion ? breathScale : 1)
                    .task(id: player.isPlaying && player.dynamicCover && !reduceMotion) {
                        await breathe()
                    }
                LinearGradient(colors: [.clear, .black.opacity(0.42)],
                               startPoint: .center, endPoint: .bottom)
                    .frame(width: coverSide, height: coverSide)
                VStack(alignment: .leading, spacing: 2) {
                    Text(song.name)
                        .font(.system(size: 24, weight: .medium, design: .serif))
                    Text(song.artist.uppercased())
                        .font(.system(size: 9)).tracking(2.4).opacity(0.9)
                }
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(16)
            }
            .frame(width: coverSide, height: coverSide)
            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(.white.opacity(0.30), lineWidth: 0.6))
            .shadow(color: .black.opacity(0.38), radius: 30, y: 18)
            .contentShape(Rectangle())
            .onTapGesture { showLyricsFromArtwork() }
            .accessibilityLabel("显示歌词")
            Spacer(minLength: 8)
            ZStack {
                VStack(spacing: 6) {
                    Text(song.name)
                        .font(.system(size: 36 * s, weight: .semibold))
                        .lineLimit(1).minimumScaleFactor(0.6)
                    artistButton(song, font: .system(size: 18 * s),
                                 color: .white.opacity(0.88))
                    qualityPill(border: .white.opacity(0.45), text: .white, icon: "sparkles")
                        .padding(.top, 3)
                }
                .padding(.horizontal, 76)
                HStack(spacing: 0) {
                    Spacer()
                    likeButton(song, color: .white, filled: sodaColor,
                               size: 22, glassCircle: true)
                }
                .padding(.trailing, 24)
            }
            .padding(.bottom, 10 * s)
            styledScrubber(metrics: metrics, fill: .white, thin: false)
                .padding(.horizontal, 30)
            styledTransport(s: s, icon: .white, playFill: .white,
                            playGlyph: .black, accent: .white,
                            height: 76 * s)
                .padding(.horizontal, 12)
                .frame(height: 82 * s)
                .background(.ultraThinMaterial, in: Capsule())
                .overlay {
                    LinearGradient(colors: [.white.opacity(0.16), .clear],
                                   startPoint: .topLeading, endPoint: .center)
                        .clipShape(Capsule())
                        .allowsHitTesting(false)
                }
                .overlay(Capsule().strokeBorder(.white.opacity(0.42), lineWidth: 0.7)
                    .allowsHitTesting(false))
                .shadow(color: .black.opacity(0.28), radius: 22, y: 12)
                .padding(.horizontal, 24)
                .padding(.top, 14 * s)
            HStack(spacing: 0) {
                styledUtilityButton(icon: "music.note.list", label: "歌词",
                                    color: .white, s: s, glassCircle: true) {
                    showLyricsFromArtwork()
                }
                styledUtilityButton(icon: "list.bullet", label: "播放队列",
                                    color: .white, s: s, glassCircle: true) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = .queue
                    }
                }
                styledUtilityButton(icon: "square.and.arrow.up", label: "分享",
                                    color: .white, s: s, glassCircle: true) {
                    if let song = player.current { SodaShare.present(.song(song)) }
                }
                airplayUtility(label: "隔空播放", color: .white, s: s,
                               glassCircle: true)
            }
            .padding(.horizontal, 26)
            .padding(.top, 18 * s)
            HStack(spacing: 14) {
                Image(systemName: "speaker.fill")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(0.85))
                SystemVolumeSlider(trackHeight: 5)
                    .frame(maxWidth: .infinity).frame(height: 32)
                    .accessibilityLabel("音量")
                Image(systemName: "speaker.wave.2.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.white.opacity(0.85))
            }
            .padding(.horizontal, 22)
            .frame(width: size.width * 0.62, height: 50 * s)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.40), lineWidth: 0.6)
                .allowsHitTesting(false))
            .padding(.top, 18 * s)
            HStack(spacing: 10) {
                StyledLyricLine(clock: player.clock, lyrics: player.lyrics,
                                font: .system(size: 15),
                                color: .white.opacity(0.92))
                Image(systemName: "waveform")
                    .font(.system(size: 13))
                    .foregroundStyle(.white.opacity(player.isPlaying ? 0.9 : 0.45))
            }
            .frame(height: 32 * s)
            .padding(.horizontal, 30)
            .padding(.top, 12 * s)
        }
        .padding(.bottom, 10)
    }

    private func artistNames(_ artist: String) -> [String] {
        var parts = [artist]
        for separator in [" / ", "/", "、", " & ", " feat. ", " feat ", " ft. ", "，", ","] {
            parts = parts.flatMap { $0.components(separatedBy: separator) }
        }
        var seen = Set<String>()
        return parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    @ViewBuilder
    private func artistButton(_ song: Song,
                              font: Font = .subheadline.weight(.medium),
                              color: Color = .white.opacity(0.6)) -> some View {
        let names = artistNames(song.artist)
        let label = HStack(spacing: 5) {
            Text(song.artist)
                .font(font)
                .foregroundStyle(color).lineLimit(1)
            if resolvingArtist {
                ProgressView().tint(.white).scaleEffect(0.65)
            }
        }
        .padding(.vertical, 5)
        .contentShape(Rectangle())
        Group {
            if names.count > 1 {
                Menu {
                    ForEach(names, id: \.self) { name in
                        Button(name) { openArtist(name, from: song) }
                    }
                } label: { label }
            } else {
                Button {
                    if let name = names.first { openArtist(name, from: song) }
                } label: { label }
                .buttonStyle(.plain)
            }
        }
        .disabled(resolvingArtist || song.platform == .local || names.isEmpty)
        .accessibilityLabel("查看歌手 \(song.artist)")
        .accessibilityHint("打开歌手页")
    }

    private func openArtist(_ name: String, from song: Song) {
        guard !resolvingArtist else { return }
        resolvingArtist = true
        artistResolveTask?.cancel()
        artistResolveTask = Task { @MainActor in
            let hit = await SearchService.resolveArtist(name)
            guard !Task.isCancelled else { return }
            resolvingArtist = false
            artistResolveTask = nil
            guard player.current?.artist == song.artist else { return }
            if let hit { artistHit = hit }
            else { artistMessage = "没找到歌手「\(name)」" }
        }
    }

    // Every player action in one menu: the classic title row and
    // the styled top bars share it, so no style loses a feature.
    @ViewBuilder
    private func moreMenuItems(_ song: Song, includeAddPlaylist: Bool) -> some View {
        if includeAddPlaylist {
            Menu {
                ForEach(library.playlists) { playlist in
                    Button { library.addToPlaylist(playlist.id, song: song) } label: {
                        Label("加入「\(playlist.name)」", systemImage: "plus")
                    }
                }
                if library.playlists.isEmpty {
                    Text("还没有歌单")
                }
            } label: { Label("添加到歌单", systemImage: "text.badge.plus") }
        }
            Button { library.toggleLike(song) } label: {
                Label(library.isLiked(song) ? "取消喜欢" : "我喜欢", systemImage: "heart")
            }
            Button { SodaShare.present(.song(song)) } label: {
                Label("分享歌曲", systemImage: "square.and.arrow.up")
            }
            Menu {
                ForEach(Quality.allCases) { q in
                    Button { player.setQuality(q) } label: {
                        if player.quality == q {
                            Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                        } else { Text("\(q.name) · \(q.detail)") }
                    }
                }
            } label: { Label("音质", systemImage: "waveform") }
            Menu {
                ForEach(PlayerStyle.allCases) { style in
                    Button {
                        withAnimation(reduceMotion ? nil
                                      : .easeInOut(duration: 0.38)) {
                            playerStyleRaw = style.rawValue
                            panel = .lyrics
                            showLyrics = true
                        }
                    } label: {
                        if playerStyle == style {
                            Label("\(style.name) · \(style.lyricFeature)",
                                  systemImage: "checkmark")
                        } else {
                            Text("\(style.name) · \(style.lyricFeature)")
                        }
                    }
                }
            } label: { Label("播放器样式", systemImage: "square.stack.3d.up") }
            Menu {
                ForEach(EQPreset.allCases) { preset in
                    Button { player.eqPreset = preset } label: {
                        if player.eqPreset == preset {
                            Label(preset.name, systemImage: "checkmark")
                        } else { Text(preset.name) }
                    }
                }
            } label: { Label("音效", systemImage: "slider.horizontal.3") }
            Button {
                withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                    panel = .comments
                }
            } label: {
                Label("歌曲评论", systemImage: "text.bubble")
            }
            Menu {
                Button("15 分钟") { player.setSleep(minutes: 15) }
                Button("30 分钟") { player.setSleep(minutes: 30) }
                Button("60 分钟") { player.setSleep(minutes: 60) }
                Button("播完这首停") { player.setSleepAfterCurrent() }
                if player.sleepLabel != nil {
                    Button("取消定时", role: .destructive) { player.clearSleep() }
                }
            } label: {
                Label(player.sleepLabel.map { "睡眠定时 · " + $0 } ?? "睡眠定时",
                      systemImage: "moon.zzz")
            }
            Button { player.switchSource() } label: {
                Label("一键换线", systemImage: "arrow.triangle.2.circlepath")
            }
            Button { showPoster = true } label: {
                Label("歌词海报", systemImage: "photo.on.rectangle")
            }
            Button { immersiveCover = .carMode } label: {
                Label("车载模式", systemImage: "car.fill")
            }
            Button { showRingtone = true } label: {
                Label("截取铃声…", systemImage: "bell.fill")
            }
            if song.localFile == nil {
                Button {
                    Task {
                        do {
                            library.addDownload(try await player.download(song))
                            artistMessage = "已下载"
                        } catch {
                            artistMessage = error.localizedDescription
                        }
                    }
                } label: { Label("下载", systemImage: "arrow.down.circle") }
            }
    }

    private func titleRow(_ song: Song) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(song.name)
                    .font(.title3.weight(.semibold)).tracking(-0.3)
                    .foregroundStyle(.white).lineLimit(1)
                artistButton(song)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .id(song.id)
            .transition(.opacity)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: song.id)
            Menu {
                ForEach(library.playlists) { playlist in
                    Button { library.addToPlaylist(playlist.id, song: song) } label: {
                        Label("加入「\(playlist.name)」", systemImage: "plus")
                    }
                }
                if library.playlists.isEmpty {
                    Text("还没有歌单")
                }
            } label: {
                Image(systemName: "text.badge.plus")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("添加到歌单")
            Button { library.toggleLike(song) } label: {
                Image(systemName: library.isLiked(song) ? "star.fill" : "star")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("我喜欢")
            Menu {
                moreMenuItems(song, includeAddPlaylist: false)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.white.opacity(0.9))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
    }

    // Controls (Apple rhythm): scrubber 52, transport 82, volume 32,
    // utility 50 — gaps 24 / 36 / 4, all scaled by AppleControlMetrics.
    // Over the lyrics each layer fades and slides on its own
    // stagger when the controls auto-hide.
    private func controls(width: CGFloat, metrics: AppleControlMetrics) -> some View {
        VStack(spacing: 0) {
            controlLayer(offset: 180, showDelay: 0.025, hideDelay: 0.075) {
                scrubber(metrics: metrics)
            }
            Color.clear.frame(height: metrics.progressGap)
            controlLayer(offset: 165, showDelay: 0.05, hideDelay: 0.05) {
                transport(width: width, height: metrics.transportHeight)
            }
            Color.clear.frame(height: metrics.transportGap)
            controlLayer(offset: 148, showDelay: 0.075, hideDelay: 0.025) {
                volumeRow.frame(height: metrics.volumeHeight)
            }
            Color.clear.frame(height: metrics.utilityGap)
            controlLayer(offset: 128, showDelay: 0.10, hideDelay: 0) {
                utilityBar.frame(height: metrics.utilityHeight)
            }
        }
        .frame(width: width)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func controlLayer<Content: View>(
        offset: CGFloat, showDelay: Double, hideDelay: Double,
        @ViewBuilder content: () -> Content
    ) -> some View {
        content()
            .offset(y: controlsCollapsed && !reduceMotion ? offset : 0)
            .opacity(controlsCollapsed ? 0 : 1)
            .animation(smoothAnim(0.24)?.delay(controlsCollapsed ? hideDelay : showDelay),
                value: controlsCollapsed)
    }

    private func scrubber(metrics: AppleControlMetrics) -> some View {
        PlayerScrubber(clock: player.clock, metrics: metrics,
                       scrubbing: $scrubbing,
                       onActivity: registerControlsActivity,
                       onScrubbingChanged: noteScrubGesture)
    }
}

private struct PlayerScrubber: View {
    @EnvironmentObject var player: Player
    @ObservedObject var clock: PlaybackClock
    let metrics: AppleControlMetrics
    @Binding var scrubbing: Double?
    let onActivity: () -> Void
    let onScrubbingChanged: (Bool) -> Void
    var fillColor: Color = .white
    var trackHeightOverride: CGFloat? = nil
    var badgeCenter = true
    var rightTotal = false
    var alwaysThumb = false
    var timeSize: CGFloat = 11
    private var glassRim: LinearGradient {
        LinearGradient(colors: [.white.opacity(0.38), .white.opacity(0.06), .primary.opacity(0.05)],
                       startPoint: .top, endPoint: .bottom)
    }
    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0,
                                paused: !player.isPlaying || scrubbing != nil)) { _ in
            let total = max(player.duration, 1)
            let interpolated = player.isPlaying
                ? min(player.position + min(Date().timeIntervalSince(player.clock.stamp), 0.5),
                      player.duration)
                : player.position
            let value = scrubbing ?? interpolated
            let fraction = min(max(value / total, 0), 1)
            VStack(spacing: 5) {
                AppleSlider(fraction: fraction, fillColor: fillColor,
                           trackColor: .white.opacity(AppleSliderStyle.trackOpacity),
                           trackHeight: trackHeightOverride ?? metrics.trackHeight,
                           alwaysShowThumb: alwaysThumb, onChanged: { value in
                    onScrubbingChanged(true)
                    onActivity()
                    scrubbing = value * total
                }, onEnded: { value in
                    player.seek(value * total)
                    scrubbing = nil
                    onScrubbingChanged(false)
                    onActivity()
                }, onCancelled: {
                    scrubbing = nil
                    onScrubbingChanged(false)
                })
                .frame(height: 24)
                HStack {
                    Text(Self.timeText(value))
                    Spacer()
                    if badgeCenter {
                        qualityBadge
                        Spacer()
                    }
                    Text(rightTotal ? Self.timeText(player.duration)
                         : "−" + Self.timeText(max(player.duration - value, 0)))
                }
                .font(.system(size: timeSize).monospacedDigit())
                .foregroundStyle(.white.opacity(0.55))
            }
            .frame(height: metrics.progressHeight)
        }
    }

    private var qualityBadge: some View {
        Menu {
            ForEach(Quality.allCases) { q in
                Button { player.setQuality(q) } label: {
                    if player.quality == q {
                        Label("\(q.name) · \(q.detail)", systemImage: "checkmark")
                    } else {
                        Text("\(q.name) · \(q.detail)")
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "waveform")
                    .font(.system(size: 10, weight: .semibold))
                Text(player.activePlatformLabel.isEmpty
                     ? player.actualQualityLabel
                     : "\(player.actualQualityLabel) · \(player.activePlatformLabel)")
                    .font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11).padding(.vertical, 5)
            .background {
                Capsule().fill(.ultraThinMaterial)
                Capsule().fill(LinearGradient(
                    colors: [.white.opacity(0.30), .white.opacity(0.06)],
                    startPoint: .top, endPoint: .bottom))
            }
            .overlay(Capsule().strokeBorder(glassRim, lineWidth: 0.6))
            .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
        }
        .accessibilityLabel("选择音质，实际\(player.actualQualityLabel)，最高\(player.quality.name)，拿不到时自动降档")
    }

    private static func timeText(_ s: Double) -> String {
        let total = max(0, Int(s.isFinite ? s : 0))
        return String(format: "%d:%02d", total / 60, total % 60)
    }
}

extension PlayerView {
    private func transport(width: CGFloat, height: CGFloat) -> some View {
        let glyphScale = min(1, width / 280)
        let slot = width / 5
        return HStack(spacing: 0) {
            transportButton(icon: "shuffle", label: "随机播放",
                            size: 17 * glyphScale, width: slot, height: height,
                            active: player.shuffle) {
                registerControlsActivity(); player.shuffle.toggle()
            }
            transportButton(icon: "backward.fill", label: "上一首",
                            size: 28 * glyphScale, width: slot, height: height) {
                registerControlsActivity(); player.previous()
            }
            Button {
                registerControlsActivity(); player.toggle()
            } label: {
                Group {
                    if player.isLoading {
                        ProgressView().tint(.white).scaleEffect(1.4)
                    } else if #available(iOS 17.0, *) {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40 * glyphScale, weight: .semibold))
                            .contentTransition(.symbolEffect(.replace))
                    } else {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 40 * glyphScale, weight: .semibold))
                    }
                }
                .frame(width: slot, height: height).contentShape(Rectangle())
                .foregroundStyle(.white)
            }
            .buttonStyle(TransportButtonStyle(diameter: min(slot, height, 40 * glyphScale + 16)))
            .accessibilityLabel(player.isLoading ? "正在加载" : (player.isPlaying ? "暂停" : "播放"))
            transportButton(icon: "forward.fill", label: "下一首",
                            size: 28 * glyphScale, width: slot, height: height) {
                registerControlsActivity(); player.next()
            }
            transportButton(icon: player.repeatOne ? "repeat.1" : "repeat",
                            label: "循环模式", size: 17 * glyphScale,
                            width: slot, height: height,
                            active: player.repeatOne) {
                registerControlsActivity(); player.repeatOne.toggle()
            }
        }
    }

    private func transportButton(icon: String, label: String, size: CGFloat,
                                 width: CGFloat, height: CGFloat,
                                 active: Bool = false,
                                 action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(.white)
                .frame(width: width, height: height)
                .background {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(active ? AnyShapeStyle(onDarkGlassFill)
                                     : AnyShapeStyle(Color.clear))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(active ? AnyShapeStyle(glassRim)
                                                 : AnyShapeStyle(Color.clear), lineWidth: 0.5))
                        .frame(width: min(width, size + 16), height: min(height, size + 12))
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(TransportButtonStyle(diameter: min(width, height, size + 16)))
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .standard), value: active)
        .accessibilityLabel(label)
        .accessibilityValue(active ? "已开启" : "")
    }

    private var volumeRow: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 13)).accessibilityHidden(true)
            SystemVolumeSlider()
                .frame(maxWidth: .infinity).frame(height: 32)
                .layoutPriority(1)
                .accessibilityLabel("音量")
        }
        .foregroundStyle(.white.opacity(0.6))
    }

    private var utilityBar: some View {
        HStack(spacing: 0) {
            RoutePicker().frame(width: 44, height: 44)
                .accessibilityLabel("隔空播放")
                .layoutPriority(-1)
            Spacer(minLength: 12)
            HStack(spacing: 8) {
                utilityButton("歌曲评论", icon: "text.bubble", selected: panel == .comments) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = panel == .comments ? .lyrics : .comments
                    }
                }
                utilityButton("待播清单", icon: "list.bullet", selected: panel == .queue) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        panel = panel == .queue ? .lyrics : .queue
                    }
                }
                utilityButton("歌词", icon: "quote.bubble",
                              selected: panel == .lyrics && showLyrics) {
                    withAnimation(reduceMotion ? nil : .easeInOut(duration: 0.24)) {
                        if panel == .lyrics {
                            showLyrics.toggle()
                        } else {
                            panel = .lyrics
                            showLyrics = true
                        }
                    }
                    registerControlsActivity()
                }
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    private func utilityButton(_ label: String, icon: String, selected: Bool,
                               action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(selected ? .white : .white.opacity(0.6))
                .frame(width: 44, height: 44)
                .background {
                    if selected {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(onDarkGlassFill)
                            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(glassRim, lineWidth: 0.5))
                            .padding(4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .animation(SodaMotion.animation(reduceMotion: reduceMotion, kind: .standard), value: selected)
        .accessibilityLabel(label)
        .accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    private func timeText(_ s: Double) -> String {
        let v = s.isFinite ? max(Int(min(s, 86400)), 0) : 0
        return String(format: "%d:%02d", v / 60, v % 60)
    }
}

private struct TransportButtonStyle: ButtonStyle {
    var diameter: CGFloat = 44
    @Environment(\.accessibilityReduceMotion) var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.9 : 1)
            .background {
                Circle()
                    .fill(Color.white.opacity(configuration.isPressed ? 0.1 : 0))
                    .frame(width: diameter, height: diameter)
                    .scaleEffect(configuration.isPressed && !reduceMotion ? 0.94 : 1)
            }
            .animation(reduceMotion ? nil
                : .easeOut(duration: configuration.isPressed ? 0.1 : 0.24),
                value: configuration.isPressed)
    }
}

// Online update: ask GitHub for the newest published release of
// lauranthao/Soda and compare it with the running build. A release
// tag may carry a plain version (v0.1.1), a build number
// (v0.1.0-build110) or both; whichever parts are present take part
// in the comparison, so a same-version rebuild still counts.
