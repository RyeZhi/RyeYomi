import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';

import 'archive_icons.dart';
import 'archive_motion.dart';

/// Compatibility shims for Wenku8's unmodified `archive_icons.dart`.
enum HapticCue { selection, action, confirm }

abstract final class AppHaptics {
  static void play(BuildContext context, HapticCue? cue) {
    if (cue == null) return;
    switch (cue) {
      case HapticCue.selection:
        WenkuHaptics.tap();
      case HapticCue.action:
        WenkuHaptics.light();
      case HapticCue.confirm:
        WenkuHaptics.medium();
    }
  }
}

class PerformanceProfile {
  const PerformanceProfile({
    this.animatedIcons = true,
    this.reduceMotion = false,
  });
  final bool animatedIcons;
  final bool reduceMotion;
}

abstract final class PerformanceScope {
  static PerformanceProfile of(BuildContext context) =>
      const PerformanceProfile();
  static bool reduceMotionOf(BuildContext context) =>
      MediaQuery.disableAnimationsOf(context);
}

/// Wenku8 exact archival editorial design tokens.
abstract final class ArchiveDesign {
  static const background = Color(0xFFF4F3EF);
  static const surface = Color(0xFFFDFCFA);
  static const milk = Color(0xFFFEFDF8);
  static const ink = Color(0xFF181818);
  static const muted = Color(0xFF6E736C);
  static const hairline = Color(0xFFDCDFD9);

  static const darkBackground = Color(0xFF191919);
  static const darkSurface = Color(0xFF242424);
  static const darkRaised = Color(0xFF2D2D2D);
  static const darkRaisedHigh = Color(0xFF3A3A3A);
  static const darkOutline = Color(0xFF3A3A3A);
  static const darkInk = Color(0xFFF2F2F2);
  static const darkMuted = Color(0xFFA8A8A8);
  static const darkMilk = Color(0xFFF6F6F6);

  static const panelRadius = 6.0;
  static const coverRadius = 4.0;

  static Color glassTint(Brightness brightness, {double opacity = 0.90}) =>
      brightness == Brightness.dark
          ? Color.lerp(darkSurface, darkRaised, 0.35)!.withValues(alpha: opacity)
          : milk.withValues(alpha: opacity);

  static Color hairlineOf(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? darkOutline : hairline;

  /// Pure Latin / numeric archival code label (`02 / PERSONAL ARCHIVE`, `COLLECTION / REGION`).
  static TextStyle codeStyle(BuildContext context, {Color? color}) => TextStyle(
        fontFamily: 'ReadingDisplay',
        fontSize: 10.5,
        height: 1.35,
        letterSpacing: 1.35,
        fontWeight: FontWeight.w500,
        color: color ?? Theme.of(context).colorScheme.onSurfaceVariant,
      );

  /// Crisp CJK heading style (system default CJK font, bold & tight-tracked).
  static TextStyle headingStyle(
    BuildContext context, {
    double size = 23,
    FontWeight weight = FontWeight.w800,
  }) =>
      TextStyle(
        fontSize: size,
        height: 1.2,
        fontWeight: weight,
        letterSpacing: -0.5,
        color: Theme.of(context).colorScheme.onSurface,
      );

  static String comicCode(String id) {
    final hash = id.hashCode.abs() % 99999;
    return 'CM-${hash.toString().padLeft(5, '0')}';
  }
}

enum PalettePreset {
  monochrome('经典水墨', 0xFF202020),
  celadon('青瓷茶绿', 0xFF607D71),
  indigo('群青夜蓝', 0xFF3D5A80),
  terracotta('赭石陶土', 0xFF9C5248);

  const PalettePreset(this.label, this.seed);
  final String label;
  final int seed;
}

class WenkuHaptics {
  static bool enabled = true;

  static void tap() {
    if (enabled) HapticFeedback.selectionClick();
  }

  static void light() {
    if (enabled) HapticFeedback.lightImpact();
  }

  static void medium() {
    if (enabled) HapticFeedback.mediumImpact();
  }
}

SystemUiOverlayStyle archiveSystemUiStyle(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
    statusBarBrightness: brightness,
    systemStatusBarContrastEnforced: false,
    systemNavigationBarColor: Colors.transparent,
    systemNavigationBarDividerColor: Colors.transparent,
    systemNavigationBarIconBrightness:
        dark ? Brightness.light : Brightness.dark,
    systemNavigationBarContrastEnforced: false,
  );
}

