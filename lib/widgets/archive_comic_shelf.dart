import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';
import 'package:flutter/rendering.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import 'comic_image.dart';

/// Exact geometric constants from `Wenku8_Flutter/lib/archive_shelf_geometry.dart`.
abstract final class ArchiveShelfGeometry {
  static const maxViewportWidth = 520.0;
  static const depthX = 0.66;
  static const depthY = -0.30;
  static const rowStep = 2.5;

  static double spineFor(double width) => (width * 0.043).clamp(14.0, 18.0);
  static double pitchFor(double width) => spineFor(width) + 11.0;
  static double coverFor(double width) => (width * 0.32).clamp(100.0, 128.0);
  static double bodyHeight(double cover) => (cover - 20) * 166 / 118 + 54;
  static double footprint(double spine, double cover) => spine + cover * depthX;
  static double pullDistance(double cover) => cover * 0.84;
  static double baseY(double cover, double height) =>
      -cover * depthY + height * 0.60 + 12;
  static double rowHeight(double cover, double height) =>
      baseY(cover, height) + height + 60;

  static double railY(double distance) {
    final d = distance.clamp(-7.0, 7.0);
    return d * rowStep + d * d * 0.45;
  }

  static Offset origin(double cover, double height, double weight) {
    final pull = pullDistance(cover) * weight * (1.24 - 0.24 * weight);
    final lift = weight * weight * (3 - 2 * weight);
    return Offset(
      -pull * depthX,
      baseY(cover, height) - pull * depthY - height * 0.60 * lift,
    );
  }
}

/// Exact detent physics from `Wenku8_Flutter/lib/archive_scroll_simulation.dart`.
class ArchiveScrollSimulation extends Simulation {
  ArchiveScrollSimulation({
    required double position,
    required double velocity,
    required double pitch,
    double minimumVelocity = 50,
    super.tolerance,
  }) : assert(pitch > 0) {
    final speed = velocity.abs();
    final directional = speed >= minimumVelocity;
    final release = directional ? velocity : 0.0;
    var destination =
        ((position + release / _dragRate) / pitch).round() * pitch;
    if (directional &&
        (destination - position) * release.sign < speed / _omega) {
      final runway = position + release / _omega;
      destination =
          (release > 0 ? (runway / pitch).ceil() : (runway / pitch).floor()) *
              pitch;
    }
    target = destination;
    final handoffSpeed = pitch * 4;
    coastDuration = speed > handoffSpeed && directional
        ? math.log(speed / handoffSpeed) / _dragRate
        : 0;
    _coast = FrictionSimulation(math.exp(-_dragRate), position, release);
    _handoffPosition = _coast.x(coastDuration);
    _handoffVelocity = _coast.dx(coastDuration);
    _landingDuration =
        directional ? 3 * (target - _handoffPosition) / _handoffVelocity : 0;
    _restDetent = SpringSimulation(
      const SpringDescription(
        mass: 1,
        stiffness: _omega * _omega,
        damping: 2 * _omega,
      ),
      position,
      target,
      0,
      snapToEnd: true,
      tolerance: Tolerance(
        distance: math.min(tolerance.distance, 0.01),
        velocity: math.min(tolerance.velocity, 0.1),
      ),
    );
  }

  static const _dragRate = 4.4;
  static const _omega = 12.0;
  late final double target;
  late final double coastDuration;
  late final FrictionSimulation _coast;
  late final double _handoffPosition, _handoffVelocity, _landingDuration;
  late final SpringSimulation _restDetent;

  double _remaining(double time) =>
      (1 - (time - coastDuration) / _landingDuration).clamp(0.0, 1.0);

  @override
  double x(double time) {
    if (_landingDuration == 0) return _restDetent.x(time);
    if (time < coastDuration) return _coast.x(time);
    final remaining = _remaining(time);
    return target -
        (target - _handoffPosition) * remaining * remaining * remaining;
  }

  @override
  double dx(double time) {
    if (_landingDuration == 0) return _restDetent.dx(time);
    if (time < coastDuration) return _coast.dx(time);
    final remaining = _remaining(time);
    return _handoffVelocity * remaining * remaining;
  }

  @override
  bool isDone(double time) => _landingDuration == 0
      ? _restDetent.isDone(time)
      : time >= coastDuration + _landingDuration;
}

/// Exact vertical spine title from `Wenku8_Flutter/lib/archive_spine_title.dart`.
List<String> _archiveSpineRuns(String title) {
  final runs = <String>[];
  var latin = '';
  void flush() {
    if (latin.trim().isNotEmpty) runs.add(latin.trim());
    latin = '';
  }

  for (final glyph in title.characters) {
    if (RegExp(r'^[\x20-\x7e]+$').hasMatch(glyph)) {
      latin += glyph;
    } else {
      flush();
      runs.add(glyph);
    }
  }
  flush();
  return runs;
}

class _ArchiveSpineTitle extends StatelessWidget {
  const _ArchiveSpineTitle(this.title);
  final String title;

  @override
  Widget build(BuildContext context) {
    final runs = _archiveSpineRuns(title);
    const style = TextStyle(
      fontSize: 9,
      height: 1.08,
      fontWeight: FontWeight.w600,
    );
    return FittedBox(
      fit: BoxFit.scaleDown,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final run in runs.take(7))
            RegExp(r'^[\x20-\x7e]+$').hasMatch(run)
                ? RotatedBox(
                    quarterTurns: 1,
                    child: Text(
                      run.characters.length > 24
                          ? '${run.characters.take(23)}…'
                          : run,
                      maxLines: 1,
                      style: style,
                    ),
                  )
                : Text(run, style: style, textAlign: TextAlign.center),
          if (runs.length > 7) const Text('…', style: style),
        ],
      ),
    );
  }
}

