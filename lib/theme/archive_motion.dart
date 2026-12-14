import 'dart:math' as math;
import 'dart:ui' show ImageFilter;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

import 'archive_theme.dart';

/// Wenku8's exact motion timing, curves, and spring physics.
abstract final class NovelMotion {
  static const contact = Duration(milliseconds: 120);
  static const enter = Duration(milliseconds: 420);
  static const exit = Duration(milliseconds: 320);
  static const tabSwitch = Duration(milliseconds: 420);
  static const ease = Curves.easeOutCubic;
  static const retract = Curves.easeInCubic;
  static const settle = Cubic(0.2, 1.08, 0.34, 1.0);
  static const spring = SpringDescription(
    mass: 0.64,
    stiffness: 270,
    damping: 19,
  );
}

/// Exact port of Wenku8's `ArchiveMotionScope`:
/// Lends a finite 420ms clock to foreground labels, codes, and rules so they
/// perform a crisp left-to-right terminal wipe on tab switch / route enter.
class ArchiveMotionScope extends InheritedWidget {
  const ArchiveMotionScope({
    super.key,
    required this.animation,
    required super.child,
    this.enabled = true,
  });

  final Animation<double> animation;
  final bool enabled;

  static ArchiveMotionScope? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<ArchiveMotionScope>();

  @override
  bool updateShouldNotify(ArchiveMotionScope oldWidget) =>
      animation != oldWidget.animation || enabled != oldWidget.enabled;
}

enum ArchiveRevealAxis { horizontal, vertical }

/// Exact port of Wenku8's `ArchivePart`:
/// Crisp left-to-right (or top-to-bottom) clip-rect reveal synchronized to
/// `ArchiveMotionScope`.
class ArchivePart extends StatelessWidget {
  const ArchivePart({
    super.key,
    required this.child,
    this.start = 0.08,
    this.end = 0.72,
    this.axis = ArchiveRevealAxis.horizontal,
    this.travel = const Offset(-6, 0),
  });

  final Widget child;
  final double start;
  final double end;
  final ArchiveRevealAxis axis;
  final Offset travel;

  @override
  Widget build(BuildContext context) {
    final scope = ArchiveMotionScope.maybeOf(context);
    if (scope == null ||
        !scope.enabled ||
        MediaQuery.disableAnimationsOf(context)) {
      return child;
    }
    return ArchiveReveal(
      animation: scope.animation,
      start: start,
      end: end,
      axis: axis,
      travel: travel,
      child: child,
    );
  }
}

/// Paint-only rectangular wipe reveal from Wenku8's `archive_motion.dart`.
class ArchiveReveal extends SingleChildRenderObjectWidget {
  ArchiveReveal({
    super.key,
    required this.animation,
    required Widget child,
    this.start = 0,
    this.end = 1,
    this.axis = ArchiveRevealAxis.horizontal,
    this.travel = const Offset(-6, 0),
  })  : assert(start >= 0 && start < end && end <= 1),
        super(child: RepaintBoundary(child: child));

  final Animation<double> animation;
  final double start;
  final double end;
  final ArchiveRevealAxis axis;
  final Offset travel;

  @override
  ArchiveRevealRender createRenderObject(BuildContext context) =>
      ArchiveRevealRender(animation, start, end, axis, travel);

  @override
  void updateRenderObject(
    BuildContext context,
    ArchiveRevealRender renderObject,
  ) =>
      renderObject.update(animation, start, end, axis, travel);
}

class ArchiveRevealRender extends RenderProxyBox {
  ArchiveRevealRender(
    this._animation,
    this._start,
    this._end,
    this._axis,
    this._travel,
  );

  Animation<double> _animation;
  double _start;
  double _end;
  ArchiveRevealAxis _axis;
  Offset _travel;
  final _clipLayer = LayerHandle<ClipRectLayer>();
  final _transformLayer = LayerHandle<TransformLayer>();
  double? _observedProgress;

  double get progress => Interval(
        _start,
        _end,
        curve: Curves.easeOutCubic,
      ).transform(_animation.value.clamp(0.0, 1.0));

