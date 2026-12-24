part of 'main.dart';

// ---------------------------------------------------------------------------
// Theme system: 12 built-in themes, each with a light and a
// dark palette, plus a custom accent/background pair. The
// appearance choice (follow system / light / dark) picks which
// palette of the chosen theme is live, so every theme has a
// dark mode. No cover-driven background wash. Page backgrounds,
// cards, the mini player, navigation and accents all read from
// SodaPalette.
// ---------------------------------------------------------------------------

class SodaThemeSpec {
  const SodaThemeSpec({
    required this.id,
    required this.name,
    required this.brightness,
    required this.background,
    required this.card,
    required this.accent,
    required this.text,
    required this.secondary,
  });

  final String id;
  final String name;
  final Brightness brightness;
  final Color background;
  final Color card;
  final Color accent;
  final Color text;
  final Color secondary;

  bool get dark => brightness == Brightness.dark;

  /// Mini-player / selected-row tint: the accent washed into the
  /// background, same derivation as the iOS palette.
  Color get mini => Color.lerp(accent, background, dark ? 0.72 : 0.86)!;
}

const sodaCustomThemeId = 'custom';
const sodaSystemThemeId = 'system';

/// One theme in both schemes; the specs share the theme id
/// and name, brightness says which scheme each is for.
class SodaTheme {
  const SodaTheme({
    required this.id,
    required this.name,
    required this.light,
    required this.dark,
  });

  final String id;
  final String name;
  final SodaThemeSpec light;
  final SodaThemeSpec dark;

  SodaThemeSpec spec({required bool darkMode}) => darkMode ? dark : light;
}