/// 100% faithful port of `Wenku8_Flutter/lib/archive_wave.dart` (`ArchiveFileCarousel`).
/// Zero widget rebuilds per scroll pixel — all 3D projection, wave lift,
/// floor shadows, top caps, and hit testing run inside `RenderBox`es.
class ArchiveComicShelf extends StatefulWidget {
  const ArchiveComicShelf({
    super.key,
    required this.comics,
    required this.onOpen,
    this.onLongPress,
    this.heroPrefix = 'shelf3d',
    this.repeatFill = true,
    this.showChrome = true,
    this.initialIndex = 0,
    this.flatMode = false,
    this.showSourceLabel = false,
  });

  final List<ComicSummary> comics;
  final ValueChanged<ComicSummary> onOpen;
  final ValueChanged<ComicSummary>? onLongPress;
  final String heroPrefix;
  final bool repeatFill;
  final bool showChrome;
  final int initialIndex;
  final bool flatMode;
  final bool showSourceLabel;

  @override
  State<ArchiveComicShelf> createState() => _ArchiveComicShelfState();
}

class _ArchiveComicShelfState extends State<ArchiveComicShelf> {
  ScrollController? _scroll;
  late final _WavePose _pose;
  late final ValueNotifier<int> _active;
  int? _targetIndex;
  int _command = 0;
  bool _reduced = false;
  bool _hapticGesture = false;
  int? _lastDetent;

  @override
  void initState() {
    super.initState();
    final initialIndex = widget.comics.isEmpty
        ? 0
        : widget.initialIndex.clamp(0, widget.comics.length - 1).toInt();
    _pose = _WavePose(
      widget.comics.length,
      initialIndex.toDouble(),
      repeatFill: widget.repeatFill,
    );
    _active = ValueNotifier<int>(initialIndex);
  }

  @override
  void didUpdateWidget(covariant ArchiveComicShelf oldWidget) {
    super.didUpdateWidget(oldWidget);
    final repeatChanged = oldWidget.repeatFill != widget.repeatFill;
    final oldIndex = oldWidget.comics.isEmpty
        ? 0
        : ((_pose.logicalFocus.round() % oldWidget.comics.length) +
                oldWidget.comics.length) %
            oldWidget.comics.length;
    final oldKey =
        oldWidget.comics.isEmpty ? null : oldWidget.comics[oldIndex].uniqueKey;
    _pose.repeatFill = widget.repeatFill;
    _pose.count = widget.comics.length;
    if (repeatChanged) {
      final nextIndex =
          widget.comics.indexWhere((c) => c.uniqueKey == oldKey);
      _pose.move(nextIndex < 0 ? 0 : nextIndex.toDouble());
      _command++;
      _targetIndex = null;
      _hapticGesture = false;
      if (_scroll?.hasClients == true) {
        _scroll!.jumpTo(_pose.logicalFocus * _pose.pitch);
      }
    } else {
      _pose.move(_pose.logicalFocus);
    }
    _active.value = _pose.logicalFocus.round();
  }

  void _scrolled() {
    if (_scroll?.hasClients != true) return;
    _pose.move(_scroll!.offset / _pose.pitch);
    final lane = _pose.logicalFocus.round();
    if (_active.value != lane) {
      _active.value = lane;
    }
    if (!_hapticGesture || widget.comics.length < 2) return;
    final previous = _lastDetent ?? lane;
    final focus = _pose.logicalFocus;
    final crossed = focus > previous
        ? (focus + 0.12).floor()
        : focus < previous
            ? (focus - 0.12).ceil()
            : previous;
    if (crossed == previous) return;
    _lastDetent = crossed;
    WenkuHaptics.tap();
  }

  void _tap(int slotIndex) {
    if ((_pose.focus - slotIndex).abs() < 0.03 &&
        _scroll?.position.isScrollingNotifier.value == false) {
      _open(slotIndex);
    } else {
      unawaited(_centre(_pose.logicalLane(slotIndex)));
    }
  }

  Future<void> _centre(int index) async {
    if (widget.comics.length < 2 || _scroll?.hasClients != true) return;
    if (!widget.repeatFill) index = index.clamp(0, widget.comics.length - 1);
    if ((_scroll!.offset - index * _pose.pitch).abs() < 0.01) return;
    final command = ++_command;
    _targetIndex = index;
    if (!_hapticGesture) _lastDetent = _pose.logicalFocus.round();
    _hapticGesture = true;
    final target = index * _pose.pitch;
    if (_reduced) {
      _scroll!.jumpTo(target);
    } else {
      await _scroll!.animateTo(
        target,
        duration: NovelMotion.enter,
        curve: const Cubic(0.2, 1.06, 0.35, 1),
      );
    }
    if (mounted && command == _command) {
      _targetIndex = null;
      _hapticGesture = false;
    }
  }

  void _step(int delta) =>
      unawaited(_centre((_targetIndex ?? _active.value) + delta));

  void _open(int slotIndex) {
    if (widget.comics.isEmpty) return;
    WenkuHaptics.light();
    _command++;
    _targetIndex = null;
    _hapticGesture = false;
    if (_scroll?.hasClients == true) {
      final pos = _scroll!.position;
      if (pos is ScrollPositionWithSingleContext) {
        pos.goIdle();
      }
    }
    final comic = widget.comics[_pose.bookIndex(slotIndex)];
    widget.onOpen(comic);
  }

