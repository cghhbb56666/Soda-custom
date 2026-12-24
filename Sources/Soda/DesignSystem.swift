import SwiftUI
import UIKit
import QuartzCore
import AVKit
import AVFoundation
import MediaPlayer
import UniformTypeIdentifiers
import PhotosUI


// Accent family, read from the current theme palette. Views that
// observe ThemeStore (the root, settings, player) re-render on a
// theme change and every colour below follows in the same frame.
var sodaColor: Color { ThemeStore.shared.palette.accent }
/// Text/icons on an accent fill: black or white by measured
/// contrast, never white on a light accent.
var sodaOnAccent: Color { ThemeStore.shared.palette.onAccent }
/// Accent adjusted to read as small text on page/card/selected.
var sodaAccentText: Color { ThemeStore.shared.palette.accentText }
var sodaDeep: Color { ThemeStore.shared.palette.accentDeep }
var sodaLight: Color { ThemeStore.shared.palette.accentLight }
// Settings controls use a muted version of the accent: the full
// saturated accent on every switch and picker value shouted
// against the pale page.
var sodaMuted: Color {
    let palette = ThemeStore.shared.palette
    return palette.accentRGB.mixed(with: palette.backgroundRGB,
                                   amount: 0.25).color
}
var sodaGradient: LinearGradient {
    LinearGradient(colors: [sodaLight, sodaColor, sodaDeep],
                   startPoint: .topLeading, endPoint: .bottomTrailing)
}

// layout values: content inset 24, track artwork 52, row 68,
// hero cover min(width*0.72, 340) radius 18, section title 22 bold.
enum SodaLayout {
    // Every page scales with the screen: insets and artwork grow
    // on wide screens and shrink on narrow ones, content stops
    // stretching past a readable column on large screens.
    // Fixed tokens, not screen-derived: split view and Stage
    // Manager windows are narrower than the screen, so anything
    // width-dependent takes the actual container width instead.
    static let inset: CGFloat = 20
    static let trackArtwork: CGFloat = 52
    static func inset(forContainerWidth width: CGFloat) -> CGFloat {
        min(28, max(16, width * 0.06))
    }
    static func heroSide(forContainerWidth width: CGFloat) -> CGFloat {
        max(120, min(width * 0.78, width - inset(forContainerWidth: width) * 2, 340))
    }
    static func posterWidth(forContainerWidth width: CGFloat) -> CGFloat {
        max(160, min(300, width - 48))
    }
    static var rowHeight: CGFloat { trackArtwork + 16 }
    static let contentMaxWidth: CGFloat = 680
    // Shared shape and touch tokens: cards, covers and rows
    // round the same way on every page, and tappable rows
    // never shrink below the system touch target.
    static let cardRadius: CGFloat = 18
    static let coverRadius: CGFloat = 12
    static let touchTarget: CGFloat = 44
    static let sectionSpacing: CGFloat = 24
}

private struct AdaptiveContentModifier: ViewModifier {
    @Environment(\.horizontalSizeClass) private var sizeClass
    func body(content: Content) -> some View {
        content
            .frame(maxWidth: SodaLayout.contentMaxWidth(
                isRegularWidth: sizeClass == .regular))
            .frame(maxWidth: .infinity)
    }
}

extension View {
    /// Centre the page in a column that fits the screen: full
    /// width on phones, capped and centred on large screens so
    /// rows and forms never stretch or overflow.
    func adaptiveContent() -> some View {
        modifier(AdaptiveContentModifier())
    }

    /// No top bar anywhere: only the navigation icons
    /// float over the page, no bar material and no centre
    /// title, at any scroll position. Page identity lives
    /// in the in-content header / hero name.
    func floatingDetailBar(isDark: Bool) -> some View {
        self
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbarBackground(Visibility.hidden,
                               for: .navigationBar)
            .toolbarColorScheme(isDark ? ColorScheme.dark
                                       : ColorScheme.light,
                                for: .navigationBar)
    }
}

struct PageTitleHeader: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.largeTitle.bold())
                .tracking(-0.6)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.82)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 2)
    }
}

struct SodaSectionHeader: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var actionIcon = "chevron.right"
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .center, spacing: 8) {
                Text(title).font(.title2.bold()).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if let actionTitle, let action {
                    // A soft pill, not bare caption text: the
                    // action reads as tappable at a glance and
                    // keeps a full-height touch target.
                    Button(action: action) {
                        HStack(spacing: 3) {
                            Text(actionTitle)
                            Image(systemName: actionIcon)
                                .font(.caption2.weight(.bold))
                        }
                        .font(.footnote.weight(.semibold))
                        .foregroundStyle(sodaAccentText)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(SodaThemeTokens.accentSoft
                            .opacity(scheme == .dark ? 0.28 : 0.85),
                            in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(SodaPressButtonStyle())
                    .frame(minHeight: SodaLayout.touchTarget)
                }
            }
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
    }
}