  Offset get displacement => _travel * (1 - progress);

  Rect get viewport => Rect.fromLTWH(
        0,
        0,
        size.width * (_axis == ArchiveRevealAxis.horizontal ? progress : 1),
        size.height * (_axis == ArchiveRevealAxis.vertical ? progress : 1),
      );

  Matrix4 get _transform =>
      Matrix4.translationValues(displacement.dx, displacement.dy, 0);

  void _tick() {
    final next = progress;
    if (_observedProgress == next) return;
    _observedProgress = next;
    markNeedsPaint();
  }

  void update(
    Animation<double> value,
    double start,
    double end,
    ArchiveRevealAxis axis,
    Offset travel,
  ) {
    if (_animation != value) {
      if (attached) _animation.removeListener(_tick);
      _animation = value;
      if (attached) _animation.addListener(_tick);
    }
    _start = start;
    _end = end;
    _axis = axis;
    _travel = travel;
    _observedProgress = progress;
    markNeedsPaint();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _animation.addListener(_tick);
  }

  @override
  void detach() {
    _animation.removeListener(_tick);
    super.detach();
  }

  @override
  Rect get paintBounds => (Offset.zero & size).inflate(_travel.distance);

  @override
  void paint(PaintingContext context, Offset offset) {
    if (child == null || size.isEmpty || progress == 0) return;
    if (progress == 1) {
      _clipLayer.layer = null;
      _transformLayer.layer = null;
      super.paint(context, offset);
      return;
    }
    _transformLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _transform,
      (context, offset) {
        _clipLayer.layer = context.pushClipRect(
          needsCompositing,
          offset,
          viewport,
          super.paint,
          clipBehavior: Clip.hardEdge,
          oldLayer: _clipLayer.layer,
        );
      },
      oldLayer: _transformLayer.layer,
    );
  }

  @override
  void dispose() {
    _clipLayer.layer = null;
    _transformLayer.layer = null;
    super.dispose();
  }
}

/// Hairline rule that wipes open left-to-right inside an `ArchiveMotionScope`.
class ArchiveRule extends StatelessWidget {
  const ArchiveRule({super.key, this.start = 0.04, this.end = 0.56});

  final double start;
  final double end;

  @override
  Widget build(BuildContext context) {
    return ArchivePart(
      start: start,
      end: end,
      axis: ArchiveRevealAxis.horizontal,
      travel: Offset.zero,
      child: Container(
        height: 0.75,
        color: ArchiveDesign.hairlineOf(context),
      ),
    );
  }
}

/// Soft editorial page route inspired by Wenku8's `softRoute`:
/// Supplies its own `ArchiveMotionScope` so every sub-page's masthead code and
/// section labels wipe in left-to-right as the route enters!
PageRoute<T> archiveRoute<T>(
  Widget page, {
  bool fadeOnly = false,
}) {
  return PageRouteBuilder<T>(
    transitionDuration: NovelMotion.enter,
    reverseTransitionDuration: NovelMotion.exit,
    pageBuilder: (context, animation, secondaryAnimation) => ArchiveMotionScope(
      animation: animation,
      child: RepaintBoundary(child: page),
    ),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      final curved = CurvedAnimation(
        parent: animation,
        curve: NovelMotion.ease,
        reverseCurve: NovelMotion.retract,
      );
      final outCurved = CurvedAnimation(
        parent: secondaryAnimation,
        curve: NovelMotion.ease,
        reverseCurve: NovelMotion.retract,
      );

      final content = FadeTransition(
        opacity: Tween<double>(begin: 0.0, end: 1.0).animate(
          CurvedAnimation(
            parent: animation,
            curve: const Interval(0.0, 0.72, curve: Curves.easeOut),
            reverseCurve: const Interval(0.15, 1.0, curve: Curves.easeIn),
          ),
        ),
        child: fadeOnly
            ? ScaleTransition(
                scale: Tween<double>(begin: 0.97, end: 1.0).animate(curved),
                child: child,
              )
            : SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.06, 0.0),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
      );

      return AnimatedBuilder(
        animation: outCurved,
        builder: (context, inner) {
          final t = outCurved.value;
          if (t == 0) return inner!;
          return Transform.scale(
            scale: 1.0 - t * 0.025,
            child: Opacity(
              opacity: (1.0 - t * 0.14).clamp(0.0, 1.0),
              child: inner,
            ),
          );
        },
        child: content,
      );
    },
  );
}