ThemeData buildArchiveTheme(
  Brightness brightness, {
  PalettePreset preset = PalettePreset.monochrome,
}) {
  final dark = brightness == Brightness.dark;
  final isMono = preset == PalettePreset.monochrome;

  final baseScheme = ColorScheme.fromSeed(
    seedColor: Color(preset.seed),
    brightness: brightness,
    dynamicSchemeVariant:
        isMono ? DynamicSchemeVariant.monochrome : DynamicSchemeVariant.tonalSpot,
  );

  final scheme = isMono
      ? baseScheme.copyWith(
          primary: dark ? Colors.white : ArchiveDesign.ink,
          onPrimary: dark ? ArchiveDesign.ink : Colors.white,
          surface: dark ? ArchiveDesign.darkSurface : ArchiveDesign.surface,
          onSurface: dark ? ArchiveDesign.darkInk : ArchiveDesign.ink,
          onSurfaceVariant:
              dark ? ArchiveDesign.darkMuted : ArchiveDesign.muted,
          surfaceDim:
              dark ? ArchiveDesign.darkBackground : ArchiveDesign.background,
          surfaceContainerLowest:
              dark ? ArchiveDesign.darkBackground : ArchiveDesign.milk,
          surfaceContainerLow:
              dark ? ArchiveDesign.darkSurface : ArchiveDesign.surface,
          surfaceContainer:
              dark ? ArchiveDesign.darkRaised : const Color(0xFFEFEDE7),
          surfaceContainerHigh:
              dark ? const Color(0xFF333333) : const Color(0xFFE7E5DE),
          outlineVariant:
              dark ? ArchiveDesign.darkOutline : ArchiveDesign.hairline,
          surfaceTint: Colors.transparent,
        )
      : baseScheme.copyWith(
          surface: dark ? ArchiveDesign.darkSurface : ArchiveDesign.surface,
          surfaceDim:
              dark ? ArchiveDesign.darkBackground : ArchiveDesign.background,
          surfaceTint: Colors.transparent,
        );

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme,
    scaffoldBackgroundColor:
        dark ? ArchiveDesign.darkBackground : ArchiveDesign.background,
    dividerColor: dark ? ArchiveDesign.darkOutline : ArchiveDesign.hairline,
    appBarTheme: AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      foregroundColor: scheme.onSurface,
    ),
    cardTheme: CardThemeData(
      color: scheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
        side: BorderSide(
          color: dark ? ArchiveDesign.darkOutline : ArchiveDesign.hairline,
          width: 0.7,
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
  );
}

/// Subtle archival drafting-paper grid behind every page (visible in Wenku8 screenshots).
class ArchiveBlueprintBackground extends StatelessWidget {
  const ArchiveBlueprintBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: RepaintBoundary(
              child: CustomPaint(
                isComplex: true,
                willChange: false,
                painter: _BlueprintGridPainter(
                  color: dark
                      ? Colors.white.withValues(alpha: 0.028)
                      : Colors.black.withValues(alpha: 0.026),
                ),
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

class _BlueprintGridPainter extends CustomPainter {
  _BlueprintGridPainter({required this.color});
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    const step = 44.0;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 0.6;
    for (double x = step; x < size.width; x += step) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), paint);
    }
    for (double y = step; y < size.height; y += step) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), paint);
    }
  }

  @override
  bool shouldRepaint(covariant _BlueprintGridPainter oldDelegate) =>
      oldDelegate.color != color;
}

/// Signature 44px pure-white floating circular action button from Wenku8 screenshots.
class ArchiveCircleButton extends StatelessWidget {
  const ArchiveCircleButton({
    super.key,
    required this.symbol,
    required this.onTap,
    this.tooltip,
    this.size = 44,
    this.iconSize = 19,
  });