// Detail hero: immersive full-bleed artwork. The square cover
// spans the whole width at the top, a mirrored blurred copy
// extends it below, and both fade into the page background so
// the title, subtitle, metadata and actions sit on the artwork
// itself instead of under a centred card. Hero height is
// max(width * 1.26, 480), capped at 560 so wide windows
// (landscape, tablet) get a banner instead of a full screen
// of cover.
struct DetailHero<Actions: View>: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let cover: String?
    let title: String
    var subtitle: String? = nil
    var metadata: String? = nil
    var circular = false
    /// Artist page: portrait fills the hero, the name sits
    /// large and centred over its lower fade, and the
    /// actions are the info / play / favourite circles.
    /// No round avatar, no subtitle or count line.
    var artistStyle = false
    /// Motion-art HLS loop over the still artwork (artist
    /// pages with dynamic artwork). Nil keeps the still.
    var motionURL: String? = nil
    /// When set, the subtitle is a button (album page: tap the
    /// artist name to open the artist page).
    var onSubtitleTap: (() -> Void)? = nil
    @ViewBuilder var actions: () -> Actions
    @State private var availableWidth: CGFloat =
        min(UIScreen.main.bounds.width, 520)

    private var heroHeight: CGFloat {
        artistStyle
            ? min(max(availableWidth * 1.42, 540), 640)
            : min(max(availableWidth * 1.26, 480), 560)
    }
    private var titleShadow: Color {
        sodaPalette.isDark ? .black.opacity(0.65) : .white.opacity(0.8)
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            DetailHeroArtwork(cover: cover, width: availableWidth,
                              height: heroHeight,
                              isDark: sodaPalette.isDark)
                .equatable()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            if let motionURL {
                ArtistMotionView(urlString: motionURL)
                    .frame(width: availableWidth, height: heroHeight)
                    .clipped()
                    .mask {
                        LinearGradient(
                            stops: [
                                .init(color: .black, location: 0),
                                .init(color: .black, location: 0.68),
                                .init(color: .black.opacity(0.62),
                                      location: 0.85),
                                .init(color: .clear, location: 1),
                            ],
                            startPoint: .top, endPoint: .bottom)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            VStack(spacing: 0) {
                if circular && !artistStyle {
                    // Artist pages keep a real round portrait
                    // over the full-bleed backdrop.
                    CoverImage(cover: cover, large: true)
                        .frame(width: 104, height: 104)
                        .clipped()
                        .clipShape(Circle())
                        .overlay(Circle().strokeBorder(
                            .white.opacity(0.85), lineWidth: 3))
                        .shadow(color: .black.opacity(0.35),
                                radius: 18, y: 8)
                        .accessibilityHidden(true)
                }
                Text(title)
                    .font(.system(size: artistStyle ? 40 : 28,
                                  weight: .bold))
                    .tracking(-0.6)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(artistStyle ? Color.white
                                     : Color.primary)
                    .shadow(color: artistStyle
                            ? .black.opacity(0.45) : titleShadow,
                            radius: 8, y: 2)
                    .accessibilityAddTraits(.isHeader)
                    .padding(.top, circular ? 16 : 24)
                    .padding(.horizontal, SodaLayout.inset)
                if let subtitle, !subtitle.isEmpty {
                    if let onSubtitleTap {
                        Button(action: onSubtitleTap) {
                            HStack(spacing: 3) {
                                Text(subtitle).font(.subheadline)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(sodaAccentText)
                            .shadow(color: titleShadow, radius: 6, y: 1)
                            .frame(minHeight: SodaLayout.touchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, SodaLayout.inset)
                        .accessibilityLabel("打开歌手 \(subtitle)")
                    } else {
                        Text(subtitle)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .shadow(color: titleShadow, radius: 6, y: 1)
                            .padding(.top, 8)
                            .padding(.horizontal, SodaLayout.inset)
                    }
                }
                if let metadata, !metadata.isEmpty {
                    Text(metadata)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .monospacedDigit()
                        .shadow(color: titleShadow, radius: 6, y: 1)
                        .padding(.top, 8)
                        .padding(.horizontal, SodaLayout.inset)
                }
                actions()
                    .padding(.top, 18)
                    .padding(.horizontal, SodaLayout.inset)
            }
            .frame(maxWidth: .infinity)
            // Room for the artwork fade to finish before the
            // first section header, so hero and list read as
            // one surface instead of two stacked blocks.
            .padding(.bottom, 18)
        }
        .frame(maxWidth: .infinity)
        .frame(height: heroHeight)
        .clipped()
        .background {
            GeometryReader { geometry in
                Color.clear
                    .onAppear {
                        if geometry.size.width > 0 {
                            availableWidth = geometry.size.width
                        }
                    }
                    .onChange(of: geometry.size.width) { width in
                        if width > 0 { availableWidth = width }
                    }
            }
        }
    }
}

/// Silent looping motion artwork. Pauses off-screen and
/// under Reduce Motion; the still artwork underneath
/// shows until the first frame lands and whenever the
/// stream fails.
struct ArtistMotionView: View {
    let urlString: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var player: AVPlayer?
    @State private var endObserver: NSObjectProtocol?
    var body: some View {
        Group {
            if let player {
                ArtistMotionPlayerLayer(player: player)
            } else {
                Color.clear
            }
        }
        .onAppear { start() }
        .onDisappear { stop() }
        .onChange(of: reduceMotion) { _ in
            if reduceMotion { player?.pause() } else { player?.play() }
        }
    }
    private func start() {
        guard player == nil, let url = URL(string: urlString)
        else { return }
        let item = AVPlayerItem(url: url)
        let av = AVPlayer(playerItem: item)
        av.isMuted = true
        av.actionAtItemEnd = .none
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime,
            object: item, queue: .main) { _ in
            av.seek(to: .zero)
            av.play()
        }
        player = av
        if !reduceMotion { av.play() }
    }
    private func stop() {
        player?.pause()
        if let endObserver {
            NotificationCenter.default.removeObserver(endObserver)
            self.endObserver = nil
        }
        player = nil
    }
}

private struct ArtistMotionPlayerLayer: UIViewRepresentable {
    let player: AVPlayer
    final class LayerView: UIView {
        let playerLayer = AVPlayerLayer()
        override init(frame: CGRect) {
            super.init(frame: frame)
            backgroundColor = .clear
            playerLayer.videoGravity = .resizeAspectFill
            layer.addSublayer(playerLayer)
        }
        required init?(coder: NSCoder) { fatalError() }
        override func layoutSubviews() {
            super.layoutSubviews()
            playerLayer.frame = bounds
        }
    }
    func makeUIView(context: Context) -> LayerView {
        let view = LayerView()
        view.playerLayer.player = player
        return view
    }
    func updateUIView(_ view: LayerView, context: Context) {
        view.playerLayer.player = player
    }
}

/// The hero artwork as an equatable leaf: square cover on top
/// fading out over its lower fifth, a mirrored blurred copy
/// underneath extending the picture to the hero's full height,
/// the whole stack masked so it dissolves into the page, plus
/// a bottom scrim in dark themes and a top scrim so the
/// navigation bar stays legible over bright covers. Scrolling
/// re-renders the hero every frame; the blur must not.
struct DetailHeroArtwork: View, Equatable {
    let cover: String?
    let width: CGFloat
    let height: CGFloat
    let isDark: Bool
    var body: some View {
        let mirrorTop = width * 0.74
        let mirrorHeight = max(width, height - mirrorTop)
        let mirrorFadeEnd = min(1, (width * 0.16) / max(mirrorHeight, 1))
        ZStack(alignment: .top) {
            CoverImage(cover: cover, large: true)
                .frame(width: width, height: mirrorHeight)
                .clipped()
                .blur(radius: 18)
                .scaleEffect(x: 1.08, y: -1.08)
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0),
                            .init(color: .black, location: mirrorFadeEnd),
                            .init(color: .black, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
                .offset(y: mirrorTop)
            CoverImage(cover: cover, large: true)
                .frame(width: width, height: width)
                .clipped()
                .mask {
                    LinearGradient(
                        stops: [
                            .init(color: .black, location: 0),
                            .init(color: .black, location: 0.80),
                            .init(color: .clear, location: 1),
                        ],
                        startPoint: .top, endPoint: .bottom)
                }
            if isDark {
                LinearGradient(
                    stops: [
                        .init(color: .clear, location: 0),
                        .init(color: .black.opacity(0.24), location: 0.48),
                        .init(color: .black.opacity(0.45), location: 1),
                    ],
                    startPoint: .top, endPoint: .bottom)
                    .frame(height: height * 0.42)
                    .frame(maxHeight: .infinity, alignment: .bottom)
            }
            LinearGradient(
                colors: [isDark ? .black.opacity(0.38)
                                : .white.opacity(0.30), .clear],
                startPoint: .top, endPoint: .bottom)
                .frame(height: 120)
                .frame(maxHeight: .infinity, alignment: .top)
        }
        .frame(width: width, height: height, alignment: .top)
        .clipped()
        .mask {
            LinearGradient(
                stops: [
                    .init(color: .black, location: 0),
                    .init(color: .black, location: 0.68),
                    .init(color: .black.opacity(0.62), location: 0.85),
                    .init(color: .clear, location: 1),
                ],
                startPoint: .top, endPoint: .bottom)
        }
    }
}

struct SodaAnyShape: Shape {
    private let pathFn: (CGRect) -> Path
    init<S: Shape>(_ shape: S) { pathFn = { shape.path(in: $0) } }
    func path(in rect: CGRect) -> Path { pathFn(rect) }
}

// Primary actions: one row, shuffle as a 56pt glass circle,
// play as the wide inverted capsule (theme ink fill, page
// colour label), 12pt apart. The favourite circle the caller
// adds beside this row completes the set.
struct PlayShuffleActions: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @EnvironmentObject var player: Player
    let songs: [Song]
    /// Recommendation surfaces pass their name so play-all /
    /// shuffle also record the accepted recommendation.
    var recommendationSource: String? = nil
    private func recordAccepted(_ song: Song) {
        if let recommendationSource {
            SodaEventStore.shared.record(.recommendationAccepted,
                                         song: song,
                                         source: recommendationSource)
        }
    }
    var body: some View {
        HStack(spacing: 12) {
            Button {
                player.shuffle = true
                if let song = songs.randomElement() {
                    recordAccepted(song)
                    player.play(song, in: songs)
                }
            } label: {
                Image(systemName: "shuffle")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 56, height: 56)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(Circle().strokeBorder(
                        Color.primary.opacity(0.10),
                        lineWidth: SodaElevation.hairline))
                    .shadow(color: .black.opacity(0.10),
                            radius: 10, y: 4)
                    .contentShape(Circle())
            }
            .buttonStyle(SodaPressButtonStyle())
            .disabled(songs.isEmpty)
            .opacity(songs.isEmpty ? 0.45 : 1)
            .accessibilityLabel("随机播放")
            Button {
                player.shuffle = false
                if let first = songs.first {
                    recordAccepted(first)
                    player.play(first, in: songs)
                }
            } label: {
                Label("播放", systemImage: "play.fill")
                    .font(.headline)
                    .frame(minWidth: 116, maxWidth: .infinity)
                    .frame(height: 56)
                    .foregroundStyle(sodaPalette.background)
                    .background(sodaPalette.text, in: Capsule())
                    .overlay(Capsule().strokeBorder(
                        Color.primary.opacity(0.08),
                        lineWidth: SodaElevation.hairline))
                    .shadow(color: .black.opacity(0.18),
                            radius: 14, y: 6)
                    .contentShape(Capsule())
            }
            .buttonStyle(SodaPressButtonStyle())
            .disabled(songs.isEmpty)
            .opacity(songs.isEmpty ? 0.45 : 1)
            .accessibilityLabel("播放全部")
        }
    }
}