/// Tactile press-scale wrapper for cards and editorial buttons.
class ArchivePressScale extends StatefulWidget {
  const ArchivePressScale({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.pressedScale = 0.965,
  });

  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final double pressedScale;

  @override
  State<ArchivePressScale> createState() => _ArchivePressScaleState();
}

class _ArchivePressScaleState extends State<ArchivePressScale> {
  bool _pressed = false;

  void _setPressed(bool value) {
    if (_pressed != value) setState(() => _pressed = value);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapDown: widget.onTap == null && widget.onLongPress == null
          ? null
          : (_) => _setPressed(true),
      onTapUp: (_) => _setPressed(false),
      onTapCancel: () => _setPressed(false),
      onTap: widget.onTap == null
          ? null
          : () {
              WenkuHaptics.tap();
              widget.onTap!();
            },
      onLongPress: widget.onLongPress == null
          ? null
          : () {
              _setPressed(false);
              WenkuHaptics.medium();
              widget.onLongPress!();
            },
      child: AnimatedScale(
        scale: _pressed ? widget.pressedScale : 1.0,
        duration: NovelMotion.contact,
        curve: Curves.easeOutCubic,
        child: widget.child,
      ),
    );
  }
}

/// Staggered fade + subtle upward reveal when content enters or reloads.
class ArchiveFadeSlide extends StatefulWidget {
  const ArchiveFadeSlide({
    super.key,
    required this.child,
    this.delayMs = 0,
    this.offsetY = 12,
    this.duration = const Duration(milliseconds: 380),
  });

  final Widget child;
  final int delayMs;
  final double offsetY;
  final Duration duration;

  @override
  State<ArchiveFadeSlide> createState() => _ArchiveFadeSlideState();
}

class _ArchiveFadeSlideState extends State<ArchiveFadeSlide>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: widget.duration,
  );
  late final Animation<double> _curved = CurvedAnimation(
    parent: _ctrl,
    curve: NovelMotion.ease,
  );

  @override
  void initState() {
    super.initState();
    if (widget.delayMs <= 0) {
      _ctrl.forward();
    } else {
      Future.delayed(Duration(milliseconds: widget.delayMs), () {
        if (mounted) _ctrl.forward();
      });
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _curved,
      builder: (context, child) {
        final v = _curved.value;
        return Opacity(
          opacity: v,
          child: Transform.translate(
            offset: Offset(0, (1 - v) * widget.offsetY),
            child: child,
          ),
        );
      },
      child: widget.child,
    );
  }
}

/// Animated multi-tab host that preserves each tab's scroll state AND drives
/// an `ArchiveMotionScope` clock on the incoming tab so every `ArchivePart`
/// (masthead code like `02 / PERSONAL ARCHIVE`, section titles like `立体书架`,
/// and hairline rules) performs its crisp left-to-right wipe on every switch!
class ArchiveTabHost extends StatefulWidget {
  const ArchiveTabHost({
    super.key,
    required this.index,
    required this.children,
  });

  final int index;
  final List<Widget> children;

  @override
  State<ArchiveTabHost> createState() => _ArchiveTabHostState();
}