  @override
  void dispose() {
    _scroll?.removeListener(_scrolled);
    _scroll?.dispose();
    _pose.dispose();
    _active.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.comics.isEmpty) return const SizedBox.shrink();
    if (widget.flatMode) {
      return _FlatComicCarousel(
        comics: widget.comics,
        onOpen: widget.onOpen,
        onLongPress: widget.onLongPress,
        heroPrefix: widget.heroPrefix,
        showChrome: widget.showChrome,
      );
    }
    _reduced = MediaQuery.disableAnimationsOf(context);
    final count = widget.comics.length;

    return LayoutBuilder(
      builder: (context, constraints) {
        final width = math.min(
          constraints.maxWidth,
          ArchiveShelfGeometry.maxViewportWidth,
        );
        final spine = _WavePose.spineFor(width);
        final pitch = _WavePose.pitchFor(width);
        final cover = _WavePose.coverFor(width);
        final height = ArchiveShelfGeometry.bodyHeight(cover);
        _pose.configure(width, pitch);
        _scroll ??= ScrollController(
          initialScrollOffset: _pose.logicalFocus * pitch,
          keepScrollOffset: false,
        )..addListener(_scrolled);
        final rowHeight = ArchiveShelfGeometry.rowHeight(cover, height);
        final dark = Theme.of(context).brightness == Brightness.dark;
        final scheme = Theme.of(context).colorScheme;

        return Center(
          child: SizedBox(
            width: width,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  height: rowHeight,
                  child: NotificationListener<ScrollNotification>(
                    onNotification: (notification) {
                      if (notification is ScrollStartNotification &&
                          notification.dragDetails != null) {
                        _targetIndex = null;
                        _command++;
                        _hapticGesture = true;
                        _lastDetent = _pose.logicalFocus.round();
                      } else if (notification is ScrollStartNotification &&
                          _targetIndex != null) {
                        _hapticGesture = true;
                      } else if (notification is ScrollEndNotification) {
                        _hapticGesture = false;
                      }
                      return false;
                    },
                    child: Scrollable(
                      controller: _scroll,
                      axisDirection: AxisDirection.right,
                      physics: count == 1
                          ? const NeverScrollableScrollPhysics()
                          : _ArchiveSnapPhysics(pose: _pose),
                      viewportBuilder: (context, offset) => _ShelfRow(
                        offset: offset,
                        pose: _pose,
                        spine: spine,
                        cover: cover,
                        height: height,
                        dark: dark,
                        children: [
                          for (var i = 0; i < _pose.poolCount; i++)
                            _volume(
                              context,
                              widget.comics[_pose.bookIndex(i)],
                              i,
                              spine,
                              cover,
                              height,
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                if (widget.showChrome)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    child: ValueListenableBuilder<int>(
                      valueListenable: _active,
                      builder: (context, rawIndex, _) {
                        final idx = ((rawIndex % count) + count) % count;
                        final comic = widget.comics[idx];
                        return GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () => _open(_pose.focus.round()),
                          onLongPress: widget.onLongPress == null
                              ? null
                              : () {
                                  WenkuHaptics.medium();
                                  widget.onLongPress!(comic);
                                },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        comic.title,
                                        maxLines: 2,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 17,
                                          height: 1.35,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        comic.subtitle.isNotEmpty
                                            ? comic.subtitle
                                            : ArchiveDesign.comicCode(comic.id),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12,
                                          height: 1.4,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ArchiveIcon.symbol(
                                  ArchiveSymbol.external,
                                  size: 20,
                                  color: scheme.onSurface,
                                ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                if (widget.showChrome && count > 1)
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 14),
                    child: ValueListenableBuilder<int>(
                      valueListenable: _active,
                      builder: (context, rawIndex, _) {
                        final idx = ((rawIndex % count) + count) % count;
                        final canPrev = widget.repeatFill || rawIndex > 0;
                        final canNext =
                            widget.repeatFill || rawIndex < count - 1;
                        return Row(
                          children: [
                            const Spacer(),
                            IconButton(
                              tooltip: '上一份档案',
                              visualDensity: VisualDensity.compact,
                              onPressed: canPrev ? () => _step(-1) : null,
                              icon: ArchiveIcon.symbol(
                                ArchiveSymbol.back,
                                size: 13,
                                color: canPrev
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant
                                        .withValues(alpha: 0.35),
                              ),
                            ),
                            Text(
                              '${(idx + 1).toString().padLeft(2, '0')} / ${count.toString().padLeft(2, '0')}',
                              style: ArchiveDesign.codeStyle(context),
                            ),
                            IconButton(
                              tooltip: '下一份档案',
                              visualDensity: VisualDensity.compact,
                              onPressed: canNext ? () => _step(1) : null,
                              icon: ArchiveIcon.symbol(
                                ArchiveSymbol.forward,
                                size: 13,
                                color: canNext
                                    ? scheme.onSurface
                                    : scheme.onSurfaceVariant
                                        .withValues(alpha: 0.35),
                              ),
                            ),
                          ],
                        );
                      },
                    ),
                  ),
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _volume(
    BuildContext context,
    ComicSummary comic,
    int slotIndex,
    double spine,
    double cover,
    double height,
  ) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final number = _pose.bookIndex(slotIndex) + 1;
    void tap() => _tap(slotIndex);
    final hairline = ArchiveDesign.hairlineOf(context);
    final spineColor =
        dark ? ArchiveDesign.darkRaised : const Color(0xFFF2F0E9);
    final coverColor = dark ? ArchiveDesign.darkSurface : ArchiveDesign.milk;

    return _BookVolume(
      key: ValueKey('archive-slot-$slotIndex'),
      pose: _pose,
      index: slotIndex,
      spine: spine,
      cover: cover,
      height: height,
      dark: dark,
      label: comic.title,
      direction: Directionality.of(context),
      onTap: tap,
      children: [
        // 1. Spine face
        ExcludeSemantics(
          child: RepaintBoundary(
            child: GestureDetector(
              onTap: tap,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: spineColor,
                  border: Border.all(color: hairline, width: 0.6),
                ),
                child: Padding(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 1, vertical: 9),
                  child: MediaQuery.withNoTextScaling(
                    child: Column(
                      children: [
                        FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            number.toString().padLeft(2, '0'),
                            style: ArchiveDesign.codeStyle(context),
                          ),
                        ),
                        const SizedBox(height: 10),
                        Expanded(
                          child: Center(
                            child: _ArchiveSpineTitle(comic.title),
                          ),
                        ),
                        const SizedBox(height: 6),
                        Container(
                          width: 6,
                          height: 6,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            border: Border.all(
                              color: Theme.of(context)
                                  .colorScheme
                                  .onSurfaceVariant,
                              width: 0.85,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
        // 2. Projected front cover face
        ExcludeSemantics(
          child: RepaintBoundary(
            child: GestureDetector(
              onTap: tap,
              onLongPress: widget.onLongPress == null
                  ? null
                  : () {
                      WenkuHaptics.medium();
                      widget.onLongPress!(comic);
                    },
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: coverColor,
                  border: Border.all(color: hairline, width: 0.6),
                ),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(10, 9, 10, 8),
                  child: Column(
                    children: [
                      Align(
                        alignment: Alignment.centerLeft,
                        child: widget.showSourceLabel
                            ? Text(
                                ComicSourceManager.instance
                                        .find(comic.sourceKey)
                                        ?.name ??
                                    ((comic.isLocal ||
                                            comic.sourceKey == 'local')
                                        ? '本地导入'
                                        : comic.sourceKey),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w600,
                                  letterSpacing: 0.2,
                                  color: Theme.of(context)
                                      .colorScheme
                                      .onSurfaceVariant,
                                ),
                              )
                            : Text(
                                'NO.${number.toString().padLeft(3, '0')}',
                                style: ArchiveDesign.codeStyle(context),
                              ),
                      ),
                      const SizedBox(height: 7),
                      Expanded(
                        child: _LazyArchiveCover(
                          comic: comic,
                          pose: _pose,
                          index: slotIndex,
                          width: cover - 20,
                          height: (cover - 20) * 166 / 118,
                          heroTag: '${widget.heroPrefix}::${comic.uniqueKey}',
                        ),
                      ),
                      if (widget.showChrome) ...[
                        const SizedBox(height: 4),
                        Align(
                          alignment: Alignment.centerLeft,
                          child: Text(
                            ArchiveDesign.comicCode(comic.id),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: ArchiveDesign.codeStyle(context),
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// Only mounts actual cover image widgets for the crest and its 2 immediate neighbors
/// (`abs <= 1`), keeping scroll smooth at 120fps even with dozens of volumes.
class _LazyArchiveCover extends StatefulWidget {
  const _LazyArchiveCover({
    required this.comic,
    required this.pose,
    required this.index,
    required this.width,
    required this.height,
    required this.heroTag,
  });

  final ComicSummary comic;
  final _WavePose pose;
  final int index;
  final double width;
  final double height;
  final Object heroTag;

  @override
  State<_LazyArchiveCover> createState() => _LazyArchiveCoverState();
}

class _LazyArchiveCoverState extends State<_LazyArchiveCover> {
  bool get _near => (widget.pose.focus.round() - widget.index).abs() <= 2;
  bool get _focused => widget.pose.focus.round() == widget.index;
  late bool _lastNear;
  late bool _lastFocused;

  @override
  void initState() {
    super.initState();
    _lastNear = _near;
    _lastFocused = _focused;
    widget.pose.addListener(_changed);
  }

  @override
  void didUpdateWidget(covariant _LazyArchiveCover oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.pose != widget.pose) {
      oldWidget.pose.removeListener(_changed);
      widget.pose.addListener(_changed);
    }
    _lastNear = _near;
    _lastFocused = _focused;
  }

  void _changed() {
    if (_near == _lastNear && _focused == _lastFocused) return;
    setState(() {
      _lastNear = _near;
      _lastFocused = _focused;
    });
  }

  @override
  void dispose() {
    widget.pose.removeListener(_changed);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_near) {
      return ColoredBox(
        color: Theme.of(context).colorScheme.surfaceContainer,
        child: const SizedBox.expand(),
      );
    }
    return Align(
      alignment: Alignment.topCenter,
      child: SizedBox(
        width: widget.width,
        height: widget.height,
        child: HeroMode(
          enabled: _focused,
          child: Hero(
            tag: widget.heroTag,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(2),
              child: ComicImage(
                sourceKey: widget.comic.sourceKey,
                urlOrPath: widget.comic.cover,
                comicId: widget.comic.id,
                isLocal: widget.comic.isLocal,
                isThumbnail: true,
                width: widget.width,
                height: widget.height,
                fit: BoxFit.cover,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ArchiveSnapPhysics extends ScrollPhysics {
  const _ArchiveSnapPhysics({
    required this.pose,
    super.parent = const ClampingScrollPhysics(),
  });
  final _WavePose pose;

  @override
  _ArchiveSnapPhysics applyTo(ScrollPhysics? ancestor) =>
      _ArchiveSnapPhysics(pose: pose, parent: buildParent(ancestor));

  @override
  double adjustPositionForNewDimensions({
    required ScrollMetrics oldPosition,
    required ScrollMetrics newPosition,
    required bool isScrolling,
    required double velocity,
  }) {
    if (!oldPosition.hasViewportDimension ||
        oldPosition.viewportDimension <= 0) {
      return newPosition.pixels.clamp(
        newPosition.minScrollExtent,
        newPosition.maxScrollExtent,
      );
    }
    final focus =
        newPosition.pixels / _WavePose.pitchFor(oldPosition.viewportDimension);
    if (!isScrolling &&
        oldPosition.viewportDimension != newPosition.viewportDimension) {
      pose.holdLayoutFocus = true;
    }
    return (focus * _WavePose.pitchFor(newPosition.viewportDimension)).clamp(
      newPosition.minScrollExtent,
      newPosition.maxScrollExtent,
    );
  }

  @override
  Simulation? createBallisticSimulation(
    ScrollMetrics position,
    double velocity,
  ) {
    if (pose.holdLayoutFocus && velocity == 0) {
      pose.holdLayoutFocus = false;
      return null;
    }
    pose.holdLayoutFocus = false;
    if (position.outOfRange) {
      return super.createBallisticSimulation(position, velocity);
    }
    final pitch = _WavePose.pitchFor(position.viewportDimension);
    final simulation = ArchiveScrollSimulation(
      position: position.pixels,
      velocity: velocity,
      pitch: pitch,
      minimumVelocity: minFlingVelocity,
      tolerance: toleranceFor(position),
    );
    if ((simulation.target - position.pixels).abs() < 0.01 && velocity == 0) {
      return null;
    }
    return simulation;
  }
}

class _WavePose extends ChangeNotifier {
  _WavePose(
    this._count,
    this.logicalFocus, {
    required bool repeatFill,
  }) : _repeatFill = repeatFill;

  int _count;
  bool _repeatFill;
  bool get repeatFill => _repeatFill;
  set repeatFill(bool value) {
    if (_repeatFill == value) return;
    _repeatFill = value;
    revision++;
  }

  int revision = 0;
  int get count => _count;
  set count(int value) {
    if (_count == value) return;
    _count = value;
    revision++;
  }

  double logicalFocus;
  double viewport = 340;
  double pitch = pitchFor(340);
  bool _configured = false;
  int edgeSlots = 15;
  bool holdLayoutFocus = false;

  double get focus => count < 2
      ? 0
      : repeatFill
          ? edgeSlots + ((logicalFocus % count) + count) % count
          : logicalFocus;

  int get poolCount => count < 2 || !repeatFill ? count : count + edgeSlots * 2;

  int bookIndex(int slot) => count < 2
      ? 0
      : repeatFill
          ? (((slot - edgeSlots) % count) + count) % count
          : slot.clamp(0, count - 1);

  int logicalLane(int slot) => count < 2
      ? 0
      : repeatFill
          ? (logicalFocus / count).floor() * count + slot - edgeSlots
          : slot.clamp(0, count - 1);

  static const depthX = ArchiveShelfGeometry.depthX;
  static const depthY = ArchiveShelfGeometry.depthY;
  static const radius = 1.48;

  static double spineFor(double width) => ArchiveShelfGeometry.spineFor(width);
  static double pitchFor(double width) => ArchiveShelfGeometry.pitchFor(width);
  static double coverFor(double width) => ArchiveShelfGeometry.coverFor(width);
  static double footprint(double spine, double cover) =>
      ArchiveShelfGeometry.footprint(spine, cover);
  static double pullDistance(double cover) =>
      ArchiveShelfGeometry.pullDistance(cover);
  static double baseY(double cover, double height) =>
      ArchiveShelfGeometry.baseY(cover, height);

  void configure(double width, double nextPitch) {
    if (_configured && viewport == width && pitch == nextPitch) return;
    _configured = true;
    viewport = width;
    pitch = nextPitch;
    final cover = coverFor(width);
    edgeSlots = ((width / 2 +
                    footprint(spineFor(width), cover) +
                    pullDistance(cover) * depthX) /
                pitch)
            .ceil() +
        2;
    revision++;
  }

  void move(double next, {bool notify = true}) {
    if (count < 2) next = 0;
    if (!repeatFill && count > 1) next = next.clamp(0, count - 1).toDouble();
    if ((logicalFocus - next).abs() < 0.000001) return;
    logicalFocus = next;
    revision++;
    if (notify) notifyListeners();
  }

  double railY(int slot) => ArchiveShelfGeometry.railY(slot - focus);

  double weight(int index) {
    final distance = (index - focus).abs();
    if (distance >= radius) return 0;
    final value = math.cos(distance / radius * math.pi / 2);
    return value * value;
  }
}

class _ShelfRow extends MultiChildRenderObjectWidget {
  const _ShelfRow({
    required this.offset,
    required this.pose,
    required this.spine,
    required this.cover,
    required this.height,
    required this.dark,
    required super.children,
  });

  final ViewportOffset offset;
  final _WavePose pose;
  final double spine, cover, height;
  final bool dark;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      ArchiveShelfSceneRender._(offset, pose, spine, cover, height, dark);

  @override
  void updateRenderObject(
    BuildContext context,
    ArchiveShelfSceneRender renderObject,
  ) =>
      renderObject._update(offset, pose, spine, cover, height, dark);
}

class _ShelfParentData extends ContainerBoxParentData<RenderBox> {}

class ArchiveShelfSceneRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _ShelfParentData> {
  ArchiveShelfSceneRender._(
    this._scrollOffset,
    this._pose,
    this._spine,
    this._cover,
    this._height,
    this._dark,
  );

  ViewportOffset _scrollOffset;
  _WavePose _pose;
  double _spine, _cover, _height;
  bool _dark;
  final _boxes = <RenderBox>[];
  final _x = <double>[];
  final _clipLayer = LayerHandle<ClipRectLayer>();

  Path? _floorPath;
  Paint? _floorPaint;

  int _visibleRevision = -1;
  List<int> _visibleSlots = const [];

  Rect get _viewport => Offset.zero & size;

  Offset _offset(int i) =>
      Offset(_x[i] - _pose.focus * _pose.pitch, _pose.railY(i));

  List<int> get _visible {
    if (_visibleRevision == _pose.revision) return _visibleSlots;
    _visibleRevision = _pose.revision;
    return _visibleSlots = [
      for (var i = 0; i < _boxes.length; i++)
        if (_viewport.overlaps(_boxes[i].paintBounds.shift(_offset(i)))) i,
    ];
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ShelfParentData) {
      child.parentData = _ShelfParentData();
    }
  }

  void _update(
    ViewportOffset offset,
    _WavePose pose,
    double spine,
    double cover,
    double height,
    bool dark,
  ) {
    final geometryChanged = _scrollOffset != offset ||
        _pose != pose ||
        _spine != spine ||
        _cover != cover ||
        _height != height;
    final inkChanged = _dark != dark;
    final surfaceChanged = _spine != spine || _cover != cover || inkChanged;
    _scrollOffset = offset;
    if (_pose != pose) {
      if (attached) _pose.removeListener(_changed);
      _pose = pose;
      if (attached) _pose.addListener(_changed);
    }
    _spine = spine;
    _cover = cover;
    _height = height;
    _dark = dark;
    if (surfaceChanged) {
      _floorPath = null;
      _floorPaint = null;
    }
    if (geometryChanged) {
      _visibleRevision = -1;
      markNeedsLayout();
    } else if (inkChanged) {
      markNeedsPaint();
    }
  }

  void _changed() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pose.addListener(_changed);
  }

  @override
  void detach() {
    _pose.removeListener(_changed);
    super.detach();
  }

  @override
  void performLayout() {
    _visibleRevision = -1;
    size = constraints.biggest;
    _scrollOffset.applyViewportDimension(size.width);
    for (var attempt = 0; attempt < 3; attempt++) {
      if (_scrollOffset.applyContentDimensions(
        _pose.count < 2 || !_pose.repeatFill ? 0 : double.negativeInfinity,
        _pose.count < 2
            ? 0
            : _pose.repeatFill
                ? double.infinity
                : (_pose.count - 1) * _pose.pitch,
      )) {
        break;
      }
    }
    _pose.move(_scrollOffset.pixels / _pose.pitch, notify: false);
    _boxes.clear();
    _x.clear();
    final start = _pose.viewport / 2 -
        _WavePose.footprint(_spine, _cover) / 2 +
        _WavePose.pullDistance(_cover) * _WavePose.depthX;
    var child = firstChild;
    while (child != null) {
      child.layout(BoxConstraints.tight(Size(_spine + _cover, size.height)));
      _x.add(start + _boxes.length * _pose.pitch);
      _boxes.add(child);
      child = childAfter(child);
    }
  }

  void _floor(Canvas canvas, Offset offset, List<int> visible) {
    if (_floorPath == null) {
      final depth = Offset(
        _cover * _WavePose.depthX,
        _cover * _WavePose.depthY,
      );
      const tail = Offset(-10, 10);
      final front = Offset(_spine, 1.4);
      _floorPath = Path()
        ..addPolygon([
          Offset.zero,
          front,
          front + depth,
          depth,
          depth + tail,
          tail,
        ], true);
      final ink = _dark ? ArchiveDesign.milk : const Color(0xFF8A806B);
      _floorPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topRight,
          end: Alignment.bottomLeft,
          colors: [ink.withValues(alpha: 0.10), ink.withValues(alpha: 0)],
        ).createShader(_floorPath!.getBounds());
    }
    for (final i in visible) {
      final origin = offset +
          _offset(i) +
          Offset(0, _WavePose.baseY(_cover, _height) + _height);
      canvas.save();
      canvas.translate(origin.dx, origin.dy);
      canvas.drawPath(_floorPath!, _floorPaint!);
      canvas.restore();
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    final visible = _visible;
    _clipLayer.layer = context.pushClipRect(
      needsCompositing,
      offset,
      _viewport,
      (context, offset) {
        _floor(context.canvas, offset, visible);
        for (final i in visible) {
          context.paintChild(_boxes[i], offset + _offset(i));
        }
      },
      oldLayer: _clipLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) {
    for (final i in _visible.reversed) {
      if (result.addWithPaintOffset(
        offset: _offset(i),
        position: position,
        hitTest: (result, position) =>
            _boxes[i].hitTest(result, position: position),
      )) {
        return true;
      }
    }
    return false;
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) {
    final idx = _boxes.indexOf(child);
    if (idx < 0) return;
    final offset = _offset(idx);
    transform.translateByDouble(offset.dx, offset.dy, 0, 1);
  }

  @override
  Rect describeApproximatePaintClip(RenderObject child) => _viewport;

  @override
  void dispose() {
    _clipLayer.layer = null;
    super.dispose();
  }
}

class _BookVolume extends MultiChildRenderObjectWidget {
  const _BookVolume({
    super.key,
    required this.pose,
    required this.index,
    required this.spine,
    required this.cover,
    required this.height,
    required this.dark,
    required this.label,
    required this.direction,
    required this.onTap,
    required super.children,
  });

  final _WavePose pose;
  final int index;
  final double spine, cover, height;
  final bool dark;
  final String label;
  final TextDirection direction;
  final VoidCallback onTap;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      ArchiveBoxDepthRender._(
        pose,
        index,
        spine,
        cover,
        height,
        dark,
        label,
        direction,
        onTap,
      );

  @override
  void updateRenderObject(
    BuildContext context,
    ArchiveBoxDepthRender renderObject,
  ) =>
      renderObject._update(
        pose,
        index,
        spine,
        cover,
        height,
        dark,
        label,
        direction,
        onTap,
      );
}

class _ArchiveCapHitEntry extends BoxHitTestEntry {
  _ArchiveCapHitEntry(super.target, super.localPosition);
}

/// Top, front spine, and projected cover share exact physical vertices.
class ArchiveBoxDepthRender extends RenderBox
    with ContainerRenderObjectMixin<RenderBox, _ShelfParentData> {
  ArchiveBoxDepthRender._(
    this._pose,
    this._index,
    this._spine,
    this._cover,
    this._height,
    this._dark,
    this._label,
    this._direction,
    this._onTap,
  ) {
    _capTap = TapGestureRecognizer(debugOwner: this)..onTap = () => _onTap();
  }

  _WavePose _pose;
  int _index;
  double _spine, _cover, _height;
  bool _dark;
  String _label;
  TextDirection _direction;
  VoidCallback _onTap;
  late final TapGestureRecognizer _capTap;
  final _spineLayer = LayerHandle<TransformLayer>();
  final _coverLayer = LayerHandle<TransformLayer>();

  Path? _capPath;
  Paint? _capFill, _capStroke;

  int _geometryRevision = -1;
  Offset _resolvedOrigin = Offset.zero;
  Matrix4? _resolvedBase, _resolvedCover;
  Path? _resolvedTop;

  double get _openFraction => _pose.weight(_index);
  bool get _selected => _pose.focus.round() == _index;
  double get _footprint => _WavePose.footprint(_spine, _cover);

  Offset get _origin {
    if (_geometryRevision != _pose.revision) {
      _geometryRevision = _pose.revision;
      _resolvedBase = null;
      _resolvedCover = null;
      _resolvedTop = null;
      _resolvedOrigin =
          ArchiveShelfGeometry.origin(_cover, _height, _openFraction);
    }
    return _resolvedOrigin;
  }

  Matrix4 get _base {
    final origin = _origin;
    return _resolvedBase ??= Matrix4.identity()
      ..setEntry(0, 2, _WavePose.depthX)
      ..setEntry(1, 2, _WavePose.depthY)
      ..setEntry(1, 0, 0.10)
      ..setEntry(0, 3, origin.dx)
      ..setEntry(1, 3, origin.dy);
  }

  Matrix4 get _coverTransform {
    final origin = _origin;
    return _resolvedCover ??= Matrix4.identity()
      ..setEntry(0, 0, _WavePose.depthX)
      ..setEntry(1, 0, _WavePose.depthY)
      ..setEntry(0, 3, origin.dx + _spine)
      ..setEntry(1, 3, origin.dy + _spine * 0.10);
  }

  Path get _topPath {
    final origin = _origin;
    final front = Offset(_spine, _spine * 0.10);
    final depth = Offset(_cover * _WavePose.depthX, _cover * _WavePose.depthY);
    return _resolvedTop ??= Path()
      ..addPolygon([
        origin,
        origin + front,
        origin + front + depth,
        origin + depth,
      ], true);
  }

  @override
  void setupParentData(RenderBox child) {
    if (child.parentData is! _ShelfParentData) {
      child.parentData = _ShelfParentData();
    }
  }

  void _update(
    _WavePose pose,
    int index,
    double spine,
    double cover,
    double height,
    bool dark,
    String label,
    TextDirection direction,
    VoidCallback onTap,
  ) {
    _geometryRevision = -1;
    if (_spine != spine || _cover != cover || _dark != dark) {
      _capPath = null;
      _capFill = null;
      _capStroke = null;
    }
    if (_pose != pose) {
      if (attached) _pose.removeListener(_changed);
      _pose = pose;
      if (attached) _pose.addListener(_changed);
    }
    if (_spine != spine || _cover != cover || _height != height) {
      _spine = spine;
      _cover = cover;
      _height = height;
      markNeedsLayout();
    }
    _index = index;
    _dark = dark;
    _label = label;
    _direction = direction;
    _onTap = onTap;
    _changed();
  }

  void _changed() {
    markNeedsPaint();
    markNeedsSemanticsUpdate();
  }

  @override
  void attach(PipelineOwner owner) {
    super.attach(owner);
    _pose.addListener(_changed);
  }

  @override
  void detach() {
    _pose.removeListener(_changed);
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.detach();
  }

  @override
  void performLayout() {
    size = constraints.biggest;
    firstChild!.layout(BoxConstraints.tight(Size(_spine, _height)));
    lastChild!.layout(BoxConstraints.tight(Size(_cover, _height)));
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    _coverLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _coverTransform,
      (context, offset) => context.paintChild(lastChild!, offset),
      oldLayer: _coverLayer.layer,
    );
    if (_capPath == null) {
      final front = Offset(_spine, _spine * 0.10);
      final depth = Offset(
        _cover * _WavePose.depthX,
        _cover * _WavePose.depthY,
      );
      _capPath = Path()
        ..addPolygon([Offset.zero, front, front + depth, depth], true);
      _capFill = Paint()
        ..shader = LinearGradient(
          colors: _dark
              ? [ArchiveDesign.darkRaisedHigh, ArchiveDesign.darkRaised]
              : [const Color(0xFFE3DFD3), ArchiveDesign.milk],
        ).createShader(_capPath!.getBounds());
      _capStroke = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 0.4
        ..color = (_dark ? ArchiveDesign.darkMilk : const Color(0xFF9A927F))
            .withValues(alpha: 0.24);
    }
    final canvas = context.canvas;
    final origin = offset + _origin;
    canvas.save();
    canvas.translate(origin.dx, origin.dy);
    canvas.drawPath(_capPath!, _capFill!);
    canvas.drawPath(_capPath!, _capStroke!);
    canvas.restore();
    _spineLayer.layer = context.pushTransform(
      needsCompositing,
      offset,
      _base,
      (context, offset) => context.paintChild(firstChild!, offset),
      oldLayer: _spineLayer.layer,
    );
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      result.addWithPaintTransform(
        transform: _base,
        position: position,
        hitTest: (result, position) =>
            firstChild!.hitTest(result, position: position),
      ) ||
      result.addWithPaintTransform(
        transform: _coverTransform,
        position: position,
        hitTest: (result, position) =>
            lastChild!.hitTest(result, position: position),
      );

  @override
  bool hitTest(BoxHitTestResult result, {required Offset position}) {
    if (!paintBounds.contains(position)) return false;
    if (hitTestChildren(result, position: position)) {
      result.add(BoxHitTestEntry(this, position));
      return true;
    }
    if (_topPath.contains(position)) {
      result.add(_ArchiveCapHitEntry(this, position));
      return true;
    }
    return false;
  }

  @override
  void handleEvent(PointerEvent event, covariant BoxHitTestEntry entry) {
    if (entry is _ArchiveCapHitEntry && event is PointerDownEvent) {
      _capTap.addPointer(event);
    }
  }

  @override
  void applyPaintTransform(RenderBox child, Matrix4 transform) =>
      transform.multiply(child == firstChild ? _base : _coverTransform);

  @override
  Rect get paintBounds => semanticBounds.inflate(0.5);

  @override
  Rect get semanticBounds {
    final origin = _origin;
    return Rect.fromLTRB(
      origin.dx,
      origin.dy + _cover * _WavePose.depthY,
      origin.dx + _footprint,
      origin.dy + _height + _spine * 0.10,
    );
  }

  @override
  void describeSemanticsConfiguration(SemanticsConfiguration config) {
    super.describeSemanticsConfiguration(config);
    config.isSemanticBoundary = true;
    config.isButton = true;
    config.isSelected = _selected;
    config.label = _label;
    config.textDirection = _direction;
    config.onTap = _onTap;
    config.hint = _selected ? '中心档案，点按打开漫画' : '点按滚动到中心';
  }

  @override
  void dispose() {
    _capTap.dispose();
    _spineLayer.layer = null;
    _coverLayer.layer = null;
    super.dispose();
  }
}

/// Flat horizontal cover carousel matching Wenku8's `_FlatArchiveCarousel`.
class _FlatComicCarousel extends StatefulWidget {
  const _FlatComicCarousel({
    required this.comics,
    required this.onOpen,
    this.onLongPress,
    required this.heroPrefix,
    required this.showChrome,
  });

  final List<ComicSummary> comics;
  final ValueChanged<ComicSummary> onOpen;
  final ValueChanged<ComicSummary>? onLongPress;
  final String heroPrefix;
  final bool showChrome;

  @override
  State<_FlatComicCarousel> createState() => _FlatComicCarouselState();
}

class _FlatComicCarouselState extends State<_FlatComicCarousel> {
  late final PageController _pages = PageController(viewportFraction: 0.54);

  @override
  void dispose() {
    _pages.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      height: widget.showChrome ? 278 : 220,
      child: PageView.builder(
        controller: _pages,
        itemCount: widget.comics.length,
        onPageChanged: (_) => WenkuHaptics.tap(),
        itemBuilder: (context, idx) {
          final comic = widget.comics[idx];
          return Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: GestureDetector(
              onTap: () {
                WenkuHaptics.light();
                widget.onOpen(comic);
              },
              onLongPress: widget.onLongPress == null
                  ? null
                  : () {
                      WenkuHaptics.medium();
                      widget.onLongPress!(comic);
                    },
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.center,
                children: [
                  Expanded(
                    child: Container(
                      width: 146,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(4),
                        border: Border.all(
                          color: ArchiveDesign.hairlineOf(context),
                          width: 0.7,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.08),
                            blurRadius: 12,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(4),
                        child: ComicImage(
                          sourceKey: comic.sourceKey,
                          urlOrPath: comic.cover,
                          comicId: comic.id,
                          isLocal: comic.isLocal,
                          isThumbnail: true,
                          width: 146,
                          fit: BoxFit.cover,
                        ),
                      ),
                    ),
                  ),
                  if (widget.showChrome) ...[
                    const SizedBox(height: 10),
                    SizedBox(
                      width: 146,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            comic.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            comic.subtitle.isNotEmpty
                                ? comic.subtitle
                                : ArchiveDesign.comicCode(comic.id),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}