// MARK: - Soda UI 2.0 tokens (Modern Hi-Fi Editorial)
enum SodaThemeTokens {
    static func page(_ scheme: ColorScheme) -> Color {
        ThemeStore.shared.palette.background
    }
    static func card(_ scheme: ColorScheme) -> Color {
        ThemeStore.shared.palette.card
    }
    static func ink(_ scheme: ColorScheme) -> Color {
        ThemeStore.shared.palette.text
    }
    static func secondary(_ scheme: ColorScheme) -> Color {
        ThemeStore.shared.palette.secondary
    }
    static func separator(_ scheme: ColorScheme) -> Color {
        ThemeStore.shared.palette.separator
    }
    static func accent(_ scheme: ColorScheme) -> Color {
        ThemeStore.shared.palette.accent
    }
    static var accentSoft: Color { ThemeStore.shared.palette.accentSoft }
}
enum SodaSpacing { static let xs: CGFloat = 4, sm: CGFloat = 8, md: CGFloat = 12, lg: CGFloat = 16, xl: CGFloat = 20, xxl: CGFloat = 24, xxxl: CGFloat = 32 }
enum SodaRadius { static let control: CGFloat = 10, card: CGFloat = 18, cover: CGFloat = 24, sheet: CGFloat = 22 }
enum SodaTypography {
    static let pageTitle = Font.system(.largeTitle, design: .default, weight: .bold)
    static let sectionTitle = Font.system(.title2, design: .default, weight: .bold)
    static let songTitle = Font.system(.headline, design: .default, weight: .semibold)
    static let body = Font.system(.body)
    static let caption = Font.system(.caption)
}
struct SodaCard<Content: View>: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content
    var body: some View { content().background(SodaThemeTokens.card(scheme), in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)).overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous).strokeBorder(SodaThemeTokens.separator(scheme), lineWidth: SodaElevation.hairline)).shadow(color: .black.opacity(SodaElevation.cardShadowOpacity), radius: SodaElevation.cardShadowRadius, y: SodaElevation.cardShadowY) }
}
/// Shared centred state treatment: the symbol sits in a
/// soft accent disc, title and message stack at reading
/// width. Empty, loading and error pages all land the same
/// way instead of each inventing its own spacing.
private struct SodaStateDisc<Content: View>: View {
    @Environment(\.colorScheme) private var scheme
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .frame(width: 64, height: 64)
            .background(SodaThemeTokens.accentSoft
                .opacity(scheme == .dark ? 0.26 : 0.8),
                in: Circle())
            .overlay(Circle().strokeBorder(
                Color.primary.opacity(0.05),
                lineWidth: SodaElevation.hairline))
    }
}
struct SodaEmptyState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String; let icon: String; var message: String? = nil
    var body: some View {
        VStack(spacing: SodaSpacing.md) {
            SodaStateDisc {
                Image(systemName: icon)
                    .font(.title2.weight(.medium))
                    .foregroundStyle(sodaAccentText)
            }
            Text(title)
                .font(.headline.weight(.semibold)).tracking(-0.2)
                .multilineTextAlignment(.center)
            if let message {
                Text(message)
                    .font(.subheadline).foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .frame(maxWidth: 320)
            }
        }
        .padding(.horizontal, SodaSpacing.xxl)
        .padding(.vertical, SodaSpacing.xxxl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
    }
}
struct SodaLoadingState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    var text = "正在加载"
    var body: some View {
        VStack(spacing: SodaSpacing.md) {
            SodaStateDisc {
                ProgressView().tint(sodaColor)
            }
            Text(text)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, SodaSpacing.xxl)
        .padding(.vertical, SodaSpacing.xxxl)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(text)
    }
}
struct SodaErrorState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let message: String; var retry: (() -> Void)? = nil
    var body: some View {
        VStack(spacing: SodaSpacing.md) {
            SodaStateDisc {
                Image(systemName: "exclamationmark.triangle")
                    .font(.title2.weight(.medium))
                    .foregroundStyle(sodaAccentText)
            }
            Text(message)
                .font(.subheadline).foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineSpacing(3)
                .frame(maxWidth: 320)
            if let retry {
                SodaButton(title: "重试", icon: "arrow.clockwise",
                           kind: .secondary, expands: false,
                           action: retry)
            }
        }
        .padding(.horizontal, SodaSpacing.xxl)
        .padding(.vertical, SodaSpacing.xxxl)
        .frame(maxWidth: .infinity)
    }
}

