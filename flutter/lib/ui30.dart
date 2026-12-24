part of 'main.dart';

// ---------------------------------------------------------------------------
// Soda UI 3.0 design layer (Android + Windows).
//
// One token set shared with the iOS build: the same accent, radii, spacing
// scale and type ramp, plus the interaction layer each platform needs —
// press/hover/focus feedback, reduced-motion aware animation, a side
// navigation + queue panel on wide windows, and deep layered surfaces
// instead of flat cards. Nothing here touches persistence, the playback
// engine or line configuration; it is presentation only.
// ---------------------------------------------------------------------------

/// Window classes. Phones stay compact; desktop windows step up to a side
/// navigation and, when there is room, a permanent queue panel.
enum SodaShellLayout { compact, medium, expanded, wide }

abstract final class SodaBreakpoints {
  static const medium = 600.0;
  static const expanded = 1024.0;
  static const wide = 1280.0;

  static SodaShellLayout layoutFor(double width) {
    if (width >= wide) return SodaShellLayout.wide;
    if (width >= expanded) return SodaShellLayout.expanded;
    if (width >= medium) return SodaShellLayout.medium;
    return SodaShellLayout.compact;
  }

  /// Reading column cap per window class. Compact keeps the iOS 680 cap;
  /// wider windows earn a broader column instead of a phone strip.
  static double contentMaxWidth(SodaShellLayout layout) => switch (layout) {
        SodaShellLayout.compact => SodaLayout.contentMaxWidth,
        SodaShellLayout.medium => 760,
        SodaShellLayout.expanded => 920,
        SodaShellLayout.wide => 1040,
      };

  static const sideNavWidth = 232.0;
  static const queuePanelWidth = 320.0;

  /// Side navigation replaces the bottom capsule from expanded up.
  static bool usesSideNav(SodaShellLayout layout) =>
      layout == SodaShellLayout.expanded || layout == SodaShellLayout.wide;
}

/// Motion tokens. Every duration collapses to zero when the system asks
/// for reduced motion, so animation never fights accessibility settings.
abstract final class SodaMotion {
  static const press = Duration(milliseconds: 120);
  static const fast = Duration(milliseconds: 180);
  static const standard = Duration(milliseconds: 280);
  static const slow = Duration(milliseconds: 450);
  static const page = Duration(milliseconds: 380);

  static const enter = Curves.easeOutCubic;
  static const exit = Curves.easeInCubic;
  static const emphasized = Curves.easeOutQuart;

  static bool reduced(BuildContext context) =>
      MediaQuery.of(context).disableAnimations;

  static Duration of(BuildContext context, Duration base) =>
      reduced(context) ? Duration.zero : base;
}

/// Type ramp shared with iOS: large title, title, body, footnote, caption.
abstract final class SodaType {
  static TextStyle largeTitle(Color color) => TextStyle(
        fontSize: 34,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.8,
        height: 1.12,
        color: color,
      );

  static TextStyle title(Color color) => TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        height: 1.2,
        color: color,
      );

  static TextStyle headline(Color color) => TextStyle(
        fontSize: 17,
        fontWeight: FontWeight.w600,
        letterSpacing: -0.2,
        height: 1.3,
        color: color,
      );

  static TextStyle body(Color color) => TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w400,
        height: 1.4,
        color: color,
      );

  static TextStyle footnote(Color color) => TextStyle(
        fontSize: 13,
        fontWeight: FontWeight.w400,
        height: 1.35,
        color: color,
      );

  static TextStyle caption(Color color) => TextStyle(
        fontSize: 11,
        fontWeight: FontWeight.w500,
        height: 1.3,
        color: color,
      );

  static TextStyle eyebrow(Color color) => TextStyle(
        fontSize: 12,
        fontWeight: FontWeight.w700,
        letterSpacing: 1.6,
        color: color,
      );
}

