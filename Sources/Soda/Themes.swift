import SwiftUI
import UIKit

// MARK: - Theme palettes
//
// Twelve fixed themes plus one custom theme. Every theme has a
// light and a dark palette; the appearance choice (follow
// system / light / dark) picks which one is live, so any theme
// works in dark mode and follows the device scheme. Every page
// background, card and accent reads the current palette, so a
// change recolours the whole app in the same frame.

struct SodaRGB: Equatable {
    var red: Double
    var green: Double
    var blue: Double

    var color: Color { Color(red: red, green: green, blue: blue) }

    var hex: String {
        func byte(_ value: Double) -> Int {
            min(max(Int((value * 255).rounded()), 0), 255)
        }
        return String(format: "%02X%02X%02X", byte(red), byte(green), byte(blue))
    }

    var luminance: Double {
        0.2126 * red + 0.7152 * green + 0.0722 * blue
    }

    /// WCAG relative luminance (linearised sRGB). The plain
    /// gamma-space `luminance` above misjudges mid tones, which
    /// is how white text ended up on light accents.
    var relativeLuminance: Double {
        func linear(_ value: Double) -> Double {
            let v = min(max(value, 0), 1)
            return v <= 0.03928 ? v / 12.92
                : pow((v + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linear(red) + 0.7152 * linear(green)
            + 0.0722 * linear(blue)
    }

    func contrastRatio(with other: SodaRGB) -> Double {
        let mine = relativeLuminance
        let theirs = other.relativeLuminance
        return (max(mine, theirs) + 0.05) / (min(mine, theirs) + 0.05)
    }

    /// Black or white, whichever reads better on this colour.
    /// One of the two always clears 4.5:1, so text placed on an
    /// accent fill never lands white-on-light.
    var bestForeground: SodaRGB {
        contrastRatio(with: .black) >= contrastRatio(with: .white)
            ? .black : .white
    }

    /// This colour shifted toward black or white (whichever
    /// direction gains contrast) until it reads at `minimum`
    /// against every background given, or the shift runs out.
    /// Used to derive a text-safe variant of a brand accent
    /// without changing the accent itself.
    func adjustedForContrast(against backgrounds: [SodaRGB],
                             minimum: Double = 4.5) -> SodaRGB {
        func passes(_ candidate: SodaRGB) -> Bool {
            backgrounds.allSatisfy {
                candidate.contrastRatio(with: $0) >= minimum
            }
        }
        if passes(self) { return self }
        // Darken on light grounds, lighten on dark ones; judge
        // by the ground this colour is closest to failing on.
        let darkestGround = backgrounds.map(\.relativeLuminance).min() ?? 1
        let target: SodaRGB = darkestGround > 0.18 ? .black : .white
        var step = 0.04
        while step <= 1.0 {
            let candidate = mixed(with: target, amount: step)
            if passes(candidate) { return candidate }
            step += 0.04
        }
        return target
    }

    func mixed(with other: SodaRGB, amount: Double) -> SodaRGB {
        let t = min(max(amount, 0), 1)
        return SodaRGB(red: red + (other.red - red) * t,
                       green: green + (other.green - green) * t,
                       blue: blue + (other.blue - blue) * t)
    }

    static let black = SodaRGB(red: 0, green: 0, blue: 0)
    static let white = SodaRGB(red: 1, green: 1, blue: 1)

    static func parse(_ hex: String) -> SodaRGB? {
        var text = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("#") { text = String(text.dropFirst()) }
        guard text.count == 6, let value = UInt32(text, radix: 16) else {
            return nil
        }
        return SodaRGB(red: Double((value >> 16) & 0xFF) / 255,
                       green: Double((value >> 8) & 0xFF) / 255,
                       blue: Double(value & 0xFF) / 255)
    }

    init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    init(hex: String) {
        self = SodaRGB.parse(hex) ?? .black
    }

    init(color: Color) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        if UIColor(color).getRed(&r, green: &g, blue: &b, alpha: &a) {
            self.init(red: Double(r), green: Double(g), blue: Double(b))
        } else {
            self = .black
        }
    }
}

struct SodaPalette: Equatable, Identifiable {
    let id: String
    let name: String
    let isDark: Bool
    let backgroundRGB: SodaRGB
    let cardRGB: SodaRGB
    let accentRGB: SodaRGB
    let textRGB: SodaRGB
    let secondaryRGB: SodaRGB

    init(id: String, name: String, isDark: Bool,
         background: String, card: String, accent: String,
         text: String, secondary: String) {
        self.id = id
        self.name = name
        self.isDark = isDark
        backgroundRGB = SodaRGB(hex: background)
        cardRGB = SodaRGB(hex: card)
        accentRGB = SodaRGB(hex: accent)
        textRGB = SodaRGB(hex: text)
        secondaryRGB = SodaRGB(hex: secondary)
    }

    init(id: String, name: String, isDark: Bool,
         backgroundRGB: SodaRGB, cardRGB: SodaRGB, accentRGB: SodaRGB,
         textRGB: SodaRGB, secondaryRGB: SodaRGB) {
        self.id = id
        self.name = name
        self.isDark = isDark
        self.backgroundRGB = backgroundRGB
        self.cardRGB = cardRGB
        self.accentRGB = accentRGB
        self.textRGB = textRGB
        self.secondaryRGB = secondaryRGB
    }

    var background: Color { backgroundRGB.color }
    var card: Color { cardRGB.color }
    var accent: Color { accentRGB.color }
    var text: Color { textRGB.color }
    var secondary: Color { secondaryRGB.color }
    var separator: Color {
        backgroundRGB.mixed(with: textRGB, amount: isDark ? 0.16 : 0.10).color
    }
    /// Selected-row / mini-player tint: the accent washed into
    /// the page background. This is the one selected-state
    /// colour every surface shares.
    var selectedRGB: SodaRGB {
        accentRGB.mixed(with: backgroundRGB, amount: isDark ? 0.72 : 0.86)
    }
    var selected: Color { selectedRGB.color }
    var accentSoft: Color { selected }
    /// Text and icons placed on an accent fill.
    var onAccentRGB: SodaRGB { accentRGB.bestForeground }
    var onAccent: Color { onAccentRGB.color }
    /// The accent made safe for small text on the page, card
    /// and selected tint (the brand accent itself stays as-is
    /// for fills and large marks).
    var accentTextRGB: SodaRGB {
        accentRGB.adjustedForContrast(
            against: [backgroundRGB, cardRGB, selectedRGB])
    }
    var accentText: Color { accentTextRGB.color }
    var accentLight: Color {
        accentRGB.mixed(with: .white, amount: 0.28).color
    }
    var accentDeep: Color {
        accentRGB.mixed(with: .black, amount: 0.22).color
    }
    // The player keeps white controls, so its backdrop is the theme
    // deepened toward black: a light theme still reads as itself
    // (pink, mint, cream) without washing the controls out.
    var playerTop: Color {
        backgroundRGB.mixed(with: accentRGB, amount: 0.35)
            .mixed(with: .black, amount: isDark ? 0.18 : 0.62).color
    }
    var playerBottom: Color {
        backgroundRGB.mixed(with: .black, amount: isDark ? 0.45 : 0.84).color
    }
}

/// One theme in both schemes. The palettes share the theme id
/// and name; `isDark` says which scheme the palette is for.
struct SodaTheme: Equatable, Identifiable {
    let id: String
    let name: String
    let light: SodaPalette
    let dark: SodaPalette

    func palette(isDark: Bool) -> SodaPalette {
        isDark ? dark : light
    }
}

enum SodaThemes {
    static let cream = SodaPalette(
        id: "cream", name: "奶油汽水", isDark: false,
        background: "F6F5F1", card: "FFFFFF", accent: "D94B43",
        text: "1D1B19", secondary: "7A756E")
    static let vinyl = SodaPalette(
        id: "vinyl", name: "午夜黑胶", isDark: true,
        background: "101113", card: "1E1E20", accent: "F06A60",
        text: "F5F2EE", secondary: "A7A29B")
    static let all: [SodaTheme] = [
        SodaTheme(id: "cream", name: "奶油汽水",
                  light: SodaPalette(id: "cream", name: "奶油汽水", isDark: false,
            background: "F6F5F1", card: "FFFFFF", accent: "D94B43",
            text: "1D1B19", secondary: "7A756E"),
                  dark: SodaPalette(id: "cream", name: "奶油汽水", isDark: true,
            background: "171212", card: "261C1C", accent: "F06A60",
            text: "F7EDEA", secondary: "B8A49E")),
        SodaTheme(id: "vinyl", name: "午夜黑胶",
                  light: SodaPalette(id: "vinyl", name: "午夜黑胶", isDark: false,
            background: "F2F2F0", card: "FFFFFF", accent: "D94B43",
            text: "171717", secondary: "6E6E73"),
                  dark: SodaPalette(id: "vinyl", name: "午夜黑胶", isDark: true,
            background: "101113", card: "1E1E20", accent: "F06A60",
            text: "F5F2EE", secondary: "A7A29B")),
        SodaTheme(id: "sea-salt", name: "海盐蓝",
                  light: SodaPalette(id: "sea-salt", name: "海盐蓝", isDark: false,
            background: "ECF4F7", card: "FFFFFF", accent: "0E7FA8",
            text: "16242B", secondary: "637983"),
                  dark: SodaPalette(id: "sea-salt", name: "海盐蓝", isDark: true,
            background: "0B1B23", card: "152A35", accent: "3FB3D9",
            text: "E8F3F7", secondary: "9DB8C2")),
        SodaTheme(id: "sakura", name: "樱花粉",
                  light: SodaPalette(id: "sakura", name: "樱花粉", isDark: false,
            background: "FEF2F4", card: "FFFFFF", accent: "E75480",
            text: "2B1A20", secondary: "8A6B74"),
                  dark: SodaPalette(id: "sakura", name: "樱花粉", isDark: true,
            background: "1E1216", card: "2E1C23", accent: "F2789C",
            text: "FBEDEF", secondary: "C4A3AE")),
        SodaTheme(id: "mint", name: "薄荷绿",
                  light: SodaPalette(id: "mint", name: "薄荷绿", isDark: false,
            background: "EEF8F0", card: "FFFFFF", accent: "12A150",
            text: "17251B", secondary: "64786A"),
                  dark: SodaPalette(id: "mint", name: "薄荷绿", isDark: true,
            background: "0E1B13", card: "1A2B20", accent: "2FC46B",
            text: "EAF6EE", secondary: "A3BCA9")),
        SodaTheme(id: "amber", name: "落日琥珀",
                  light: SodaPalette(id: "amber", name: "落日琥珀", isDark: false,
            background: "FBF1E4", card: "FFFFFF", accent: "D97706",
            text: "33200E", secondary: "8A6D4F"),
                  dark: SodaPalette(id: "amber", name: "落日琥珀", isDark: true,
            background: "181310", card: "2A211A", accent: "F08C1E",
            text: "F7EFE6", secondary: "B3A08E")),
        SodaTheme(id: "pure-white", name: "纯白极简",
                  light: SodaPalette(id: "pure-white", name: "纯白极简", isDark: false,
            background: "FFFFFF", card: "F2F2F4", accent: "111111",
            text: "111111", secondary: "76767C"),
                  dark: SodaPalette(id: "pure-white", name: "纯白极简", isDark: true,
            background: "000000", card: "1C1C1E", accent: "FFFFFF",
            text: "FFFFFF", secondary: "A1A1A6")),
        SodaTheme(id: "deep-sea", name: "深海夜蓝",
                  light: SodaPalette(id: "deep-sea", name: "深海夜蓝", isDark: false,
            background: "EAF2FA", card: "FFFFFF", accent: "0B76B7",
            text: "10233A", secondary: "5F748C"),
                  dark: SodaPalette(id: "deep-sea", name: "深海夜蓝", isDark: true,
            background: "081325", card: "14263E", accent: "35A7E8",
            text: "EDF4FB", secondary: "93A9BF")),
        SodaTheme(id: "milk-tea", name: "奶茶棕",
                  light: SodaPalette(id: "milk-tea", name: "奶茶棕", isDark: false,
            background: "FAF3EB", card: "FFFFFF", accent: "A9713F",
            text: "2E2118", secondary: "8A7663"),
                  dark: SodaPalette(id: "milk-tea", name: "奶茶棕", isDark: true,
            background: "1D150F", card: "2C2016", accent: "D29A5B",
            text: "F6EBDD", secondary: "BFA78D")),
        SodaTheme(id: "lime", name: "青柠汽水",
                  light: SodaPalette(id: "lime", name: "青柠汽水", isDark: false,
            background: "F2F9DC", card: "FFFFFF", accent: "6FA800",
            text: "222B12", secondary: "75825C"),
                  dark: SodaPalette(id: "lime", name: "青柠汽水", isDark: true,
            background: "161D0C", card: "232E15", accent: "A8D93A",
            text: "F0F7DC", secondary: "B3C08F")),
        SodaTheme(id: "coral", name: "珊瑚橙",
                  light: SodaPalette(id: "coral", name: "珊瑚橙", isDark: false,
            background: "FFF2EC", card: "FFFFFF", accent: "F06423",
            text: "2E1B12", secondary: "8F7163"),
                  dark: SodaPalette(id: "coral", name: "珊瑚橙", isDark: true,
            background: "201310", card: "2F1E18", accent: "FF8552",
            text: "FDEEE6", secondary: "C9A894")),
        SodaTheme(id: "graphite-gold", name: "石墨金",
                  light: SodaPalette(id: "graphite-gold", name: "石墨金", isDark: false,
            background: "F4F1EA", card: "FFFFFF", accent: "A87B14",
            text: "24221E", secondary: "767065"),
                  dark: SodaPalette(id: "graphite-gold", name: "石墨金", isDark: true,
            background: "1C1C1E", card: "2A292E", accent: "D9A62E",
            text: "F5F1E8", secondary: "A79E8F")),
    ]

    static func preset(id: String) -> SodaTheme? {
        all.first { $0.id == id }
    }

    /// Every light and dark palette, for contrast checks.
    static var allPalettes: [SodaPalette] {
        all.flatMap { [$0.light, $0.dark] }
    }

    /// Custom theme: the user picks an accent and a background;
    /// card, text and secondary are derived so contrast holds on
    /// either a light or a dark background.
    static func custom(accentHex: String, backgroundHex: String) -> SodaPalette {
        let accent = SodaRGB.parse(accentHex) ?? cream.accentRGB
        let background = SodaRGB.parse(backgroundHex) ?? cream.backgroundRGB
        // Judge light/dark by WCAG luminance at the black/white
        // crossover, and pick the text colour by measured
        // contrast: a mid-tone background used to get near-black
        // text at barely 4:1.
        let dark = background.relativeLuminance < 0.18
        // The warm tinted text where it clears 4.5:1; on a
        // mid-tone background only pure black or white does.
        let tintedText = background.bestForeground == .white
            ? SodaRGB(hex: "F5F2EE") : SodaRGB(hex: "1D1B19")
        let text = tintedText.contrastRatio(with: background) >= 4.5
            ? tintedText : background.bestForeground
        // The card steps away from the background for separation,
        // but only as far as the text still clears 4.5:1 on it:
        // on a mid-tone ground the step shrinks back instead of
        // pushing the card further from the text's reach.
        var cardStep = dark ? 0.10 : 0.045
        var card = background.mixed(with: dark ? .white : .black,
                                    amount: cardStep)
        while text.contrastRatio(with: card) < 4.5, cardStep > 0 {
            cardStep = max(0, cardStep - 0.025)
            card = background.mixed(with: dark ? .white : .black,
                                    amount: cardStep)
        }
        // Secondary text starts halfway to the text colour and
        // moves closer until it clears 4.5:1 on both grounds.
        var secondaryAmount = 0.52
        var secondary = background.mixed(with: text, amount: secondaryAmount)
        while (secondary.contrastRatio(with: background) < 4.5
               || secondary.contrastRatio(with: card) < 4.5),
              secondaryAmount < 1 {
            secondaryAmount += 0.06
            secondary = background.mixed(with: text,
                                         amount: min(secondaryAmount, 1))
        }
        return SodaPalette(
            id: "custom", name: "自定义", isDark: dark,
            backgroundRGB: background,
            cardRGB: card,
            accentRGB: accent,
            textRGB: text,
            secondaryRGB: secondary)
    }
}

// MARK: - Theme store

final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    static let selectionKey = "soda.themeSelection"
    static let appearanceKey = "soda.themeAppearance"
    static let customAccentKey = "soda.themeCustomAccent"
    static let customBackgroundKey = "soda.themeCustomBackground"
    static let systemSelection = "system"
    static let customSelection = "custom"

    private let defaults: UserDefaults

    /// A preset id or "custom". (Older builds also stored
    /// "system" here; that migrates to the cream theme with a
    /// follow-system appearance.)
    @Published var selection: String {
        didSet { defaults.set(selection, forKey: Self.selectionKey) }
    }
    /// "system", "light" or "dark": which palette of the
    /// picked theme is live.
    @Published var appearance: String {
        didSet { defaults.set(appearance, forKey: Self.appearanceKey) }
    }
    @Published var customAccentHex: String {
        didSet { defaults.set(customAccentHex, forKey: Self.customAccentKey) }
    }
    @Published var customBackgroundHex: String {
        didSet {
            defaults.set(customBackgroundHex, forKey: Self.customBackgroundKey)
        }
    }
    /// The device scheme, read from the screen's trait
    /// collection. The window trait collection cannot be used:
    /// a picked theme forces the window light or dark through
    /// preferredColorScheme, so the SwiftUI colour-scheme
    /// environment then reports the forced scheme, not the
    /// system's, and "follow system" got stuck on whichever
    /// scheme the last picked theme had forced. The screen
    /// traits always carry the real system style.
    @Published var systemIsDark =
        UIScreen.main.traitCollection.userInterfaceStyle == .dark

    /// Re-read the real system scheme. Called when the app
    /// becomes active again (the only moments the user can
    /// have changed it: Settings or Control Centre) and when
    /// the selection changes.
    func refreshSystemScheme() {
        let dark =
            UIScreen.main.traitCollection.userInterfaceStyle == .dark
        if systemIsDark != dark {
            systemIsDark = dark
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        // Normalise whatever an older build left behind: an
        // unknown selection (a renamed or removed theme) falls
        // back to following the system instead of fixing the
        // scheme to a palette the settings page cannot show as
        // selected, and unreadable custom hexes fall back to
        // the cream pair. Valid stored values pass through
        // untouched, so existing choices survive the upgrade.
        let storedSelection = defaults.string(forKey: Self.selectionKey)
        let storedAppearance = defaults.string(forKey: Self.appearanceKey)
        if storedSelection == Self.systemSelection
            || storedSelection == nil {
            // Fresh install, or the old follow-system entry:
            // cream theme, scheme follows the device (its dark
            // palette takes over at night, as vinyl used to).
            selection = SodaThemes.cream.id
            appearance = Self.systemSelection
        } else if let storedSelection,
                  storedSelection == Self.customSelection
                    || SodaThemes.preset(id: storedSelection) != nil {
            selection = storedSelection
            if let storedAppearance,
               [Self.systemSelection, "light", "dark"]
                .contains(storedAppearance) {
                appearance = storedAppearance
            } else if storedSelection == Self.customSelection {
                appearance = Self.systemSelection
            } else {
                // A theme picked before themes had both
                // schemes fixed the scheme to its own nature;
                // keep exactly that until the user changes
                // the appearance choice.
                let wasDark = ["vinyl", "amber", "deep-sea",
                               "graphite-gold"].contains(storedSelection)
                appearance = wasDark ? "dark" : "light"
            }
        } else {
            selection = SodaThemes.cream.id
            appearance = Self.systemSelection
        }
        let storedAccent = defaults.string(forKey: Self.customAccentKey)
        customAccentHex = storedAccent.flatMap { SodaRGB.parse($0)?.hex }
            ?? SodaThemes.cream.accentRGB.hex
        let storedBackground = defaults.string(
            forKey: Self.customBackgroundKey)
        customBackgroundHex = storedBackground
            .flatMap { SodaRGB.parse($0)?.hex }
            ?? SodaThemes.cream.backgroundRGB.hex
    }

    /// Whether the dark palette is live right now.
    var effectiveIsDark: Bool {
        switch appearance {
        case "dark": return true
        case "light": return false
        default: return systemIsDark
        }
    }

    var palette: SodaPalette {
        if selection == Self.customSelection {
            return SodaThemes.custom(accentHex: customAccentHex,
                                     backgroundHex: customBackgroundHex)
        }
        let theme = SodaThemes.preset(id: selection)
            ?? SodaThemes.preset(id: SodaThemes.cream.id)!
        return theme.palette(isDark: effectiveIsDark)
    }

    /// Always the palette's own scheme, never nil: returning
    /// preferredColorScheme to nil does not reliably lift a
    /// previously forced scheme, which left the app stuck
    /// light or dark after forcing one scheme and then
    /// choosing "follow system" again. While following the
    /// system the palette already matches the device scheme,
    /// so forcing it changes nothing the user sees except
    /// keeping system controls in step.
    var preferredScheme: ColorScheme {
        palette.isDark ? .dark : .light
    }

    func select(_ theme: SodaTheme) {
        selection = theme.id
    }

    func selectSystem() {
        appearance = Self.systemSelection
    }

    func setAppearance(_ value: String) {
        appearance = value
        refreshSystemScheme()
    }

    func setCustomAccent(_ color: Color) {
        let hex = SodaRGB(color: color).hex
        // The picker can report its current colour back when
        // it appears; that must not silently switch the app
        // off "follow system" (or a picked theme) to custom.
        guard hex != customAccentHex else { return }
        customAccentHex = hex
        selection = Self.customSelection
    }

    func setCustomBackground(_ color: Color) {
        let hex = SodaRGB(color: color).hex
        guard hex != customBackgroundHex else { return }
        customBackgroundHex = hex
        selection = Self.customSelection
    }

    var customAccentColor: Color {
        (SodaRGB.parse(customAccentHex) ?? SodaThemes.cream.accentRGB).color
    }

    var customBackgroundColor: Color {
        (SodaRGB.parse(customBackgroundHex)
            ?? SodaThemes.cream.backgroundRGB).color
    }
}

// MARK: - Themed surfaces

/// Page background: the theme's fixed colour with a faint accent
/// wash at the top. No cover-derived colour anywhere.
struct ThemeBackground: View {
    @ObservedObject private var store = ThemeStore.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    var body: some View {
        let palette = store.palette
        ZStack {
            palette.background
            LinearGradient(
                stops: [
                    .init(color: palette.accent.opacity(
                        palette.isDark ? 0.10 : 0.07), location: 0),
                    .init(color: palette.accent.opacity(0), location: 0.45),
                ],
                startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .animation(SodaMotion.animation(reduceMotion: reduceMotion,
                                        kind: .theme),
                   value: "\(palette.id)-\(palette.isDark)")
        .accessibilityHidden(true)
    }
}

private struct ThemeBackgroundModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background { ThemeBackground() }
            .scrollContentBackground(.hidden)
    }
}

extension View {
    func themeBackground() -> some View {
        modifier(ThemeBackgroundModifier())
    }
}

/// Form rows sit on the theme card colour so settings and storage
/// cards match every other surface.
struct ThemeCardBackground: View {
    @ObservedObject private var store = ThemeStore.shared
    var body: some View {
        store.palette.card
            .accessibilityHidden(true)
    }
}

extension View {
    func themeCardRow() -> some View {
        listRowBackground(ThemeCardBackground())
            .listRowSeparatorTint(Color.primary.opacity(0.08))
    }
}

/// Deepened theme gradient for surfaces that keep white controls
/// (player, car mode, report hero).
struct ThemeBackdrop: View {
    @ObservedObject private var store = ThemeStore.shared
    var body: some View {
        let palette = store.palette
        LinearGradient(colors: [palette.playerTop, palette.playerBottom],
                       startPoint: .topLeading, endPoint: .bottomTrailing)
            .accessibilityHidden(true)
    }
}

/// The current palette, carried in the environment so every
/// view that paints with theme colours re-renders the moment
/// the palette changes. Reading the shared store's palette
/// through the sodaColour globals alone was not enough: a
/// view that neither observes the store nor reads the
/// environment keeps its old body, so switching between two
/// light themes (no scheme change to wake anything up)
/// recoloured only part of the app.
private struct SodaPaletteKey: EnvironmentKey {
    static let defaultValue = SodaThemes.cream
}

extension EnvironmentValues {
    var sodaPalette: SodaPalette {
        get { self[SodaPaletteKey.self] }
        set { self[SodaPaletteKey.self] = newValue }
    }
}

/// Root wrapper: applies the theme's scheme, tint and text colour
/// to the whole app and keeps the store told about the system
/// scheme while following it.
struct ThemedRoot<Content: View>: View {
    @ObservedObject private var store = ThemeStore.shared
    @Environment(\.scenePhase) private var scenePhase
    @ViewBuilder var content: () -> Content
    var body: some View {
        content()
            .environment(\.sodaPalette, store.palette)
            .tint(store.palette.accent)
            .foregroundStyle(store.palette.text)
            .preferredColorScheme(store.preferredScheme)
            .onAppear { store.refreshSystemScheme() }
            .onChange(of: store.selection) { _ in
                store.refreshSystemScheme()
            }
            .onChange(of: store.appearance) { _ in
                store.refreshSystemScheme()
            }
            .onChange(of: scenePhase) { phase in
                guard phase == .active else { return }
                store.refreshSystemScheme()
                // The screen traits can settle a beat after the
                // app becomes active when the scheme was flipped
                // in Control Centre; check once more.
                Task {
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    store.refreshSystemScheme()
                }
            }
    }
}