// MARK: - UI 2.0 page components
struct SodaPageHeader: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    /// Explicit inks for pages on a fixed ground (the cream
    /// turntable/vinyl lyric sheets): semantic colours follow
    /// the system scheme, so in dark mode the title turned
    /// white on cream. Nil keeps the theme/semantic colours.
    var titleInk: Color? = nil
    var subtitleInk: Color? = nil
    var eyebrowInk: Color? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.sm) {
            Text(eyebrow)
                .font(.caption.weight(.bold))
                .tracking(1.7)
                .foregroundStyle(eyebrowInk ?? sodaAccentText)
                .textCase(.uppercase)
                .lineLimit(1)
            Text(title)
                .font(SodaTypography.pageTitle)
                .tracking(-0.9)
                .foregroundStyle(titleInk ?? .primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .minimumScaleFactor(0.78)
            if let subtitle {
                Text(subtitle)
                    .font(.subheadline)
                    .foregroundStyle(subtitleInk ?? .secondary)
                    .lineLimit(3)
                    .lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

struct SodaQuickAction: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    let detail: String
    let icon: String
    var count: Int? = nil
    var emphasized = false
    @Environment(\.colorScheme) private var scheme

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            HStack(alignment: .center, spacing: 8) {
                Image(systemName: icon)
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(emphasized ? sodaOnAccent : sodaColor)
                    .frame(width: 40, height: 40)
                    .background(
                        emphasized
                            ? AnyShapeStyle(Color.white.opacity(0.16))
                            : AnyShapeStyle(SodaThemeTokens.accentSoft.opacity(
                                scheme == .dark ? 0.24 : 0.78)),
                        in: RoundedRectangle(
                            cornerRadius: SodaRadius.control, style: .continuous))
                Spacer(minLength: 4)
                if let count {
                    Text("\(count)")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(emphasized
                            ? sodaOnAccent.opacity(0.88) : Color.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            emphasized ? Color.white.opacity(0.14)
                                : Color.primary.opacity(0.045),
                            in: Capsule())
                }
                Image(systemName: "arrow.up.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(emphasized
                        ? sodaOnAccent.opacity(0.72) : Color.secondary.opacity(0.65))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(title)
                    .font(.headline.weight(.semibold))
                    .tracking(-0.2)
                    .foregroundStyle(emphasized ? sodaOnAccent : Color.primary)
                    .lineLimit(1)
                Text(detail)
                    .font(.caption)
                    .foregroundStyle(emphasized
                        ? sodaOnAccent.opacity(0.78) : Color.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(SodaSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 114, alignment: .leading)
        .background {
            if emphasized {
                shape.fill(sodaGradient)
            } else {
                shape.fill(SodaThemeTokens.card(scheme).opacity(0.92))
            }
        }
        .overlay {
            shape.strokeBorder(
                emphasized ? Color.white.opacity(0.22)
                    : SodaThemeTokens.separator(scheme),
                lineWidth: 0.6)
        }
        .overlay(alignment: .topTrailing) {
            if !emphasized {
                Circle()
                    .fill(sodaColor.opacity(scheme == .dark ? 0.10 : 0.065))
                    .frame(width: 84, height: 84)
                    .blur(radius: 24)
                    .offset(x: 22, y: -28)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
        }
        .clipShape(shape)
        .shadow(
            color: emphasized ? sodaDeep.opacity(0.20)
                : Color.black.opacity(scheme == .dark
                    ? SodaElevation.cardShadowOpacity : 0.04),
            radius: emphasized ? 16 : SodaElevation.cardShadowRadius,
            x: 0, y: emphasized ? 8 : SodaElevation.cardShadowY)
        .contentShape(shape)
    }
}

struct SodaChip: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    var icon: String? = nil
    var selected = false
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.caption.weight(.semibold)) }
            Text(title).font(.subheadline.weight(.medium)).lineLimit(1)
        }
        .foregroundStyle(selected ? sodaOnAccent : .primary)
        .padding(.horizontal, 14).frame(minHeight: SodaLayout.touchTarget)
        .background(selected ? AnyShapeStyle(sodaGradient) : AnyShapeStyle(SodaThemeTokens.card(scheme).opacity(0.9)), in: Capsule())
        .overlay(Capsule().strokeBorder(selected ? Color.clear : SodaThemeTokens.separator(scheme), lineWidth: 0.5))
    }
}