/// Layered "deep glass" surface: gradient fill, top highlight hairline,
/// soft shadow. Blur is opt-in — most surfaces skip the backdrop
/// filter entirely, which keeps long lists cheap to scroll.
class SodaSurface extends StatefulWidget {
  const SodaSurface({
    super.key,
    required this.child,
    this.radius = SodaLayout.cardRadius,
    this.padding,
    this.blur = false,
    this.hoverLift = false,
    this.accented = false,
  });

  final Widget child;
  final double radius;
  final EdgeInsetsGeometry? padding;

  /// Real backdrop blur. Reserve for floating chrome (nav, mini player).
  final bool blur;

  /// Desktop affordance: the surface lifts a touch under the mouse.
  final bool hoverLift;

  /// Pale accent wash, for the currently playing / selected surface.
  final bool accented;

  @override
  State<SodaSurface> createState() => _SodaSurfaceState();
}

class _SodaSurfaceState extends State<SodaSurface> {
  bool _hovering = false;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final lift = widget.hoverLift && _hovering;
    final radius = BorderRadius.circular(widget.radius);
    // One animated container carries fill, border, shadow and
    // the hover lift together, so a state change (hover,
    // accented on/off, theme switch) eases as a single surface
    // instead of the shadow snapping while the card glides.
    Widget surface = AnimatedContainer(
      duration: SodaMotion.of(context, SodaMotion.fast),
      curve: SodaMotion.enter,
      transform: Matrix4.translationValues(0, lift ? -2 : 0, 0),
      padding: widget.padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: widget.accented
              ? [
                  context.sodaAccent.withValues(alpha: dark ? 0.24 : 0.14),
                  context.sodaAccent.withValues(alpha: dark ? 0.11 : 0.05),
                ]
              : dark
                  ? [
                      Colors.white.withValues(alpha: 0.11),
                      Colors.white.withValues(alpha: 0.045),
                    ]
                  : [
                      Colors.white.withValues(alpha: 0.82),
                      Colors.white.withValues(alpha: 0.50),
                    ],
        ),
        border: Border.all(
          color: widget.accented
              ? context.sodaAccent.withValues(alpha: 0.24)
              : dark
                  ? Colors.white.withValues(alpha: 0.13)
                  : Colors.black.withValues(alpha: 0.065),
          width: 0.5,
        ),
        // Two shadows: a tight contact shadow that grounds the
        // card and a wide ambient one that lifts it off the
        // page. Hover deepens both, matching the 2pt rise.
        // Blurred chrome carries its shadow outside the clip
        // below instead, or the clip would cut it off.
        boxShadow: widget.blur
            ? null
            : [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.28 : 0.06),
                  blurRadius: lift ? 10 : 6,
                  offset: Offset(0, lift ? 4 : 2),
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.34 : 0.09),
                  blurRadius: lift ? 30 : 20,
                  offset: Offset(0, lift ? 14 : 8),
                ),
              ],
      ),
      child: widget.child,
    );
    if (widget.blur) {
      surface = Container(
        decoration: BoxDecoration(
          borderRadius: radius,
          boxShadow: widget.radius > 0
              ? [
                  BoxShadow(
                    color:
                        Colors.black.withValues(alpha: dark ? 0.30 : 0.08),
                    blurRadius: 24,
                    offset: const Offset(0, 10),
                  ),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: radius,
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 24, sigmaY: 24),
            child: surface,
          ),
        ),
      );
    }
    if (widget.hoverLift) {
      surface = MouseRegion(
        onEnter: (_) => setState(() => _hovering = true),
        onExit: (_) => setState(() => _hovering = false),
        child: surface,
      );
    }
    // Isolate repaints: hovering one card must not repaint the page.
    return RepaintBoundary(child: surface);
  }
}