  final ArchiveSymbol symbol;
  final VoidCallback? onTap;
  final String? tooltip;
  final double size;
  final double iconSize;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final scheme = Theme.of(context).colorScheme;
    final btn = ArchivePressScale(
      onTap: onTap,
      pressedScale: 0.92,
      child: Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: dark ? ArchiveDesign.darkSurface : Colors.white.withValues(alpha: 0.94),
          shape: BoxShape.circle,
          border: Border.all(
            color: dark
                ? Colors.white.withValues(alpha: 0.08)
                : Colors.black.withValues(alpha: 0.045),
            width: 0.7,
          ),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: dark ? 0.28 : 0.055),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ArchiveIcon.symbol(
          symbol,
          size: iconSize,
          color: onTap == null
              ? scheme.onSurfaceVariant.withValues(alpha: 0.4)
              : scheme.onSurface,
        ),
      ),
    );
    if (tooltip == null) return btn;
    return Tooltip(message: tooltip!, child: btn);
  }
}

/// Exact Wenku8 `ArchiveMasthead`:
/// Optional dark rounded brand emblem on Discovery + bold CJK title +
/// left-to-right wiping archival code (`02 / PERSONAL ARCHIVE`).
class ArchiveMasthead extends StatelessWidget {
  const ArchiveMasthead({
    super.key,
    required this.title,
    required this.code,
    this.trailing,
    this.showBrand = false,
  });

  final String title;
  final String code;
  final Widget? trailing;
  final bool showBrand;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        if (showBrand) ...[
          ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: Image.asset(
              'assets/logo.jpg',
              width: 34,
              height: 34,
              fit: BoxFit.cover,
            ),
          ),
          const SizedBox(width: 11),
        ],
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: ArchiveDesign.headingStyle(context, size: 24),
              ),
              const SizedBox(height: 3),
              ArchivePart(
                start: 0.14,
                end: 0.86,
                axis: ArchiveRevealAxis.horizontal,
                travel: const Offset(-6, 0),
                child: Text(code, style: ArchiveDesign.codeStyle(context)),
              ),
            ],
          ),
        ),
        ?trailing,
      ],
    );
  }
}

/// Exact Wenku8 section header (`COLLECTION / REGION ────────── ▪` + bold title):
/// Code, hairline rule, endpoint square dot, and title all wipe left-to-right!
class ArchiveSectionHeader extends StatelessWidget {
  const ArchiveSectionHeader({
    super.key,
    required this.title,
    required this.code,
    this.trailing,
    this.start = 0.08,
  });

  final String title;
  final String code;
  final Widget? trailing;
  final double start;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ArchivePart(
          start: start,
          end: (start + 0.52).clamp(0.25, 0.92),
          axis: ArchiveRevealAxis.horizontal,
          travel: const Offset(-6, 0),
          child: Row(
            children: [
              Text(code, style: ArchiveDesign.codeStyle(context)),
              const SizedBox(width: 10),
              Expanded(
                child: Container(
                  height: 0.75,
                  color: ArchiveDesign.hairlineOf(context),
                ),
              ),
              const SizedBox(width: 6),
              Container(
                width: 3.5,
                height: 3.5,
                color: scheme.onSurface,
              ),
            ],
          ),
        ),
        const SizedBox(height: 7),
        Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Expanded(
              child: ArchivePart(
                start: (start + 0.06).clamp(0.08, 0.45),
                end: (start + 0.62).clamp(0.35, 0.98),
                axis: ArchiveRevealAxis.horizontal,
                travel: const Offset(-6, 0),
                child: Text(
                  title,
                  style: ArchiveDesign.headingStyle(context, size: 19),
                ),
              ),
            ),
            ?trailing,
          ],
        ),
      ],
    );
  }
}

/// Exact Wenku8 Region Toolbar (`[📁 全部书籍 ⌄]  20 本  [筛选圆球] [布局圆球]`).
class ArchiveRegionToolbar extends StatelessWidget {
  const ArchiveRegionToolbar({
    super.key,
    required this.dropdownLabel,
    required this.countText,
    this.dropdownSymbol = ArchiveSymbol.folder,
    this.onDropdownTap,
    this.onFilterTap,
    this.onLayoutTap,
    this.layoutSymbol = ArchiveSymbol.layout,
    this.trailingWidget,
  });

