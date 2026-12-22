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
}

struct PageTitleHeader: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title).font(.largeTitle.bold()).tracking(-0.5).lineLimit(1).minimumScaleFactor(0.7)
            Spacer()
        }
    }
}

struct SodaSectionHeader: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String
    var subtitle: String? = nil
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 8) {
                Text(title).font(.title2.bold()).tracking(-0.4).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                if let actionTitle, let action {
                    Button(actionTitle, action: action)
                        .font(.caption.weight(.semibold))
                        .frame(minHeight: SodaLayout.touchTarget)
                }
            }
            if let subtitle {
                Text(subtitle).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// detail hero: big centred artwork, title2 bold title,
// secondary subtitle, metadata capsule, 60pt play/shuffle capsules.
struct DetailHero<Actions: View>: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let cover: String?
    let title: String
    var subtitle: String? = nil
    var metadata: String? = nil
    var circular = false
    /// When set, the subtitle is a button (album page: tap the
    /// artist name to open the artist page).
    var onSubtitleTap: (() -> Void)? = nil
    @ViewBuilder var actions: () -> Actions
    var body: some View {
        VStack(spacing: 0) {
                // Container-driven: fills the available column up
                // to 340pt, shrinks in split view, never the screen.
                CoverImage(cover: cover, large: true)
                    .aspectRatio(1, contentMode: .fit)
                    .frame(maxWidth: 340)
                    .padding(.horizontal, SodaLayout.inset)
                    .clipped()
                    .clipShape(circular ? SodaAnyShape(Circle())
                               : SodaAnyShape(RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous)))
                    .overlay {
                        if circular {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        } else {
                            RoundedRectangle(cornerRadius: SodaRadius.cover, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
                        }
                    }
                    .shadow(color: .black.opacity(0.20), radius: 20, y: 12)
                Text(title).font(.title2.bold()).tracking(-0.5)
                    .multilineTextAlignment(.center).lineLimit(2)
                    .padding(.top, 24).padding(.horizontal, SodaLayout.inset)
                if let subtitle, !subtitle.isEmpty {
                    if let onSubtitleTap {
                        Button(action: onSubtitleTap) {
                            HStack(spacing: 3) {
                                Text(subtitle).font(.subheadline)
                                    .lineLimit(1)
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(sodaColor)
                            .frame(minHeight: SodaLayout.touchTarget)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, SodaLayout.inset)
                        .accessibilityLabel("打开歌手 \(subtitle)")
                    } else {
                        Text(subtitle).font(.subheadline).foregroundStyle(.secondary)
                            .lineLimit(1).padding(.top, 8)
                            .padding(.horizontal, SodaLayout.inset)
                    }
                }
                if let metadata, !metadata.isEmpty {
                    Text(metadata).font(.footnote.weight(.semibold)).tracking(0.2)
                        .foregroundStyle(.secondary).lineLimit(1).monospacedDigit()
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5))
                        .padding(.top, 12)
                }
                actions().padding(.top, 16)
                    .padding(.horizontal, SodaLayout.inset)
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20).padding(.bottom, 20)
        .background {
            ZStack {
                CoverImage(cover: cover, large: true)
                    .blur(radius: 60)
                    .opacity(0.38)
                    .scaleEffect(1.3)
                LinearGradient(
                    colors: [sodaPalette.background.opacity(0.25),
                             sodaPalette.background.opacity(0.88),
                             sodaPalette.background],
                    startPoint: .top, endPoint: .bottom)
            }
            .clipped()
            .accessibilityHidden(true)
        }
    }
}

struct SodaAnyShape: Shape {
    private let pathFn: (CGRect) -> Path
    init<S: Shape>(_ shape: S) { pathFn = { shape.path(in: $0) } }
    func path(in rect: CGRect) -> Path { pathFn(rect) }
}