/// Pressable wrapper with the full feedback set: scale-down on touch,
/// hover wash + pointer cursor for the mouse, a visible focus ring and
/// Enter/Space activation for the keyboard, button semantics for
/// screen readers. Reduced motion removes the scale, keeps the rest.
class SodaPressable extends StatefulWidget {
  const SodaPressable({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.radius = 14,
    this.semanticLabel,
    this.selected = false,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double radius;
  final String? semanticLabel;
  final bool selected;

  @override
  State<SodaPressable> createState() => _SodaPressableState();
}

class _SodaPressableState extends State<SodaPressable> {
  bool _pressed = false;
  bool _hovering = false;
  bool _focused = false;

  KeyEventResult _onKey(FocusNode node, KeyEvent event) {
    if (widget.onTap == null || event is! KeyDownEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.enter ||
        event.logicalKey == LogicalKeyboardKey.space ||
        event.logicalKey == LogicalKeyboardKey.numpadEnter) {
      widget.onTap!();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = context.sodaAccent;
    final enabled = widget.onTap != null;
    final scale = _pressed && !SodaMotion.reduced(context) ? 0.97 : 1.0;
    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected ? true : null,
      label: widget.semanticLabel,
      child: Focus(
        canRequestFocus: enabled,
        onFocusChange: (value) => setState(() => _focused = value),
        onKeyEvent: _onKey,
        child: MouseRegion(
          cursor: enabled ? SystemMouseCursors.click : MouseCursor.defer,
          onEnter: (_) => setState(() => _hovering = true),
          onExit: (_) => setState(() => _hovering = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            onTapDown: enabled ? (_) => setState(() => _pressed = true) : null,
            onTapUp: enabled ? (_) => setState(() => _pressed = false) : null,
            onTapCancel:
                enabled ? () => setState(() => _pressed = false) : null,
            child: AnimatedScale(
              scale: scale,
              duration: SodaMotion.of(context, SodaMotion.press),
              curve: SodaMotion.enter,
              child: AnimatedContainer(
                duration: SodaMotion.of(context, SodaMotion.press),
                curve: SodaMotion.enter,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(widget.radius),
                  // Press reads stronger than hover, so a tap on
                  // a card or row answers even where the scale
                  // is too subtle to notice (long rows, desktop).
                  color: !enabled
                      ? Colors.transparent
                      : _pressed
                          ? (dark ? Colors.white : Colors.black)
                              .withValues(alpha: dark ? 0.10 : 0.07)
                          : _hovering
                              ? (dark ? Colors.white : Colors.black)
                                  .withValues(alpha: 0.05)
                              : Colors.transparent,
                  border: Border.all(
                    color: _focused ? accent : Colors.transparent,
                    width: 2,
                  ),
                ),
                // The label above already names the control; do not let
                // inner text merge into a duplicated announcement.
                child: widget.semanticLabel == null
                    ? widget.child
                    : ExcludeSemantics(child: widget.child),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Primary / tonal pill button, 44pt tall, gradient when primary.
class SodaPillButton extends StatelessWidget {
  const SodaPillButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon,
    this.primary = false,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData? icon;
  final bool primary;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final foreground = primary ? Colors.white : scheme.onSurface;
    return SodaPressable(
      onTap: onTap,
      radius: 999,
      semanticLabel: label,
      child: AnimatedOpacity(
        duration: SodaMotion.of(context, SodaMotion.fast),
        opacity: onTap == null ? 0.45 : 1,
        child: Container(
        constraints: const BoxConstraints(minHeight: SodaLayout.touchTarget),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(999),
          gradient: primary ? context.sodaAccentGradient : null,
          color: primary
              ? null
              : (dark ? Colors.white : Colors.black).withValues(alpha: 0.07),
          border: Border.all(
            color: primary
                ? Colors.white.withValues(alpha: 0.28)
                : scheme.onSurface.withValues(alpha: 0.08),
            width: 0.5,
          ),
          boxShadow: primary
              ? [
                  BoxShadow(
                    color: context.sodaAccent.withValues(alpha: 0.32),
                    blurRadius: 16,
                    offset: const Offset(0, 6),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (icon != null) ...[
              Icon(icon, size: 17, color: foreground),
              const SizedBox(width: SodaLayout.sm),
            ],
            Text(
              label,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                letterSpacing: -0.2,
                color: foreground,
              ),
            ),
          ],
        ),
        ),
      ),
    );
  }
}

/// Round 44pt icon button with press/hover/focus feedback.
class SodaRoundIconButton extends StatelessWidget {
  const SodaRoundIconButton({
    super.key,
    required this.icon,
    required this.onTap,
    this.size = 20,
    this.filled = false,
    this.semanticLabel,
    this.color,
  });

  final IconData icon;
  final VoidCallback? onTap;
  final double size;
  final bool filled;
  final String? semanticLabel;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SodaPressable(
      onTap: onTap,
      radius: 999,
      semanticLabel: semanticLabel,
      child: Container(
        width: SodaLayout.touchTarget,
        height: SodaLayout.touchTarget,
        decoration: filled
            ? BoxDecoration(
                shape: BoxShape.circle,
                color: scheme.onSurface.withValues(alpha: 0.08),
                border: Border.all(
                  color: scheme.onSurface.withValues(alpha: 0.07),
                  width: 0.5,
                ),
              )
            : null,
        child: Icon(icon, size: size, color: color ?? scheme.onSurface),
      ),
    );
  }
}

/// Segmented control with a sliding thumb; used for style / mode pickers.
class SodaSegmented<T> extends StatelessWidget {
  const SodaSegmented({
    super.key,
    required this.options,
    required this.value,
    required this.onChanged,
  });

  final List<(T, String)> options;
  final T value;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(999),
        color: (dark ? Colors.white : Colors.black).withValues(alpha: 0.07),
        border: Border.all(
          color: scheme.onSurface.withValues(alpha: 0.06),
          width: 0.5,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final (option, label) in options)
            SodaPressable(
              onTap: () => onChanged(option),
              radius: 999,
              semanticLabel: label,
              selected: option == value,
              child: AnimatedContainer(
                duration: SodaMotion.of(context, SodaMotion.fast),
                curve: SodaMotion.enter,
                constraints: const BoxConstraints(minHeight: 36, minWidth: 64),
                padding:
                    const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  gradient: option == value ? context.sodaAccentGradient : null,
                  boxShadow: option == value
                      ? [
                          BoxShadow(
                            color: context.sodaAccent.withValues(alpha: 0.28),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ]
                      : null,
                ),
                alignment: Alignment.center,
                child: Text(
                  label,
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    color: option == value
                        ? Colors.white
                        : scheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

/// Animated equalizer bars for the playing row / mini player. Static
/// mid-height bars when paused or when reduced motion is on.
class SodaEqualizer extends StatefulWidget {
  const SodaEqualizer({super.key, this.playing = true, this.color});
  final bool playing;
  final Color? color;

  @override
  State<SodaEqualizer> createState() => _SodaEqualizerState();
}

class _SodaEqualizerState extends State<SodaEqualizer>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 900),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _sync();
  }

  @override
  void didUpdateWidget(SodaEqualizer oldWidget) {
    super.didUpdateWidget(oldWidget);
    _sync();
  }

  void _sync() {
    final animate = widget.playing && !SodaMotion.reduced(context);
    if (animate && !_controller.isAnimating) {
      _controller.repeat(reverse: true);
    } else if (!animate && _controller.isAnimating) {
      _controller.stop();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? context.sodaAccent;
    return SizedBox(
      width: 16,
      height: 14,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          final t = _controller.value;
          // Three bars on offset phases; heights stay in 4..14.
          final heights = widget.playing
              ? [
                  6 + 8 * (0.5 + 0.5 * sin(t * pi * 2)),
                  6 + 8 * (0.5 + 0.5 * sin(t * pi * 2 + 2.1)),
                  6 + 8 * (0.5 + 0.5 * sin(t * pi * 2 + 4.2)),
                ]
              : const [7.0, 11.0, 7.0];
          return Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              for (final height in heights)
                Container(
                  width: 3,
                  height: height,
                  decoration: BoxDecoration(
                    color: color,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}

/// One loading state for every page: accent spinner over a
/// quiet label, same size and spacing wherever a list is
/// still arriving, instead of each page rolling its own.
class SodaLoadingState extends StatelessWidget {
  const SodaLoadingState({super.key, this.label = '正在加载…'});

  final String label;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.all(SodaLayout.xxxl),
      child: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            SizedBox(
              width: 26,
              height: 26,
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: context.sodaAccent,
              ),
            ),
            const SizedBox(height: SodaLayout.md),
            Text(
              label,
              textAlign: TextAlign.center,
              style: SodaType.footnote(
                  Theme.of(context).colorScheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Entrance fade + rise, staggered by [index]. Instant under reduced
/// motion. Used for page headers and first-screen sections only — never
/// inside long scrolling lists, where it would cost frames.
class FadeSlideIn extends StatefulWidget {
  const FadeSlideIn({super.key, required this.child, this.index = 0});
  final Widget child;
  final int index;

  @override
  State<FadeSlideIn> createState() => _FadeSlideInState();
}

class _FadeSlideInState extends State<FadeSlideIn>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: SodaMotion.standard,
  );

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (SodaMotion.reduced(context)) {
        _controller.value = 1;
      } else {
        Future<void>.delayed(
          Duration(milliseconds: 45 * widget.index.clamp(0, 6)),
          () {
            if (mounted) _controller.forward();
          },
        );
      }
    });
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final curved =
        CurvedAnimation(parent: _controller, curve: SodaMotion.enter);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 0.035),
          end: Offset.zero,
        ).animate(curved),
        child: widget.child,
      ),
    );
  }
}

/// One navigation destination, shared by the bottom capsule and side nav.
class SodaNavDestination {
  const SodaNavDestination(this.icon, this.label);
  final IconData icon;
  final String label;
}

/// Soda 5.0 tab order, shared by the bottom capsule and the side
/// nav: search, roam, Soda home, library, settings.
const sodaNavDestinations = <SodaNavDestination>[
  SodaNavDestination(CupertinoIcons.search, '搜索'),
  SodaNavDestination(CupertinoIcons.dot_radiowaves_left_right, '漫游'),
  SodaNavDestination(CupertinoIcons.square_grid_2x2, 'Soda'),
  SodaNavDestination(CupertinoIcons.rectangle_stack, '资料库'),
  SodaNavDestination(CupertinoIcons.gear, '设置'),
];

/// Wide-window side navigation: brand mark, destinations with a sliding
/// selection wash, queue toggle and shortcut hints at the foot.
class SodaSideNav extends StatelessWidget {
  const SodaSideNav({
    super.key,
    required this.tab,
    required this.onSelect,
    required this.queueOpen,
    required this.onToggleQueue,
    required this.queueCount,
  });

  final int tab;
  final ValueChanged<int> onSelect;
  final bool queueOpen;
  final VoidCallback onToggleQueue;
  final int queueCount;


  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = context.sodaAccent;
    return SodaSurface(
      radius: 0,
      blur: true,
      padding: const EdgeInsets.fromLTRB(14, 22, 14, 16),
      child: SingleChildScrollView(
        child: IntrinsicHeight(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
          Row(
            children: [
              Container(
                width: 38,
                height: 38,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(11),
                  gradient: context.sodaAccentGradient,
                  boxShadow: [
                    BoxShadow(
                      color: context.sodaAccent.withValues(alpha: 0.35),
                      blurRadius: 14,
                      offset: const Offset(0, 5),
                    ),
                  ],
                ),
                child: const Icon(
                  CupertinoIcons.music_note,
                  color: Colors.white,
                  size: 20,
                ),
              ),
              const SizedBox(width: SodaLayout.md),
              Text('Soda', style: SodaType.title(scheme.onSurface)),
            ],
          ),
          const SizedBox(height: SodaLayout.xxxl),
          for (var i = 0; i < sodaNavDestinations.length; i++) ...[
            SodaPressable(
              onTap: () => onSelect(i),
              radius: 14,
              semanticLabel: sodaNavDestinations[i].label,
              selected: tab == i,
              child: AnimatedContainer(
                duration: SodaMotion.of(context, SodaMotion.fast),
                curve: SodaMotion.enter,
                constraints:
                    const BoxConstraints(minHeight: SodaLayout.touchTarget),
                padding: const EdgeInsets.symmetric(horizontal: 14),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  gradient: tab == i
                      ? LinearGradient(
                          colors: [
                            context.sodaAccent
                                .withValues(alpha: dark ? 0.26 : 0.15),
                            context.sodaAccent
                                .withValues(alpha: dark ? 0.12 : 0.06),
                          ],
                        )
                      : null,
                  border: Border.all(
                    color: tab == i
                        ? context.sodaAccent.withValues(alpha: 0.24)
                        : Colors.transparent,
                    width: 0.5,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      sodaNavDestinations[i].icon,
                      size: 21,
                      color: tab == i ? accent : scheme.onSurfaceVariant,
                    ),
                    const SizedBox(width: SodaLayout.md),
                    Text(
                      sodaNavDestinations[i].label,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight:
                            tab == i ? FontWeight.w700 : FontWeight.w500,
                        color: tab == i ? accent : scheme.onSurface,
                      ),
                    ),
                    const Spacer(),
                    Text(
                      'Ctrl ${i + 1}',
                      style: SodaType.caption(
                        scheme.onSurfaceVariant.withValues(alpha: 0.7),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: SodaLayout.xs),
          ],
          const Spacer(),
          SodaPressable(
            onTap: onToggleQueue,
            radius: 14,
            semanticLabel: '播放队列',
            selected: queueOpen,
            child: Container(
              constraints:
                  const BoxConstraints(minHeight: SodaLayout.touchTarget),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                color: queueOpen
                    ? context.sodaAccent.withValues(alpha: dark ? 0.22 : 0.12)
                    : Colors.transparent,
                border: Border.all(
                  color: queueOpen
                      ? context.sodaAccent.withValues(alpha: 0.24)
                      : Colors.transparent,
                  width: 0.5,
                ),
              ),
              child: Row(
                children: [
                  Icon(
                    CupertinoIcons.list_bullet,
                    size: 20,
                    color: queueOpen ? accent : scheme.onSurfaceVariant,
                  ),
                  const SizedBox(width: SodaLayout.md),
                  Text(
                    '播放队列',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: queueOpen ? accent : scheme.onSurface,
                    ),
                  ),
                  const Spacer(),
                  if (queueCount > 0)
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 8, vertical: 2),
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(999),
                        color: context.sodaAccent.withValues(alpha: 0.14),
                      ),
                      child: Text(
                        '$queueCount',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                          color: accent,
                        ),
                      ),
                    ),
                ],
              ),
            ),
          ),
          const SizedBox(height: SodaLayout.md),
          Text(
            'Ctrl K 搜索 · Ctrl 1–5 切换 · Ctrl Q 队列',
            style: SodaType.caption(
              scheme.onSurfaceVariant.withValues(alpha: 0.75),
            ),
          ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Wide-window queue panel: numbered rows, current song
/// highlighted with the equalizer, tap to jump, trailing
/// button removes, and a locate button scrolls back to the
/// playing song. Reordering stays in the player queue sheet,
/// where drag handles already live.
class SodaQueuePanel extends StatefulWidget {
  const SodaQueuePanel({
    super.key,
    required this.songs,
    required this.currentIndex,
    required this.playing,
    required this.onTapSong,
    required this.onRemove,
    required this.onClose,
  });

  final List<Song> songs;
  final int currentIndex;
  final bool playing;
  final ValueChanged<int> onTapSong;
  final ValueChanged<int> onRemove;
  final VoidCallback onClose;

  @override
  State<SodaQueuePanel> createState() => _SodaQueuePanelState();
}

class _SodaQueuePanelState extends State<SodaQueuePanel> {
  late final ScrollController _scroll;

  double _rowExtent(BuildContext context) =>
      SodaLayout.rowHeight *
      MediaQuery.textScalerOf(context).scale(1).clamp(1.0, 1.5);

  @override
  void initState() {
    super.initState();
    // Open on the playing song, not the queue head.
    _scroll = ScrollController(
      initialScrollOffset:
          (widget.currentIndex - 2).clamp(0, 1 << 30) * SodaLayout.rowHeight,
    );
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  void _locateCurrent() {
    if (!_scroll.hasClients || widget.currentIndex < 0) return;
    final target = ((widget.currentIndex - 2).clamp(0, 1 << 30) *
            _rowExtent(context))
        .clamp(0.0, _scroll.position.maxScrollExtent);
    _scroll.animateTo(target,
        duration: const Duration(milliseconds: 350), curve: Curves.easeOut);
  }

  @override
  Widget build(BuildContext context) {
    final songs = widget.songs;
    final currentIndex = widget.currentIndex;
    final playing = widget.playing;
    final scheme = Theme.of(context).colorScheme;
    return SodaSurface(
      radius: 0,
      blur: true,
      padding: const EdgeInsets.fromLTRB(16, 22, 10, 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('播放队列', style: SodaType.title(scheme.onSurface)),
                    const SizedBox(height: 2),
                    Text(
                      songs.isEmpty ? '队列是空的' : '共 ${songs.length} 首',
                      style: SodaType.footnote(scheme.onSurfaceVariant),
                    ),
                  ],
                ),
              ),
              if (currentIndex >= 0 && songs.isNotEmpty)
                SodaRoundIconButton(
                  icon: CupertinoIcons.location_fill,
                  size: 15,
                  semanticLabel: '定位当前歌曲',
                  onTap: _locateCurrent,
                ),
              SodaRoundIconButton(
                icon: CupertinoIcons.xmark,
                size: 17,
                semanticLabel: '关闭队列',
                onTap: widget.onClose,
              ),
            ],
          ),
          const SizedBox(height: SodaLayout.lg),
          Expanded(
            child: songs.isEmpty
                ? SodaEmptyState(
                    icon: CupertinoIcons.music_note_list,
                    title: '还没有歌曲',
                    message: '播放任意歌曲后，队列会出现在这里',
                  )
                : ListView.builder(
                    controller: _scroll,
                    itemCount: songs.length,
                    itemExtent: _rowExtent(context),
                    itemBuilder: (context, i) {
                      final song = songs[i];
                      final current = i == currentIndex;
                      return SongRow(
                        song: song,
                        index: i,
                        playing: current,
                        outerInset: 0,
                        onTap: () => widget.onTapSong(i),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (current)
                              SodaEqualizer(playing: playing)
                            else
                              Text(
                                song.durationText,
                                style: SodaType.caption(
                                  scheme.onSurfaceVariant
                                      .withValues(alpha: 0.75),
                                ),
                              ),
                            SodaRoundIconButton(
                              icon: CupertinoIcons.xmark,
                              size: 14,
                              semanticLabel: '移出队列',
                              color: scheme.onSurfaceVariant,
                              onTap: () => widget.onRemove(i),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
          ),
        ],
      ),
    );
  }
}

/// Two-column arrangement for wide windows: children flow down the left
/// column, then the right (even/odd split keeps related groups apart).
/// Below [breakpoint] it is a plain single column, phone order intact.
class SodaTwoColumn extends StatelessWidget {
  const SodaTwoColumn({
    super.key,
    required this.children,
    this.breakpoint = 720,
    this.gap = SodaLayout.lg,
  });

  final List<Widget> children;
  final double breakpoint;
  final double gap;

  /// Pure split rule, unit-tested: left takes even indices.
  static (List<int>, List<int>) splitIndices(int count) {
    final left = <int>[], right = <int>[];
    for (var i = 0; i < count; i++) {
      (i.isEven ? left : right).add(i);
    }
    return (left, right);
  }

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < breakpoint || children.length < 2) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: children,
          );
        }
        final (left, right) = splitIndices(children.length);
        Widget column(List<int> indices) => Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [for (final i in indices) children[i]],
            );
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: column(left)),
            SizedBox(width: gap),
            Expanded(child: column(right)),
          ],
        );
      },
    );
  }
}