/// Colour values identical to the iOS build's palette table;
/// change both together.
const sodaThemes = <SodaTheme>[
  SodaTheme(
    id: 'cream',
    name: '奶油汽水',
    light:
    SodaThemeSpec(
      id: 'cream',
      name: '奶油汽水',
      brightness: Brightness.light,
      background: Color(0xFFF6F5F1),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFD94B43),
      text: Color(0xFF1D1B19),
      secondary: Color(0xFF7A756E),
    ),
    dark:
    SodaThemeSpec(
      id: 'cream',
      name: '奶油汽水',
      brightness: Brightness.dark,
      background: Color(0xFF171212),
      card: Color(0xFF261C1C),
      accent: Color(0xFFF06A60),
      text: Color(0xFFF7EDEA),
      secondary: Color(0xFFB8A49E),
    ),
  ),
  SodaTheme(
    id: 'vinyl',
    name: '午夜黑胶',
    light:
    SodaThemeSpec(
      id: 'vinyl',
      name: '午夜黑胶',
      brightness: Brightness.light,
      background: Color(0xFFF2F2F0),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFD94B43),
      text: Color(0xFF171717),
      secondary: Color(0xFF6E6E73),
    ),
    dark:
    SodaThemeSpec(
      id: 'vinyl',
      name: '午夜黑胶',
      brightness: Brightness.dark,
      background: Color(0xFF101113),
      card: Color(0xFF1E1E20),
      accent: Color(0xFFF06A60),
      text: Color(0xFFF5F2EE),
      secondary: Color(0xFFA7A29B),
    ),
  ),
  SodaTheme(
    id: 'sea-salt',
    name: '海盐蓝',
    light:
    SodaThemeSpec(
      id: 'sea-salt',
      name: '海盐蓝',
      brightness: Brightness.light,
      background: Color(0xFFECF4F7),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFF0E7FA8),
      text: Color(0xFF16242B),
      secondary: Color(0xFF637983),
    ),
    dark:
    SodaThemeSpec(
      id: 'sea-salt',
      name: '海盐蓝',
      brightness: Brightness.dark,
      background: Color(0xFF0B1B23),
      card: Color(0xFF152A35),
      accent: Color(0xFF3FB3D9),
      text: Color(0xFFE8F3F7),
      secondary: Color(0xFF9DB8C2),
    ),
  ),
  SodaTheme(
    id: 'sakura',
    name: '樱花粉',
    light:
    SodaThemeSpec(
      id: 'sakura',
      name: '樱花粉',
      brightness: Brightness.light,
      background: Color(0xFFFEF2F4),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFE75480),
      text: Color(0xFF2B1A20),
      secondary: Color(0xFF8A6B74),
    ),
    dark:
    SodaThemeSpec(
      id: 'sakura',
      name: '樱花粉',
      brightness: Brightness.dark,
      background: Color(0xFF1E1216),
      card: Color(0xFF2E1C23),
      accent: Color(0xFFF2789C),
      text: Color(0xFFFBEDEF),
      secondary: Color(0xFFC4A3AE),
    ),
  ),
  SodaTheme(
    id: 'mint',
    name: '薄荷绿',
    light:
    SodaThemeSpec(
      id: 'mint',
      name: '薄荷绿',
      brightness: Brightness.light,
      background: Color(0xFFEEF8F0),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFF12A150),
      text: Color(0xFF17251B),
      secondary: Color(0xFF64786A),
    ),
    dark:
    SodaThemeSpec(
      id: 'mint',
      name: '薄荷绿',
      brightness: Brightness.dark,
      background: Color(0xFF0E1B13),
      card: Color(0xFF1A2B20),
      accent: Color(0xFF2FC46B),
      text: Color(0xFFEAF6EE),
      secondary: Color(0xFFA3BCA9),
    ),
  ),
  SodaTheme(
    id: 'amber',
    name: '落日琥珀',
    light:
    SodaThemeSpec(
      id: 'amber',
      name: '落日琥珀',
      brightness: Brightness.light,
      background: Color(0xFFFBF1E4),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFD97706),
      text: Color(0xFF33200E),
      secondary: Color(0xFF8A6D4F),
    ),
    dark:
    SodaThemeSpec(
      id: 'amber',
      name: '落日琥珀',
      brightness: Brightness.dark,
      background: Color(0xFF181310),
      card: Color(0xFF2A211A),
      accent: Color(0xFFF08C1E),
      text: Color(0xFFF7EFE6),
      secondary: Color(0xFFB3A08E),
    ),
  ),
  SodaTheme(
    id: 'pure-white',
    name: '纯白极简',
    light:
    SodaThemeSpec(
      id: 'pure-white',
      name: '纯白极简',
      brightness: Brightness.light,
      background: Color(0xFFFFFFFF),
      card: Color(0xFFF2F2F4),
      accent: Color(0xFF111111),
      text: Color(0xFF111111),
      secondary: Color(0xFF76767C),
    ),
    dark:
    SodaThemeSpec(
      id: 'pure-white',
      name: '纯白极简',
      brightness: Brightness.dark,
      background: Color(0xFF000000),
      card: Color(0xFF1C1C1E),
      accent: Color(0xFFFFFFFF),
      text: Color(0xFFFFFFFF),
      secondary: Color(0xFFA1A1A6),
    ),
  ),
  SodaTheme(
    id: 'deep-sea',
    name: '深海夜蓝',
    light:
    SodaThemeSpec(
      id: 'deep-sea',
      name: '深海夜蓝',
      brightness: Brightness.light,
      background: Color(0xFFEAF2FA),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFF0B76B7),
      text: Color(0xFF10233A),
      secondary: Color(0xFF5F748C),
    ),
    dark:
    SodaThemeSpec(
      id: 'deep-sea',
      name: '深海夜蓝',
      brightness: Brightness.dark,
      background: Color(0xFF081325),
      card: Color(0xFF14263E),
      accent: Color(0xFF35A7E8),
      text: Color(0xFFEDF4FB),
      secondary: Color(0xFF93A9BF),
    ),
  ),
  SodaTheme(
    id: 'milk-tea',
    name: '奶茶棕',
    light:
    SodaThemeSpec(
      id: 'milk-tea',
      name: '奶茶棕',
      brightness: Brightness.light,
      background: Color(0xFFFAF3EB),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFA9713F),
      text: Color(0xFF2E2118),
      secondary: Color(0xFF8A7663),
    ),
    dark:
    SodaThemeSpec(
      id: 'milk-tea',
      name: '奶茶棕',
      brightness: Brightness.dark,
      background: Color(0xFF1D150F),
      card: Color(0xFF2C2016),
      accent: Color(0xFFD29A5B),
      text: Color(0xFFF6EBDD),
      secondary: Color(0xFFBFA78D),
    ),
  ),
  SodaTheme(
    id: 'lime',
    name: '青柠汽水',
    light:
    SodaThemeSpec(
      id: 'lime',
      name: '青柠汽水',
      brightness: Brightness.light,
      background: Color(0xFFF2F9DC),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFF6FA800),
      text: Color(0xFF222B12),
      secondary: Color(0xFF75825C),
    ),
    dark:
    SodaThemeSpec(
      id: 'lime',
      name: '青柠汽水',
      brightness: Brightness.dark,
      background: Color(0xFF161D0C),
      card: Color(0xFF232E15),
      accent: Color(0xFFA8D93A),
      text: Color(0xFFF0F7DC),
      secondary: Color(0xFFB3C08F),
    ),
  ),
  SodaTheme(
    id: 'coral',
    name: '珊瑚橙',
    light:
    SodaThemeSpec(
      id: 'coral',
      name: '珊瑚橙',
      brightness: Brightness.light,
      background: Color(0xFFFFF2EC),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFF06423),
      text: Color(0xFF2E1B12),
      secondary: Color(0xFF8F7163),
    ),
    dark:
    SodaThemeSpec(
      id: 'coral',
      name: '珊瑚橙',
      brightness: Brightness.dark,
      background: Color(0xFF201310),
      card: Color(0xFF2F1E18),
      accent: Color(0xFFFF8552),
      text: Color(0xFFFDEEE6),
      secondary: Color(0xFFC9A894),
    ),
  ),
  SodaTheme(
    id: 'graphite-gold',
    name: '石墨金',
    light:
    SodaThemeSpec(
      id: 'graphite-gold',
      name: '石墨金',
      brightness: Brightness.light,
      background: Color(0xFFF4F1EA),
      card: Color(0xFFFFFFFF),
      accent: Color(0xFFA87B14),
      text: Color(0xFF24221E),
      secondary: Color(0xFF767065),
    ),
    dark:
    SodaThemeSpec(
      id: 'graphite-gold',
      name: '石墨金',
      brightness: Brightness.dark,
      background: Color(0xFF1C1C1E),
      card: Color(0xFF2A292E),
      accent: Color(0xFFD9A62E),
      text: Color(0xFFF5F1E8),
      secondary: Color(0xFFA79E8F),
    ),
  ),
];