struct SodaResultCard: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    let subtitle: String
    let cover: String?
    var circular = false
    var badge: String? = nil
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        HStack(spacing: SodaSpacing.md) {
            SodaArtwork(cover: cover, size: 58, circular: circular)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.semibold)).tracking(-0.2).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 4)
            if let badge {
                SodaBadge(title: badge)
            }
            Image(systemName: "chevron.right").font(.caption.weight(.bold)).foregroundStyle(.tertiary)
        }
        .padding(14)
        .background(SodaThemeTokens.card(scheme).opacity(0.88),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
            .strokeBorder(SodaThemeTokens.separator(scheme),
                          lineWidth: SodaElevation.hairline))
        .contentShape(Rectangle())
    }
}

// MARK: - Soda UI 3.0 tokens and components
//
// UI 3.0 keeps the UI 2.1 identity (warm paper, one accent)
// and deepens it: layered surfaces with a
// hairline edge and soft elevation, one motion language that
// honours Reduce Motion everywhere, and shared controls so every
// page presses, loads and progresses the same way. Nothing here
// touches playback, persistence or line configuration.

enum SodaMotion {
    enum Kind {
        case theme, standard, emphasis, press
        var duration: Double {
            switch self {
            case .theme: return 0.35
            case .standard: return 0.24
            case .emphasis: return 0.38
            case .press: return 0.16
            }
        }
    }
    /// The single gate every UI 3.0 animation passes through:
    /// Reduce Motion always wins and yields no animation at all.
    static func animation(reduceMotion: Bool, kind: Kind) -> Animation? {
        guard !reduceMotion else { return nil }
        switch kind {
        case .theme, .standard:
            return .easeInOut(duration: kind.duration)
        case .emphasis:
            return .spring(response: kind.duration, dampingFraction: 0.86)
        case .press:
            return .easeOut(duration: kind.duration)
        }
    }
    static func pressedScale(reduceMotion: Bool, isPressed: Bool) -> CGFloat {
        isPressed && !reduceMotion ? 0.97 : 1
    }
    /// Interactive spring for finger-driven surfaces: follows
    /// the release velocity instead of a fixed ease, and
    /// settles without a hard stop.
    static func interactiveSpring(reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return nil }
        return .spring(response: 0.38, dampingFraction: 0.86)
    }
    /// Resistance past a limit, so a drag that cannot go
    /// further still moves a little and springs back.
    static func rubberBand(_ value: CGFloat, limit: CGFloat) -> CGFloat {
        guard limit > 0 else { return value }
        let sign: CGFloat = value < 0 ? -1 : 1
        let x = abs(value)
        return sign * limit * x / (x + limit)
    }
    /// 0 at rest, 1 at a full-page drag: drives the scale,
    /// corner radius and dimming that move with the finger.
    static func dragProgress(offset: CGFloat,
                             pageLength: CGFloat) -> CGFloat {
        guard pageLength > 0 else { return 0 }
        return min(max(offset / pageLength, 0), 1)
    }
    static func dragScale(progress: CGFloat) -> CGFloat {
        1 - 0.06 * min(max(progress, 0), 1)
    }
    static func dragCornerRadius(progress: CGFloat) -> CGFloat {
        28 * min(max(progress, 0), 1)
    }
}