  final String dropdownLabel;
  final String countText;
  final ArchiveSymbol dropdownSymbol;
  final VoidCallback? onDropdownTap;
  final VoidCallback? onFilterTap;
  final VoidCallback? onLayoutTap;
  final ArchiveSymbol layoutSymbol;
  final Widget? trailingWidget;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: ArchivePressScale(
                  onTap: onDropdownTap,
                  pressedScale: 0.96,
                  child: Container(
                    height: 42,
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    decoration: BoxDecoration(
                      color: dark
                          ? ArchiveDesign.darkSurface
                          : Colors.white.withValues(alpha: 0.94),
                      borderRadius: BorderRadius.circular(21),
                      border: Border.all(
                        color: dark
                            ? Colors.white.withValues(alpha: 0.08)
                            : Colors.black.withValues(alpha: 0.045),
                        width: 0.7,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black
                              .withValues(alpha: dark ? 0.24 : 0.045),
                          blurRadius: 12,
                          offset: const Offset(0, 3),
                        ),
                      ],
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ArchiveIcon.symbol(
                          dropdownSymbol,
                          size: 16,
                          color: scheme.onSurface,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            dropdownLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                              color: scheme.onSurface,
                            ),
                          ),
                        ),
                        if (onDropdownTap != null) ...[
                          const SizedBox(width: 8),
                          ArchiveIcon.symbol(
                            ArchiveSymbol.down,
                            size: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
              if (countText.isNotEmpty) ...[
                const SizedBox(width: 10),
                Text(
                  countText,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(width: 8),
        if (onFilterTap != null) ...[
          ArchiveCircleButton(
            symbol: ArchiveSymbol.sliders,
            size: 42,
            iconSize: 18,
            onTap: onFilterTap,
            tooltip: '排序与筛选',
          ),
          if (onLayoutTap != null || trailingWidget != null)
            const SizedBox(width: 8),
        ],
        if (trailingWidget != null)
          trailingWidget!
        else if (onLayoutTap != null)
          ArchiveCircleButton(
            symbol: layoutSymbol,
            size: 42,
            iconSize: 18,
            onTap: onLayoutTap,
            tooltip: '切换视图',
          ),
      ],
    );
  }
}

/// Wenku8 `ContentPanel` card used on MyPage and sub-pages.
class ContentPanel extends StatelessWidget {
  const ContentPanel({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(18),
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;

  @override
  Widget build(BuildContext context) {
    final panel = Container(
      padding: padding,
      decoration: BoxDecoration(
        color: Theme.of(context).colorScheme.surface,
        borderRadius: BorderRadius.circular(ArchiveDesign.panelRadius),
        border: Border.all(
          color: ArchiveDesign.hairlineOf(context),
          width: 0.75,
        ),
      ),
      child: child,
    );
    if (onTap == null) return panel;
    return ArchivePressScale(
      onTap: onTap,
      pressedScale: 0.985,
      child: panel,
    );
  }
}

/// Exact Wenku8 `FeatureEntry` row matching screenshot #5:
/// Raw 22px vector icon (no gray background box) + clean title/subtitle + chevron.
class FeatureEntry extends StatelessWidget {
  const FeatureEntry({
    super.key,
    required this.title,
    required this.subtitle,
    required this.symbol,
    required this.onTap,
    this.trailingText,
  });

  final String title;
  final String subtitle;
  final ArchiveSymbol symbol;
  final VoidCallback onTap;
  final String? trailingText;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ContentPanel(
      onTap: onTap,
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 18),
      child: Row(
        children: [
          SizedBox(
            width: 30,
            child: Center(
              child: ArchiveIcon.symbol(
                symbol,
                size: 21,
                color: scheme.onSurface,
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                    color: scheme.onSurface,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (trailingText != null) ...[
            Text(trailingText!, style: ArchiveDesign.codeStyle(context)),
            const SizedBox(width: 8),
          ],
          ArchiveIcon.symbol(
            ArchiveSymbol.forward,
            size: 13,
            color: scheme.onSurfaceVariant,
          ),
        ],
      ),
    );
  }
}

/// Wenku8 `ArchiveFeaturePage` shell for sub-pages pushed from `MyPage`.
class ArchiveFeaturePage extends StatelessWidget {
  const ArchiveFeaturePage({
    super.key,
    required this.title,
    required this.code,
    required this.child,
    this.trailing,
  });

  final String title;
  final String code;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: ArchiveBlueprintBackground(
        child: SafeArea(
          bottom: false,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(10, 10, 18, 12),
                child: Row(
                  children: [
                    IconButton(
                      onPressed: () {
                        WenkuHaptics.tap();
                        Navigator.of(context).pop();
                      },
                      icon: ArchiveIcon.symbol(
                        ArchiveSymbol.back,
                        size: 20,
                        color: Theme.of(context).colorScheme.onSurface,
                      ),
                    ),
                    const SizedBox(width: 2),
                    Expanded(
                      child: ArchiveMasthead(
                        title: title,
                        code: code,
                        trailing: trailing,
                      ),
                    ),
                  ],
                ),
              ),
              const ArchiveRule(),
              Expanded(child: child),
            ],
          ),
        ),
      ),
    );
  }
}