// primary actions: 60pt capsules, accent gradient play,
// glass shuffle, spacing 12.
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
        HStack(spacing: SodaSpacing.md) {
            SodaButton(title: "播放全部", icon: "play.fill", style: .primary) {
                player.shuffle = false
                if let first = songs.first {
                    recordAccepted(first)
                    player.play(first, in: songs)
                }
            }
            .disabled(songs.isEmpty)
            SodaButton(title: "随机播放", icon: "shuffle", style: .secondary) {
                player.shuffle = true
                if let song = songs.randomElement() {
                    recordAccepted(song)
                    player.play(song, in: songs)
                }
            }
            .disabled(songs.isEmpty)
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
struct SodaEmptyState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let title: String; let icon: String; var message: String? = nil
    var body: some View { VStack(spacing: SodaSpacing.md) { Image(systemName: icon).font(.title2).foregroundStyle(sodaColor); Text(title).font(.headline); if let message { Text(message).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center) } }.padding(SodaSpacing.xxl).frame(maxWidth: .infinity) }
}
struct SodaLoadingState: View { var text = "正在加载"; var body: some View { VStack(spacing: SodaSpacing.md) { ProgressView(); Text(text).font(.subheadline).foregroundStyle(.secondary) }.frame(maxWidth: .infinity).padding(SodaSpacing.xxl) } }
struct SodaErrorState: View {
    @Environment(\.sodaPalette) private var sodaPalette
    let message: String; var retry: (() -> Void)? = nil
    var body: some View { VStack(spacing: SodaSpacing.md) { Image(systemName: "exclamationmark.triangle").foregroundStyle(sodaColor); Text(message).font(.subheadline).multilineTextAlignment(.center); if let retry { SodaButton(title: "重试", icon: "arrow.clockwise", kind: .secondary, expands: false, action: retry) } }.padding(SodaSpacing.xxl).frame(maxWidth: .infinity) }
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
        VStack(alignment: .leading, spacing: SodaSpacing.xs) {
            Text(eyebrow).font(.caption.weight(.bold)).tracking(1.6)
                .foregroundStyle(eyebrowInk ?? sodaAccentText)
                .textCase(.uppercase)
            Text(title).font(SodaTypography.pageTitle).tracking(-0.8)
                .foregroundStyle(titleInk ?? .primary)
                .lineLimit(1).minimumScaleFactor(0.72)
            if let subtitle {
                Text(subtitle).font(.subheadline)
                    .foregroundStyle(subtitleInk ?? .secondary)
                    .lineLimit(2)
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
    var body: some View {
        VStack(alignment: .leading, spacing: SodaSpacing.md) {
            HStack {
                Image(systemName: icon).font(.headline.weight(.semibold))
                    .foregroundStyle(emphasized ? sodaOnAccent : sodaColor)
                    .frame(width: 38, height: 38)
                    .background(emphasized ? AnyShapeStyle(sodaGradient) : AnyShapeStyle(SodaThemeTokens.accentSoft.opacity(scheme == .dark ? 0.22 : 0.75)),
                                in: RoundedRectangle(cornerRadius: SodaRadius.control, style: .continuous))
                Spacer()
                if let count {
                    Text("\(count)").font(.caption.weight(.bold)).monospacedDigit()
                        .foregroundStyle(.secondary)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).foregroundStyle(.primary).lineLimit(1)
                Text(detail).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
        .padding(SodaSpacing.lg)
        .frame(maxWidth: .infinity, minHeight: 112, alignment: .leading)
        .background(SodaThemeTokens.card(scheme).opacity(0.88),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
            .strokeBorder(SodaThemeTokens.separator(scheme), lineWidth: 0.5))
        .contentShape(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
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
        .padding(SodaSpacing.md)
        .background(SodaThemeTokens.card(scheme).opacity(0.88),
                    in: RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: SodaRadius.card, style: .continuous)
            .strokeBorder(SodaThemeTokens.separator(scheme), lineWidth: 0.5))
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
    static let cardShadowRadius: CGFloat = 14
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
            .shadow(color: .black.opacity(size > 60 ? 0.16 : 0.08),
                    radius: size > 60 ? 14 : 5,
                    y: size > 60 ? 8 : 2)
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
    let title: String
    var value: String? = nil
    var icon: String? = nil
    var valueColor: Color = .secondary
    var body: some View {
        HStack(spacing: SodaSpacing.md) {
            if let icon {
                Image(systemName: icon)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(sodaColor)
                    .frame(width: 28)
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