extension SodaLayout {
    /// Regular width (iPad, wide split view) reads in a wider
    /// column; compact keeps the UI 2.1 column exactly.
    static func contentMaxWidth(isRegularWidth: Bool) -> CGFloat {
        isRegularWidth ? 920 : contentMaxWidth
    }
    static func isWide(containerWidth: CGFloat) -> Bool {
        containerWidth >= 700
    }
    /// Card grids: two across on phones, more as the container
    /// widens, never so many that a card turns into a sliver.
    static func gridColumnCount(containerWidth: CGFloat,
                                minimumCardWidth: CGFloat = 160) -> Int {
        guard containerWidth > 0, minimumCardWidth > 0 else { return 2 }
        let fitted = Int((containerWidth + SodaSpacing.md)
                         / (minimumCardWidth + SodaSpacing.md))
        return min(6, max(2, fitted))
    }
    static func artworkRadius(forSize size: CGFloat) -> CGFloat {
        if size > 160 { return SodaRadius.cover }
        if size > 60 { return 18 }
        return 10
    }
    static let sheetDetentHeights: [CGFloat] = [320, 520]
}

enum SodaElevation {
    static let cardShadowOpacity: Double = 0.08
    static let cardShadowRadius: CGFloat = 8
    static let cardShadowY: CGFloat = 6
    static let floatingShadowOpacity: Double = 0.16
    static let floatingShadowRadius: CGFloat = 20
    static let floatingShadowY: CGFloat = 10
    static let hairline: CGFloat = 0.5
}

/// One pressed feel for every tappable surface: a small settle
/// and dim, both removed under Reduce Motion.
struct SodaPressButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(SodaMotion.pressedScale(
                reduceMotion: reduceMotion,
                isPressed: configuration.isPressed))
            .opacity(configuration.isPressed ? 0.82 : 1)
            .animation(SodaMotion.animation(reduceMotion: reduceMotion,
                                            kind: .press),
                       value: configuration.isPressed)
    }
}

enum SodaButtonKind {
    case primary, secondary, ghost, destructive
    var isFilled: Bool { self == .primary || self == .destructive }
}

struct SodaButton: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    var icon: String? = nil
    var kind: SodaButtonKind = .primary
    var isLoading = false
    var expands = true
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var isEnabled

    init(title: String, icon: String? = nil, kind: SodaButtonKind = .primary,
         isLoading: Bool = false, expands: Bool = true,
         action: @escaping () -> Void) {
        self.title = title
        self.icon = icon
        self.kind = kind
        self.isLoading = isLoading
        self.expands = expands
        self.action = action
    }
    // Call sites read better with the visual name spelled out.
    init(title: String, icon: String? = nil, style: SodaButtonKind,
         isLoading: Bool = false, expands: Bool = true,
         action: @escaping () -> Void) {
        self.init(title: title, icon: icon, kind: style,
                  isLoading: isLoading, expands: expands, action: action)
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: SodaSpacing.sm) {
                if isLoading {
                    ProgressView().controlSize(.small)
                        .tint(kind == .primary ? sodaOnAccent
                            : kind.isFilled ? .white : sodaColor)
                } else if let icon {
                    Image(systemName: icon)
                        .font(.subheadline.weight(.semibold))
                }
                Text(title).font(.body.weight(.semibold)).tracking(-0.2)
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
            .foregroundStyle(foreground)
            .padding(.horizontal, SodaSpacing.xl)
            .frame(maxWidth: expands ? .infinity : nil)
            .frame(minHeight: 52)
            .background(background, in: Capsule())
            .overlay(Capsule().strokeBorder(border,
                                            lineWidth: SodaElevation.hairline))
            .shadow(color: kind == .primary && isEnabled
                        ? sodaColor.opacity(0.22) : .clear,
                    radius: 10, y: 4)
            .opacity(isEnabled ? 1 : 0.45)
            .contentShape(Capsule())
        }
        .buttonStyle(SodaPressButtonStyle())
        .disabled(isLoading)
        .accessibilityLabel(title)
        .accessibilityValue(isLoading ? "处理中" : "")
    }
    private var foreground: Color {
        switch kind {
        case .primary: return sodaOnAccent
        case .destructive: return .white
        case .secondary: return sodaColor
        case .ghost: return .primary
        }
    }
    private var background: AnyShapeStyle {
        switch kind {
        case .primary: return AnyShapeStyle(sodaGradient)
        case .destructive: return AnyShapeStyle(Color.red.opacity(0.88))
        case .secondary:
            return AnyShapeStyle(SodaThemeTokens.card(scheme).opacity(0.92))
        case .ghost: return AnyShapeStyle(Color.primary.opacity(0.05))
        }
    }
    private var border: Color {
        switch kind {
        case .primary, .destructive: return .white.opacity(0.28)
        case .secondary, .ghost: return SodaThemeTokens.separator(scheme)
        }
    }
}

struct SodaIconButton: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let icon: String
    let label: String
    var isActive = false
    var filled = false
    var diameter: CGFloat = SodaLayout.touchTarget
    let action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.body.weight(.semibold))
                .foregroundStyle(isActive ? sodaColor
                                 : filled ? sodaOnAccent : .secondary)
                .frame(width: diameter, height: diameter)
                .background {
                    if filled {
                        Circle().fill(sodaGradient)
                            .shadow(color: sodaColor.opacity(0.26),
                                    radius: 10, y: 4)
                    } else if isActive {
                        Circle().fill(SodaThemeTokens.accentSoft
                            .opacity(scheme == .dark ? 0.28 : 0.85))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(SodaPressButtonStyle())
        .accessibilityLabel(label)
        .accessibilityAddTraits(isActive ? [.isSelected] : [])
    }
}