/// Frosted archival glass surface inspired by Wenku8's analytic glass panels.
class WenkuGlassSurface extends StatelessWidget {
  const WenkuGlassSurface({
    super.key,
    required this.child,
    this.borderRadius = const BorderRadius.all(Radius.circular(30)),
    this.blur = 14,
    this.opacity = 0.88,
    this.padding,
  });

  final Widget child;
  final BorderRadius borderRadius;
  final double blur;
  final double opacity;
  final EdgeInsetsGeometry? padding;

  @override
  Widget build(BuildContext context) {
    final brightness = Theme.of(context).brightness;
    final dark = brightness == Brightness.dark;
    return RepaintBoundary(
      child: ClipRRect(
        borderRadius: borderRadius,
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: blur, sigmaY: blur),
          child: Container(
            padding: padding,
            decoration: BoxDecoration(
              color: ArchiveDesign.glassTint(brightness, opacity: opacity),
              borderRadius: borderRadius,
              border: Border.all(
                color: dark
                    ? Colors.white.withValues(alpha: 0.11)
                    : Colors.black.withValues(alpha: 0.06),
                width: 0.75,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: dark ? 0.34 : 0.075),
                  blurRadius: 20,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: child,
          ),
        ),
      ),
    );
  }
}

class WenkuGlassDockItem {
  const WenkuGlassDockItem({
    required this.label,
    required this.symbol,
  });

  final String label;
  final ArchiveSymbol symbol;
}

/// Pixel-faithful Wenku8 `GlassDock` matching all 5 screenshots:
/// - Pure frosted white floating pill
/// - Wenku8 animated `ArchiveIcon` (640ms 3-part paper-fold spring!)
/// - Crisp `14×2px` spring-sliding underline indicator beneath the active tab label
/// - Touch-drag across tabs with live spring preview & haptics
class WenkuGlassDock extends StatefulWidget {
  const WenkuGlassDock({
    super.key,
    required this.items,
    required this.selectedIndex,
    required this.onSelected,
  });

  final List<WenkuGlassDockItem> items;
  final int selectedIndex;
  final ValueChanged<int> onSelected;

  @override
  State<WenkuGlassDock> createState() => _WenkuGlassDockState();
}