class _ArchiveTabHostState extends State<ArchiveTabHost>
    with TickerProviderStateMixin {
  late final AnimationController _switchCtrl = AnimationController(
    vsync: this,
    duration: NovelMotion.tabSwitch,
    value: 1.0,
  );
  late final List<AnimationController> _tabClocks;
  late int _current = widget.index;
  int? _previous;
  int _direction = 1;

  @override
  void initState() {
    super.initState();
    _tabClocks = List.generate(
      widget.children.length,
      (i) => AnimationController(
        vsync: this,
        duration: NovelMotion.enter,
        value: i == widget.index ? 0.0 : 1.0,
      ),
    );
    // Play initial reveal on launch tab
    _tabClocks[widget.index].forward(from: 0.0);
  }

  @override
  void didUpdateWidget(covariant ArchiveTabHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.index != _current) {
      _previous = _current;
      _direction = widget.index > _current ? 1 : -1;
      _current = widget.index;
      _switchCtrl.forward(from: 0.0);
      _tabClocks[_current].forward(from: 0.0);
    }
  }

  @override
  void dispose() {
    _switchCtrl.dispose();
    for (final c in _tabClocks) {
      c.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _switchCtrl,
      builder: (context, _) {
        final t = NovelMotion.ease.transform(_switchCtrl.value);
        return Stack(
          fit: StackFit.expand,
          children: List.generate(widget.children.length, (i) {
            final isCurrent = i == _current;
            final isPrev = i == _previous && _switchCtrl.isAnimating;
            final visible = isCurrent || isPrev;

            double opacity = 0;
            double dx = 0;
            double scale = 1.0;

            if (isCurrent) {
              opacity = t;
              dx = (1 - t) * 16.0 * _direction;
              scale = 0.988 + 0.012 * t;
            } else if (isPrev) {
              opacity = 1 - t;
              dx = -t * 12.0 * _direction;
              scale = 1.0 - 0.012 * t;
            }

            return Offstage(
              offstage: !visible,
              child: IgnorePointer(
                ignoring: !isCurrent,
                child: Opacity(
                  opacity: opacity.clamp(0.0, 1.0),
                  child: Transform.translate(
                    offset: Offset(dx, 0),
                    child: Transform.scale(
                      scale: scale,
                      child: ArchiveMotionScope(
                        animation: _tabClocks[i],
                        child: RepaintBoundary(child: widget.children[i]),
                      ),
                    ),
                  ),
                ),
              ),
            );
          }),
        );
      },
    );
  }
}

/// Frosted archival bottom sheet with blur backdrop.
Future<T?> showArchiveSheet<T>({
  required BuildContext context,
  required WidgetBuilder builder,
}) {
  return showModalBottomSheet<T>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    barrierColor: Colors.black.withValues(alpha: 0.36),
    builder: (ctx) => BackdropFilter(
      filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
      child: builder(ctx),
    ),
  );
}