/// The one artwork treatment: continuous corners scaled to the
/// size, a hairline edge, elevation only once the art is large
/// enough to carry it, and a playing mark when asked.
struct SodaArtwork: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let cover: String?
    var size: CGFloat = SodaLayout.trackArtwork
    var circular = false
    var large = false
    var isPlaying = false
    var body: some View {
        CoverImage(cover: cover, large: large)
            .frame(width: size, height: size)
            .clipped()
            .clipShape(circular
                ? SodaAnyShape(Circle())
                : SodaAnyShape(RoundedRectangle(
                    cornerRadius: SodaLayout.artworkRadius(forSize: size),
                    style: .continuous)))
            .overlay {
                if circular {
                    Circle().strokeBorder(Color.primary.opacity(0.08),
                                          lineWidth: SodaElevation.hairline)
                } else {
                    RoundedRectangle(
                        cornerRadius: SodaLayout.artworkRadius(forSize: size),
                        style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08),
                                      lineWidth: SodaElevation.hairline)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if isPlaying {
                    Image(systemName: "waveform")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(sodaOnAccent)
                        .frame(width: 20, height: 20)
                        .background(sodaColor, in: Circle())
                        .overlay(Circle().strokeBorder(
                            .white.opacity(0.35),
                            lineWidth: SodaElevation.hairline))
                        .padding(4)
                        .accessibilityHidden(true)
                }
            }
            // List-row artwork carries no shadow: a blurred
            // shadow per row is an offscreen pass the scroll
            // has to composite for every visible cover.
            .shadow(color: .black.opacity(size > 60 ? 0.16 : 0),
                    radius: size > 60 ? 14 : 0,
                    y: size > 60 ? 8 : 0)
            .accessibilityHidden(true)
    }
}

struct SodaBadge: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        Text(title)
            .font(.caption2.weight(.bold)).tracking(0.2).lineLimit(1)
            .foregroundStyle(sodaAccentText)
            .padding(.horizontal, SodaSpacing.sm)
            .padding(.vertical, SodaSpacing.xs)
            .background(SodaThemeTokens.accentSoft
                            .opacity(scheme == .dark ? 0.28 : 0.85),
                        in: Capsule())
            .accessibilityHidden(true)
    }
}

/// Determinate progress in the app accent. The fraction is
/// clamped here once so no call site can draw past the track.
struct SodaProgressBar: View {
    @Environment(\.sodaPalette) private var sodaPalette
    var fraction: Double
    var height: CGFloat = 4
    var tint: Color = sodaColor
    var trackOpacity: Double = 0.14
    static func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return 0 }
        return min(max(value, 0), 1)
    }
    var body: some View {
        GeometryReader { geo in
            let value = Self.clamped(fraction)
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(trackOpacity))
                Capsule().fill(tint)
                    .frame(width: max(geo.size.width * value,
                                      value > 0 ? height : 0))
            }
        }
        .frame(height: height)
        .accessibilityElement(children: .ignore)
        .accessibilityValue("\(Int(Self.clamped(fraction) * 100))%")
    }
}

/// In-page search field: magnifier, clear button, cancel while
/// editing, and the query capped before it ever reaches search.
struct SodaSearchField: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Binding var text: String
    var prompt = "搜索歌曲、歌手、专辑、歌单"
    var onSubmit: () -> Void = {}
    @FocusState private var focused: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let maxQueryLength = 100
    static func capped(_ value: String) -> String {
        String(value.prefix(maxQueryLength))
    }
    static func isSearchable(_ value: String) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        HStack(spacing: SodaSpacing.sm) {
            HStack(spacing: SodaSpacing.sm) {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(focused ? sodaColor : .secondary)
                TextField(prompt, text: $text)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled(true)
                    .submitLabel(.search)
                    .focused($focused)
                    .onSubmit {
                        focused = false
                        onSubmit()
                    }
                    .accessibilityLabel("搜索")
                if !text.isEmpty {
                    Button {
                        text = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.tertiary)
                            .frame(width: SodaLayout.touchTarget,
                               height: SodaLayout.touchTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清除搜索文字")
                }
            }
            .padding(.leading, SodaSpacing.lg)
            .frame(minHeight: 48)
            .background(SodaThemeTokens.card(scheme).opacity(0.92),
                        in: RoundedRectangle(cornerRadius: SodaRadius.card,
                                             style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: SodaRadius.card,
                                      style: .continuous)
                .strokeBorder(focused ? sodaColor.opacity(0.45)
                              : SodaThemeTokens.separator(scheme),
                              lineWidth: focused ? 1 : SodaElevation.hairline))
            .shadow(color: .black.opacity(SodaElevation.cardShadowOpacity),
                    radius: SodaElevation.cardShadowRadius,
                    y: SodaElevation.cardShadowY)
            if focused {
                Button("取消") {
                    text = ""
                    focused = false
                }
                .font(.body.weight(.medium))
                .frame(minHeight: SodaLayout.touchTarget)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        }
        .animation(SodaMotion.animation(reduceMotion: reduceMotion,
                                        kind: .standard),
                   value: focused)
        .onChange(of: text) { value in
            let capped = Self.capped(value)
            if capped != value { text = capped }
        }
    }
}