SodaTheme sodaThemeEntryById(String? id) => sodaThemes.firstWhere(
      (t) => t.id == id,
      orElse: () => sodaThemes.first,
    );

/// The palette of theme [id] for the requested scheme.
SodaThemeSpec sodaThemeById(String? id, {bool dark = false}) =>
    sodaThemeEntryById(id).spec(darkMode: dark);

/// Plain weighted luminance, the same measure the iOS custom
/// theme uses to decide light vs dark.
double sodaLuminance(Color color) =>
    0.2126 * color.r + 0.7152 * color.g + 0.0722 * color.b;

/// Builds a full spec from the user's two picked colours. Card,
/// text and secondary are derived so contrast holds on either a
/// light or a dark background, with the same formulas as iOS.
SodaThemeSpec sodaCustomSpec(Color accent, Color background,
    {bool? darkMode}) {
  if (darkMode != null) {
    final hsl = HSLColor.fromColor(background);
    background = hsl
        .withLightness(darkMode ? 0.09 : 0.96)
        .withSaturation((hsl.saturation * 0.6).clamp(0.0, 1.0))
        .toColor();
  }
  final dark = darkMode ?? sodaLuminance(background) < 0.45;
  final text = dark ? const Color(0xFFF5F2EE) : const Color(0xFF1D1B19);
  return SodaThemeSpec(
    id: sodaCustomThemeId,
    name: '自定义',
    brightness: dark ? Brightness.dark : Brightness.light,
    background: background,
    card: Color.lerp(
        background, dark ? Colors.white : Colors.black, dark ? 0.10 : 0.045)!,
    accent: accent,
    text: text,
    secondary: Color.lerp(background, text, 0.52)!,
  );
}

/// The active theme, exposed through ThemeData so every page, the
/// player, lyrics, mini bar and navigation share one palette.
class SodaPalette extends ThemeExtension<SodaPalette> {
  const SodaPalette(this.spec);

  final SodaThemeSpec spec;

  Color get accent => spec.accent;
  Color get background => spec.background;
  Color get card => spec.card;
  Color get mini => spec.mini;
  Color get text => spec.text;
  Color get secondary => spec.secondary;
  bool get dark => spec.dark;

  Color get accentLight => Color.lerp(spec.accent, Colors.white, 0.28)!;
  Color get accentDeep => Color.lerp(spec.accent, Colors.black, 0.22)!;

  /// Pale accent wash for selected rows and chips.
  Color get accentSoft => spec.mini;

  Color get separator =>
      Color.lerp(spec.background, spec.text, dark ? 0.16 : 0.10)!;

  /// Desaturated accent for switches and sliders.
  Color get accentMuted {
    final hsl = HSLColor.fromColor(spec.accent);
    return hsl
        .withSaturation((hsl.saturation * 0.55).clamp(0.0, 1.0).toDouble())
        .withLightness((hsl.lightness + 0.07).clamp(0.0, 1.0).toDouble())
        .toColor();
  }