class _WenkuGlassDockState extends State<WenkuGlassDock>
    with TickerProviderStateMixin {
  static const double _itemWidth = 70.0;
  static const double _height = 60.0;
  static const double _pad = 10.0;
  static const double _barWidth = 14.0;

  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
  );
  late final AnimationController _press = AnimationController(
    vsync: this,
    duration: NovelMotion.contact,
  );
  late final List<int> _activations =
      List.filled(widget.items.length, 0, growable: false);

  int _previewIndex = 0;
  bool _dragging = false;

  @override
  void initState() {
    super.initState();
    _previewIndex = widget.selectedIndex;
  }

  @override
  void didUpdateWidget(covariant WenkuGlassDock oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.selectedIndex != widget.selectedIndex && !_dragging) {
      _previewIndex = widget.selectedIndex;
      _activations[widget.selectedIndex]++;
      _springTo(widget.selectedIndex.toDouble());
    }
  }

  @override
  void dispose() {
    _pos.dispose();
    _press.dispose();
    super.dispose();
  }

  void _springTo(double target, {double velocity = 0}) {
    _pos.animateWith(
      SpringSimulation(NovelMotion.spring, _pos.value, target, velocity),
    );
  }

  int _indexForLocalX(double x) {
    final raw = ((x - _pad) / _itemWidth).floor();
    return raw.clamp(0, widget.items.length - 1);
  }

  void _handleDown(double localX) {
    _dragging = true;
    _press.forward();
    final idx = _indexForLocalX(localX);
    if (idx != _previewIndex) {
      _previewIndex = idx;
      WenkuHaptics.tap();
      setState(() {});
    }
    _springTo(idx.toDouble());
  }

  void _handleMove(double localX) {
    final clamped = ((localX - _pad - _itemWidth / 2) / _itemWidth)
        .clamp(0.0, (widget.items.length - 1).toDouble());
    _pos.value = clamped;
    final idx = clamped.round().clamp(0, widget.items.length - 1);
    if (idx != _previewIndex) {
      _previewIndex = idx;
      WenkuHaptics.tap();
      setState(() {});
    }
  }

  void _handleEnd() {
    _dragging = false;
    _press.reverse();
    final target = _previewIndex;
    _activations[target]++;
    _springTo(target.toDouble());
    setState(() {});
    if (target != widget.selectedIndex) {
      widget.onSelected(target);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final totalWidth = _itemWidth * widget.items.length + _pad * 2;

    return SafeArea(
      top: false,
      minimum: const EdgeInsets.only(bottom: 14),
      child: Center(
        heightFactor: 1,
        child: Listener(
          onPointerDown: (e) => _handleDown(e.localPosition.dx),
          onPointerMove: (e) => _handleMove(e.localPosition.dx),
          onPointerUp: (_) => _handleEnd(),
          onPointerCancel: (_) {
            _dragging = false;
            _press.reverse();
            _previewIndex = widget.selectedIndex;
            _springTo(widget.selectedIndex.toDouble());
            setState(() {});
          },
          child: AnimatedBuilder(
            animation: Listenable.merge([_pos, _press]),
            builder: (context, _) {
              final pressT = NovelMotion.ease.transform(_press.value);
              final dockScale = 1.0 - pressT * 0.016;
              final barLeft =
                  _pad + (_pos.value + 0.5) * _itemWidth - _barWidth / 2;

              return Transform.scale(
                scale: dockScale,
                child: WenkuGlassSurface(
                  borderRadius: BorderRadius.circular(30),
                  blur: 22,
                  opacity: 0.90,
                  child: SizedBox(
                    width: totalWidth,
                    height: _height,
                    child: Stack(
                      children: [
                        // Subtle press lens only while dragging
                        if (pressT > 0.01)
                          Positioned(
                            left: _pad + _pos.value * _itemWidth + 4,
                            top: 6,
                            width: _itemWidth - 8,
                            height: _height - 12,
                            child: Opacity(
                              opacity: pressT * 0.7,
                              child: Container(
                                decoration: BoxDecoration(
                                  color: scheme.onSurface.withValues(alpha: 0.07),
                                  borderRadius: BorderRadius.circular(22),
                                ),
                              ),
                            ),
                          ),
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const SizedBox(width: _pad),
                            for (var i = 0; i < widget.items.length; i++)
                              _DockLane(
                                width: _itemWidth,
                                item: widget.items[i],
                                active: i == _previewIndex,
                                activation: _activations[i],
                                scheme: scheme,
                              ),
                            const SizedBox(width: _pad),
                          ],
                        ),
                        // Exact Wenku8 14x2px crisp underline bar under active tab!
                        Positioned(
                          left: barLeft,
                          bottom: 6,
                          width: _barWidth,
                          height: 2,
                          child: Container(
                            decoration: BoxDecoration(
                              color: scheme.primary,
                              borderRadius: BorderRadius.circular(1),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _DockLane extends StatelessWidget {
  const _DockLane({
    required this.width,
    required this.item,
    required this.active,
    required this.activation,
    required this.scheme,
  });

  final double width;
  final WenkuGlassDockItem item;
  final bool active;
  final int activation;
  final ColorScheme scheme;

  @override
  Widget build(BuildContext context) {
    final color = active ? scheme.onSurface : scheme.onSurfaceVariant;
    return SizedBox(
      width: width,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          ArchiveIcon.symbol(
            item.symbol,
            size: 21,
            color: color,
            active: active,
            trigger: activation,
          ),
          const SizedBox(height: 3),
          AnimatedDefaultTextStyle(
            duration: const Duration(milliseconds: 180),
            style: DefaultTextStyle.of(context).style.copyWith(
              fontSize: 10.5,
              fontWeight: active ? FontWeight.w700 : FontWeight.w500,
              color: color,
              height: 1.2,
            ),
            child: Text(item.label),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }
}

/// Crisp Wenku8 archive filter chip: NO Material checkmark, pure paper/ink contrast.
class ArchiveFilterChip extends StatelessWidget {
  const ArchiveFilterChip({
    super.key,
    required this.label,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    return GestureDetector(
      onTap: () {
        WenkuHaptics.tap();
        onTap();
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        curve: Curves.easeOutCubic,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
        decoration: BoxDecoration(
          color: selected
              ? scheme.primary
              : scheme.onSurface.withValues(alpha: 0.035),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: selected ? scheme.primary : hairline,
            width: 0.75,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13.2,
            height: 1.25,
            letterSpacing: 0.15,
            fontWeight: selected ? FontWeight.w600 : FontWeight.w500,
            color: selected
                ? scheme.onPrimary
                : scheme.onSurface.withValues(alpha: 0.84),
          ),
        ),
      ),
    );
  }
}

/// Unified list / 3-column grid toggle placed beside section headers
/// on Discover ("更多书籍"), Shelf ("图书列表"), Local ("本地书籍"), and All Comics.
class ArchiveGridControl extends StatelessWidget {
  const ArchiveGridControl({
    super.key,
    required this.isGrid,
    this.columns = 3,
    required this.onToggleLayout,
    this.onColumnsChanged,
  });

  final bool isGrid;
  final int columns;
  final VoidCallback onToggleLayout;
  final ValueChanged<int>? onColumnsChanged;

  @override
  Widget build(BuildContext context) {
    return ArchiveCircleButton(
      symbol: isGrid ? ArchiveSymbol.layout : ArchiveSymbol.grid,
      size: 36,
      iconSize: 16,
      tooltip: isGrid ? '切换为列表' : '切换为三列网格',
      onTap: onToggleLayout,
    );
  }
}

/// Editorial full-width list row entry for "全部书籍" (compact height, matches ComicArchiveListRow).
class ArchiveAllBooksListRow extends StatelessWidget {
  const ArchiveAllBooksListRow({
    super.key,
    required this.onTap,
    this.count,
  });

  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    return ArchivePressScale(
      onTap: () {
        WenkuHaptics.tap();
        onTap();
      },
      pressedScale: 0.985,
      child: Column(
        children: [
          Container(
            height: 58,
            padding: const EdgeInsets.symmetric(horizontal: 4),
            alignment: Alignment.center,
            child: Row(
              children: [
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      count != null ? 'ALL VOLUMES · $count' : 'ALL VOLUMES',
                      style: ArchiveDesign.codeStyle(context),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '全部书籍',
                      style: ArchiveDesign.headingStyle(
                        context,
                        size: 15,
                        weight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
                const Spacer(),
                Text(
                  '查看全部',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: scheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 6),
                ArchiveIcon.symbol(
                  ArchiveSymbol.forward,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          Container(height: 0.65, color: hairline),
        ],
      ),
    );
  }
}

/// Editorial grid tile replacing the final cell of the 4-row grid for "全部书籍".
class ArchiveAllBooksGridCard extends StatelessWidget {
  const ArchiveAllBooksGridCard({
    super.key,
    required this.onTap,
    this.count,
  });

  final VoidCallback onTap;
  final int? count;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    return ArchivePressScale(
      onTap: () {
        WenkuHaptics.tap();
        onTap();
      },
      pressedScale: 0.97,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Container(
              width: double.infinity,
              decoration: BoxDecoration(
                color: scheme.onSurface.withValues(alpha: 0.03),
                borderRadius: BorderRadius.circular(ArchiveDesign.coverRadius),
                border: Border.all(color: hairline, width: 0.8),
              ),
              padding: const EdgeInsets.all(10),
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ArchiveIcon.symbol(
                    ArchiveSymbol.forward,
                    size: 18,
                    color: scheme.onSurface.withValues(alpha: 0.78),
                  ),
                  const SizedBox(height: 8),
                  Text(
                    '全部书籍',
                    textAlign: TextAlign.center,
                    style: ArchiveDesign.headingStyle(
                      context,
                      size: 14,
                      weight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    count != null ? 'ALL · $count' : 'ALL VOLUMES',
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: ArchiveDesign.codeStyle(context),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 6),
          Text(
            '查看全部',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
              color: scheme.onSurfaceVariant,
            ),
          ),
          const SizedBox(height: 2),
          const SizedBox(height: 14),
        ],
      ),
    );
  }
}