/// Sliding segmented control for the search categories. The
/// indicator travels with matched geometry and stands still
/// under Reduce Motion.
struct SodaSegmentedControl: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let titles: [String]
    @Binding var selection: Int
    @Namespace private var indicator
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func clampedSelection(_ value: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(value, 0), count - 1)
    }

    var body: some View {
        HStack(spacing: SodaSpacing.xs) {
            ForEach(Array(titles.enumerated()), id: \.offset) { index, title in
                let selected = Self.clampedSelection(selection,
                                                     count: titles.count) == index
                Button {
                    withAnimation(SodaMotion.animation(
                        reduceMotion: reduceMotion, kind: .standard)) {
                        selection = index
                    }
                } label: {
                    Text(title)
                        .font(.subheadline.weight(selected ? .bold : .medium))
                        .lineLimit(1).minimumScaleFactor(0.8)
                        .foregroundStyle(selected ? sodaOnAccent : .primary)
                        .frame(maxWidth: .infinity)
                        .frame(minHeight: SodaLayout.touchTarget)
                        .background {
                            if selected {
                                Capsule().fill(sodaGradient)
                                    .matchedGeometryEffect(id: "segment",
                                                           in: indicator)
                                    .shadow(color: sodaColor.opacity(0.22),
                                            radius: 8, y: 3)
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(title)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(SodaSpacing.xs)
        .background(SodaThemeTokens.card(scheme).opacity(0.85), in: Capsule())
        .overlay(Capsule().strokeBorder(SodaThemeTokens.separator(scheme),
                                        lineWidth: SodaElevation.hairline))
    }
}

/// Label / value row used across settings and detail metadata.
struct SodaSettingsRow: View {
    @Environment(\.sodaPalette) private var sodaPalette
    @Environment(\.colorScheme) private var scheme
    let title: String
    var value: String? = nil
    var icon: String? = nil
    var valueColor: Color = .secondary
    var body: some View {
        HStack(spacing: SodaSpacing.md) {
            if let icon {
                Image(systemName: icon)
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(sodaAccentText)
                    .frame(width: 30, height: 30)
                    .background(SodaThemeTokens.accentSoft
                        .opacity(scheme == .dark ? 0.28 : 0.85),
                        in: RoundedRectangle(
                            cornerRadius: SodaRadius.control,
                            style: .continuous))
                    .accessibilityHidden(true)
            }
            Text(title).foregroundStyle(.primary).lineLimit(1)
            Spacer(minLength: SodaSpacing.sm)
            if let value {
                Text(value).foregroundStyle(valueColor)
                    .monospacedDigit().lineLimit(1)
                    .multilineTextAlignment(.trailing)
            }
        }
        .frame(minHeight: SodaLayout.touchTarget)
        .accessibilityElement(children: .combine)
    }
}

enum SodaSheetSize {
    case compact, medium, large
    var detents: Set<PresentationDetent> {
        switch self {
        case .compact: return [.height(SodaLayout.sheetDetentHeights[0]), .large]
        case .medium: return [.medium, .large]
        case .large: return [.large]
        }
    }
}

private struct SodaBottomSheetModifier: ViewModifier {
    var size: SodaSheetSize
    func body(content: Content) -> some View {
        content
            .presentationDetents(size.detents)
            .presentationDragIndicator(.visible)
    }
}

extension View {
    /// Every sheet in the app presents the same way: a grab
    /// handle, a resting height that fits its content, and
    /// room to pull up to full height.
    func sodaBottomSheet(_ size: SodaSheetSize = .medium) -> some View {
        modifier(SodaBottomSheetModifier(size: size))
    }
}

/// Drag open / close values shared by every presented
/// surface, matching HAoMusic: the mini player expands on
/// a 28pt upward drag (72pt predicted), presented pages
/// follow the finger down and dismiss past 110pt (190pt
/// predicted), springing back otherwise.
enum SodaDragMetrics {
    static let dismissDistance: CGFloat = 110
    static let dismissPrediction: CGFloat = 190
    static let expandDistance: CGFloat = 28
    static let expandPrediction: CGFloat = 72
    static let indicatorWidth: CGFloat = 36
    static let indicatorHeight: CGFloat = 5

    static func shouldDismiss(translation: CGFloat,
                              predicted: CGFloat) -> Bool {
        translation > dismissDistance
            || predicted > dismissPrediction
    }

    static func shouldExpand(translation: CGFloat,
                             predicted: CGFloat) -> Bool {
        translation < -expandDistance
            || predicted < -expandPrediction
    }
}

/// Drag-down-to-close for full-screen covers: the page
/// follows the finger, a grabber sits at the top, and
/// releasing past the threshold dismisses while a short
/// drag springs back.
private struct SodaDragDismissModifier: ViewModifier {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var offset: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .scaleEffect(SodaMotion.dragScale(
                progress: SodaMotion.dragProgress(
                    offset: offset, pageLength: 700)))
            .clipShape(RoundedRectangle(
                cornerRadius: SodaMotion.dragCornerRadius(
                    progress: SodaMotion.dragProgress(
                        offset: offset, pageLength: 700)),
                style: .continuous))
            .offset(y: offset)
            .overlay(alignment: .top) {
                Capsule()
                    .fill(.primary.opacity(0.45))
                    .frame(width: SodaDragMetrics.indicatorWidth,
                           height: SodaDragMetrics.indicatorHeight)
                    .padding(.top, 8)
                    .accessibilityHidden(true)
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 3,
                            coordinateSpace: .global)
                    .onChanged { value in
                        guard !reduceMotion else { return }
                        offset = max(value.translation.height, 0)
                    }
                    .onEnded { value in
                        if SodaDragMetrics.shouldDismiss(
                            translation: value.translation.height,
                            predicted: value.predictedEndTranslation.height) {
                            dismiss()
                        } else {
                            withAnimation(.spring(response: 0.38,
                                                  dampingFraction: 0.86)) {
                                offset = 0
                            }
                        }
                    })
    }
}

extension View {
    func sodaDragDismiss() -> some View {
        modifier(SodaDragDismissModifier())
    }
    /// Full-screen covers sit on a black presentation
    /// layer by default: dragging the player down showed
    /// that black layer instead of the page underneath,
    /// unlike Apple Music where the page itself shows.
    /// Clear it so the drag reveals the app.
    @ViewBuilder
    func sodaClearPresentationBackground() -> some View {
        if #available(iOS 16.4, *) {
            self.presentationBackground(.clear)
        } else {
            self
        }
    }
}