  LinearGradient get accentGradient => LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [accentLight, spec.accent, accentDeep],
      );

  @override
  SodaPalette copyWith({SodaThemeSpec? spec}) => SodaPalette(spec ?? this.spec);

  @override
  SodaPalette lerp(ThemeExtension<SodaPalette>? other, double t) {
    if (other is! SodaPalette) return this;
    Color mix(Color a, Color b) => Color.lerp(a, b, t)!;
    return SodaPalette(SodaThemeSpec(
      id: t < 0.5 ? spec.id : other.spec.id,
      name: t < 0.5 ? spec.name : other.spec.name,
      brightness: t < 0.5 ? spec.brightness : other.spec.brightness,
      background: mix(spec.background, other.spec.background),
      card: mix(spec.card, other.spec.card),
      accent: mix(spec.accent, other.spec.accent),
      text: mix(spec.text, other.spec.text),
      secondary: mix(spec.secondary, other.spec.secondary),
    ));
  }
}

extension SodaPaletteContext on BuildContext {
  SodaPalette get sodaPalette =>
      Theme.of(this).extension<SodaPalette>() ?? SodaPalette(sodaThemes.first.light);

  Color get sodaAccent => sodaPalette.accent;
  Color get sodaAccentLight => sodaPalette.accentLight;
  Color get sodaAccentDeep => sodaPalette.accentDeep;
  Color get sodaAccentSoft => sodaPalette.accentSoft;
  Color get sodaAccentMuted => sodaPalette.accentMuted;
  LinearGradient get sodaAccentGradient => sodaPalette.accentGradient;
}

/// Fixed theme background for every page. The background never
/// follows the playing cover.
class SodaBackground extends StatelessWidget {
  const SodaBackground({super.key, required this.child});
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final palette = context.sodaPalette;
    // A whisper of the theme accent at the top of the page,
    // settling into the plain background: depth without a
    // wallpaper, and it only ever follows the chosen theme.
    // Material (not ColoredBox) so ListTiles keep their ink
    // splashes.
    return Material(
      color: palette.background,
      child: DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [
              Color.lerp(palette.background, palette.accent,
                  palette.dark ? 0.10 : 0.07)!,
              palette.background,
              Color.lerp(palette.background, palette.text,
                  palette.dark ? 0.05 : 0.025)!,
            ],
            stops: const [0, 0.42, 1],
          ),
        ),
        child: child,
      ),
    );
  }
}

// ------------------------- settings: theme grid ----------------------------