/// 3D Physical Book-Opening Route Transition (GPU-baked 60/120fps):
/// - Always keeps [page] mounted inside a [RepaintBoundary] from t=0 so async
///   init never stalls and fading uses compositor alpha (zero per-frame repaint).
/// - Pre-bakes the entire book cover card (cover + ClipRRect + spine highlight +
///   static shadow) into ONE [RepaintBoundary] GPU texture so every frame is a
///   single matrix multiply with zero per-frame blur recomputation.
/// - Uses [paperColor] directly (`scaffoldBackgroundColor` of current theme).
/// - Unhurried 3-stage physical choreography (960ms):
///   1. 0.00 -> 0.34 (~325ms): Cover glides upright & scales into center.
///   2. 0.34 -> 0.56 (~210ms): Cover pauses with a subtle breathing lift so the
///      user can clearly appreciate the cover.
///   3. 0.56 -> 0.96 (~385ms): Cover swings smoothly open around its left spine
///      as the already-rendered reader content emerges underneath.
PageRoute<T> bookOpenRoute<T>({
  required Widget page,
  required Widget cover,
  required Color paperColor,
}) {
  return PageRouteBuilder<T>(
    opaque: true,
    transitionDuration: const Duration(milliseconds: 960),
    reverseTransitionDuration: const Duration(milliseconds: 300),
    pageBuilder: (context, animation, secondaryAnimation) => ArchiveMotionScope(
      animation: animation,
      child: RepaintBoundary(child: page),
    ),
    transitionsBuilder: (context, animation, secondaryAnimation, child) {
      if (animation.status == AnimationStatus.reverse) {
        final rev = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
        );
        return FadeTransition(
          opacity: rev,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.96, end: 1.0).animate(rev),
            child: child,
          ),
        );
      }

      // Compositor-only FadeTransition for reader (no per-frame saveLayer churn)
      final readerFade = CurvedAnimation(
        parent: animation,
        curve: const Interval(0.58, 0.94, curve: Curves.easeOut),
      );

      // Pre-bake the entire static cover book card (shadow + rounded clip +
      // cover + spine crease) into a single GPU texture ONCE.
      final screen = MediaQuery.sizeOf(context);
      final baseW = (screen.width * 0.58).clamp(190.0, 270.0);
      final baseH = baseW / 0.70;
      final bakedCoverCard = RepaintBoundary(
        child: Container(
          width: baseW,
          height: baseH,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(6),
            boxShadow: const [
              BoxShadow(
                color: Color(0x36000000),
                blurRadius: 18,
                offset: Offset(4, 10),
              ),
            ],
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Stack(
              fit: StackFit.expand,
              children: [
                cover,
                const Positioned(
                  left: 0,
                  top: 0,
                  bottom: 0,
                  width: 10,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0x33000000),
                          Color(0x1AFFFFFF),
                          Color(0x00000000),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      );

      return Stack(
        fit: StackFit.expand,
        children: [
          // 1. Theme-matched backdrop (no Opacity saveLayer — color alpha only)
          AnimatedBuilder(
            animation: animation,
            builder: (context, _) {
              final t = animation.value;
              final a = Curves.easeOut.transform((t / 0.22).clamp(0.0, 1.0));
              return ColoredBox(color: paperColor.withValues(alpha: a));
            },
          ),
          // 2. Reader always mounted from t=0, compositor-faded as cover opens
          AnimatedBuilder(
            animation: animation,
            child: FadeTransition(opacity: readerFade, child: child),
            builder: (context, fadedReader) => IgnorePointer(
              ignoring: animation.value < 0.86,
              child: fadedReader,
            ),
          ),
          // 3. GPU-cached cover card: turn -> showcase pause -> left-spine open
          AnimatedBuilder(
            animation: animation,
            child: bakedCoverCard,
            builder: (context, card) {
              final t = animation.value;
              if (t >= 0.97) return const SizedBox.shrink();

              // Stage 1 (0.00 -> 0.34): Glide from shelf angle to upright center
              final turnT = Curves.easeOutCubic.transform(
                (t / 0.34).clamp(0.0, 1.0),
              );
              // Stage 2 (0.34 -> 0.56): Showcase pause with gentle breathing lift
              final holdT = Curves.easeInOutSine.transform(
                ((t - 0.34) / 0.22).clamp(0.0, 1.0),
              );
              // Stage 3 (0.56 -> 0.96): Unhurried left-spine page-open swing
              final flipT = Curves.easeInOutCubic.transform(
                ((t - 0.56) / 0.40).clamp(0.0, 1.0),
              );

              final coverAlpha = t < 0.78
                  ? Curves.easeOut.transform((t / 0.14).clamp(0.0, 1.0))
                  : (1.0 -
                      Curves.easeIn
                          .transform(((t - 0.78) / 0.18).clamp(0.0, 1.0)));
              if (coverAlpha <= 0.001) return const SizedBox.shrink();

              final scale = 0.78 + 0.22 * turnT + 0.035 * holdT + 0.075 * flipT;

              final outerTurn = Matrix4.identity()
                ..setEntry(3, 2, 0.0012)
                ..rotateY(-0.22 * (1.0 - turnT));
              final innerFlip = Matrix4.identity()
                ..setEntry(3, 2, 0.0014)
                ..rotateY(-math.pi * 0.60 * flipT);

              return IgnorePointer(
                child: Center(
                  child: Opacity(
                    opacity: coverAlpha.clamp(0.0, 1.0),
                    child: Transform.scale(
                      scale: scale,
                      child: Transform(
                        alignment: Alignment.center,
                        transform: outerTurn,
                        child: Transform(
                          alignment: Alignment.centerLeft,
                          transform: innerFlip,
                          child: card,
                        ),
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ],
      );
    },
  );
}