class SodaThemeGrid extends StatelessWidget {
  const SodaThemeGrid({super.key, required this.store});
  final Store store;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Text('主题', style: TextStyle(fontSize: 17)),
            const Spacer(),
            Text(
              store.themeSpec.name,
              style: TextStyle(fontSize: 17, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SegmentedButton<String>(
          segments: const [
            ButtonSegment(value: sodaSystemThemeId, label: Text('跟随系统')),
            ButtonSegment(value: 'light', label: Text('浅色')),
            ButtonSegment(value: 'dark', label: Text('深色')),
          ],
          selected: {store.appearance},
          onSelectionChanged: (s) => store.setAppearance(s.first),
        ),
        const SizedBox(height: 10),
        GridView.count(
          crossAxisCount: 3,
          shrinkWrap: true,
          physics: const NeverScrollableScrollPhysics(),
          mainAxisSpacing: 10,
          crossAxisSpacing: 10,
          // Tiles grow taller with the system font size so the
          // theme name never clips at large text scales.
          childAspectRatio:
              0.92 / MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.8),
          children: [
            for (final theme in sodaThemes)
              _ThemeTile(
                spec: theme.spec(darkMode: store.effectiveDark),
                selected: store.themeId == theme.id,
                onTap: () => store.setTheme(theme.id),
              ),
            _CustomThemeTile(
              spec: store.customSpec,
              selected: store.themeId == sodaCustomThemeId,
              onTap: () => Navigator.of(context).push(
                MaterialPageRoute(
                  builder: (_) => CustomThemePage(store: store),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '每个主题都有浅色和深色两套；跟随系统时随设备明暗切换，也可以固定浅色或深色。自定义颜色选好立刻生效。',
          style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
        ),
      ],
    );
  }
}

class _ThemeTile extends StatelessWidget {
  const _ThemeTile({
    required this.spec,
    required this.selected,
    required this.onTap,
  });
  final SodaThemeSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onBg = spec.text;
    return Semantics(
      button: true,
      selected: selected,
      label: spec.name,
      child: InkWell(
        borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: spec.background,
            borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
            border: Border.all(
              color: selected ? spec.accent : onBg.withValues(alpha: 0.10),
              width: selected ? 2 : 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 34,
                decoration: BoxDecoration(
                  color: spec.card,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const SizedBox(width: 8),
                    Container(
                      width: 18,
                      height: 18,
                      decoration: BoxDecoration(
                        color: spec.accent,
                        shape: BoxShape.circle,
                      ),
                      child: const Icon(
                        CupertinoIcons.play_fill,
                        size: 9,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Container(
                        height: 6,
                        decoration: BoxDecoration(
                          color: onBg.withValues(alpha: 0.35),
                          borderRadius: BorderRadius.circular(3),
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                  ],
                ),
              ),
              const SizedBox(height: 6),
              Container(
                height: 12,
                decoration: BoxDecoration(
                  color: spec.mini,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      spec.name,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: onBg,
                      ),
                    ),
                  ),
                  if (selected)
                    Icon(CupertinoIcons.checkmark_circle_fill,
                        size: 16, color: spec.accent),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CustomThemeTile extends StatelessWidget {
  const _CustomThemeTile({
    required this.spec,
    required this.selected,
    required this.onTap,
  });
  final SodaThemeSpec spec;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final onBg = spec.text;
    return Semantics(
      button: true,
      selected: selected,
      label: '自定义主题',
      child: InkWell(
        borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: spec.background,
            borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
            border: Border.all(
              color: selected ? spec.accent : onBg.withValues(alpha: 0.10),
              width: selected ? 2 : 0.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 34,
                decoration: BoxDecoration(
                  gradient: const LinearGradient(
                    colors: [
                      Color(0xFFD94B43),
                      Color(0xFFF06423),
                      Color(0xFF6FA800),
                      Color(0xFF0E7FA8),
                      Color(0xFF7B61C9),
                    ],
                  ),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: const Center(
                  child: Icon(CupertinoIcons.paintbrush_fill,
                      size: 16, color: Colors.white),
                ),
              ),
              const SizedBox(height: 6),
              Container(
                height: 12,
                decoration: BoxDecoration(
                  color: spec.mini,
                  borderRadius: BorderRadius.circular(6),
                ),
              ),
              const Spacer(),
              Row(
                children: [
                  Expanded(
                    child: Text(
                      '自定义',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight:
                            selected ? FontWeight.w700 : FontWeight.w500,
                        color: onBg,
                      ),
                    ),
                  ),
                  Icon(CupertinoIcons.chevron_right,
                      size: 13, color: onBg.withValues(alpha: 0.6)),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ------------------------ settings: custom colours -------------------------

const _customSwatches = <Color>[
  Color(0xFFD94B43),
  Color(0xFFF06A60),
  Color(0xFFF06423),
  Color(0xFFF08C1E),
  Color(0xFFD9A62E),
  Color(0xFF6FA800),
  Color(0xFF12A150),
  Color(0xFF0E7FA8),
  Color(0xFF35A7E8),
  Color(0xFF3B6FD4),
  Color(0xFF7B61C9),
  Color(0xFFE75480),
  Color(0xFFA9713F),
  Color(0xFF1C1C1E),
  Color(0xFF5A5A5E),
  Color(0xFFFFFFFF),
  Color(0xFFF6F5F1),
  Color(0xFFECF4F7),
  Color(0xFFFEF2F4),
  Color(0xFFEEF8F0),
  Color(0xFFFFF2EC),
  Color(0xFF101113),
  Color(0xFF081325),
  Color(0xFF181310),
];

String _hexOf(Color color) =>
    '#${color.toARGB32().toRadixString(16).padLeft(8, '0').substring(2).toUpperCase()}';

class CustomThemePage extends StatefulWidget {
  const CustomThemePage({super.key, required this.store});
  final Store store;

  @override
  State<CustomThemePage> createState() => _CustomThemePageState();
}

class _CustomThemePageState extends State<CustomThemePage> {
  // 0 = accent, 1 = background.
  int _target = 0;
  late Color _accent;
  late Color _background;

  @override
  void initState() {
    super.initState();
    final spec = widget.store.themeSpec;
    _accent = spec.accent;
    _background = spec.background;
  }

  Color get _current => _target == 0 ? _accent : _background;

  void _apply({bool persist = false}) {
    widget.store.setCustomColors(_accent, _background, persist: persist);
  }

  void _setCurrent(Color color, {bool persist = false}) {
    setState(() {
      if (_target == 0) {
        _accent = color;
      } else {
        _background = color;
      }
    });
    _apply(persist: persist);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hsv = HSVColor.fromColor(_current);
    Widget sliderRow(
      String label,
      double value,
      double max,
      ValueChanged<double> onChanged,
    ) {
      return Row(
        children: [
          SizedBox(
            width: 28,
            child: Text(label,
                style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant)),
          ),
          Expanded(
            child: Slider(
              value: value.clamp(0.0, max).toDouble(),
              max: max,
              onChanged: onChanged,
              onChangeEnd: (_) => _apply(persist: true),
            ),
          ),
          SizedBox(
            width: 44,
            child: Text(
              max > 1 ? '${value.round()}°' : '${(value * 100).round()}%',
              textAlign: TextAlign.end,
              style: TextStyle(fontSize: 13, color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      );
    }

    return Scaffold(
      // No top bar title: only the back icon floats.
      appBar: AppBar(
        backgroundColor: Colors.transparent,
        elevation: 0,
        scrolledUnderElevation: 0,
      ),
      body: SodaBackground(
        child: SafeArea(
          child: AdaptiveContent(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(
                  SodaLayout.inset, 8, SodaLayout.inset, 32),
              children: [
                // Live preview in the colours being picked.
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: _background,
                    borderRadius: BorderRadius.circular(SodaLayout.cardRadius),
                    border: Border.all(
                      color: scheme.onSurface.withValues(alpha: 0.08),
                      width: 0.5,
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'SODA',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.2,
                          color: _accent,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        '漫游',
                        style: TextStyle(
                          fontSize: 28,
                          fontWeight: FontWeight.w800,
                          color: sodaLuminance(_background) < 0.45
                              ? Colors.white
                              : const Color(0xFF191A1C),
                        ),
                      ),
                      const SizedBox(height: 12),
                      Container(
                        height: 40,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(
                          color: Color.lerp(_background, _accent, 0.16),
                          borderRadius: BorderRadius.circular(999),
                        ),
                        child: Row(
                          children: [
                            Container(
                              width: 24,
                              height: 24,
                              decoration: BoxDecoration(
                                color: _accent,
                                shape: BoxShape.circle,
                              ),
                              child: const Icon(CupertinoIcons.play_fill,
                                  size: 11, color: Colors.white),
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Container(
                                height: 7,
                                decoration: BoxDecoration(
                                  color: (sodaLuminance(_background) < 0.45
                                          ? Colors.white
                                          : const Color(0xFF191A1C))
                                      .withValues(alpha: 0.35),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 20),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 0, label: Text('强调色')),
                    ButtonSegment(value: 1, label: Text('背景色')),
                  ],
                  selected: {_target},
                  onSelectionChanged: (s) => setState(() => _target = s.first),
                ),
                const SizedBox(height: 16),
                Row(
                  children: [
                    Container(
                      width: 44,
                      height: 44,
                      decoration: BoxDecoration(
                        color: _current,
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: scheme.onSurface.withValues(alpha: 0.12),
                          width: 0.5,
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Text(_hexOf(_current),
                        style: const TextStyle(
                            fontSize: 17, fontWeight: FontWeight.w600)),
                  ],
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 10,
                  runSpacing: 10,
                  children: [
                    for (final color in _customSwatches)
                      InkWell(
                        borderRadius: BorderRadius.circular(999),
                        onTap: () => _setCurrent(color, persist: true),
                        child: Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            color: color,
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: _current.toARGB32() == color.toARGB32()
                                  ? scheme.onSurface
                                  : scheme.onSurface.withValues(alpha: 0.12),
                              width: _current.toARGB32() == color.toARGB32()
                                  ? 2
                                  : 0.5,
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
                const SizedBox(height: 20),
                sliderRow('色相', hsv.hue, 360, (v) {
                  _setCurrent(hsv.withHue(v).toColor());
                }),
                sliderRow('饱和', hsv.saturation, 1, (v) {
                  _setCurrent(hsv.withSaturation(v).toColor());
                }),
                sliderRow('明度', hsv.value, 1, (v) {
                  _setCurrent(hsv.withValue(v).toColor());
                }),
                const SizedBox(height: 8),
                Text(
                  '选好立刻生效，关掉应用也会记住。背景偏深时自动用浅色文字，偏浅时用深色文字。',
                  style:
                      TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
