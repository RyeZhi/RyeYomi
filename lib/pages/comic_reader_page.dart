import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../engine/download_manager.dart';
import '../engine/library_store.dart';
import '../engine/local_comic_manager.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import '../widgets/comic_image.dart';

class ComicReaderPage extends StatefulWidget {
  const ComicReaderPage({
    super.key,
    required this.store,
    required this.comic,
    required this.chapters,
    required this.initialChapterIndex,
    this.initialPageIndex = 0,
    this.localPagesDir = '',
  });

  final LibraryStore store;
  final ComicSummary comic;
  final List<ComicChapter> chapters;
  final int initialChapterIndex;
  final int initialPageIndex;
  final String localPagesDir;

  @override
  State<ComicReaderPage> createState() => _ComicReaderPageState();
}

class _ComicReaderPageState extends State<ComicReaderPage>
    with SingleTickerProviderStateMixin {
  static const _readerChannel = MethodChannel('org.wenkucomic/reader_native');

  late int _chapterIndex;
  late ComicReadingMode _mode;

  List<String> _pages = [];
  bool _pagesAreLocal = false;
  bool _loading = true;
  String? _error;
  bool _chromeVisible = false;
  int _currentPage = 0;

  PageController? _pageController;
  final ScrollController _webtoonController = ScrollController();
  final TransformationController _webtoonZoomCtrl = TransformationController();
  late final AnimationController _webtoonZoomAnimCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Animation<Matrix4>? _webtoonZoomAnim;
  double _webtoonScale = 1.0;
  Offset _webtoonDoubleTapPos = Offset.zero;
  bool _pagedZoomed = false;

  // Per-page decoded heights for zero-jump scroll anchoring & exact page resume
  final Map<int, double> _pageHeights = {};
  final Set<String> _viewedPageKeys = {};
  bool _suppressScrollSync = false;

  Timer? _statusTimer;
  Timer? _autoPageTimer;
  bool _userTouching = false;
  String _clockText = '';
  int _batteryLevel = -1;

  ComicChapter get _currentChapter => widget.chapters[_chapterIndex];

  @override
  void initState() {
    super.initState();
    _chapterIndex = widget.initialChapterIndex
        .clamp(0, widget.chapters.isEmpty ? 0 : widget.chapters.length - 1);
    _mode = widget.store.defaultReadingMode;
    _currentPage = widget.initialPageIndex;
    _webtoonController.addListener(_onWebtoonScroll);

    _readerChannel.setMethodCallHandler(_handleNativeCall);
    _setKeepScreenOn(widget.store.readerKeepScreenOn);
    _setVolumeKeyPaging(widget.store.readerVolumeKeyPaging);
    _applyWindowBrightness();
    _applyOrientation(widget.store.readerOrientation);
    _applyImmersive(widget.store.readerFullscreen);

    _updateClock();
    _refreshBattery();
    _statusTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (!mounted) return;
      if (widget.store.readerShowClock) _updateClock();
      if (widget.store.readerShowBattery) _refreshBattery();
    });
    _restartAutoPageTimer();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _loadChapter(_chapterIndex, startPage: widget.initialPageIndex);
      }
    });
  }

  @override
  void dispose() {
    _statusTimer?.cancel();
    _autoPageTimer?.cancel();
    _readerChannel.setMethodCallHandler(null);
    _setKeepScreenOn(false);
    _setVolumeKeyPaging(false);
    _setWindowBrightness(-1.0);
    _applyImmersive(false);
    SystemChrome.setPreferredOrientations(const []);
    _pageController?.dispose();
    _webtoonController.dispose();
    _webtoonZoomAnimCtrl.dispose();
    _webtoonZoomCtrl.dispose();
    super.dispose();
  }

  Future<void> _setKeepScreenOn(bool enabled) async {
    try {
      await _readerChannel.invokeMethod('setKeepScreenOn', enabled);
    } catch (_) {}
  }

  Future<void> _setWindowBrightness(double value) async {
    try {
      await _readerChannel.invokeMethod('setWindowBrightness', value);
    } catch (_) {}
  }

  void _applyWindowBrightness() {
    if (widget.store.readerCustomBrightness) {
      _setWindowBrightness(widget.store.readerBrightness);
    } else {
      _setWindowBrightness(-1.0);
    }
  }

  Future<void> _setVolumeKeyPaging(bool enabled) async {
    try {
      await _readerChannel.invokeMethod('setVolumeKeyPaging', enabled);
    } catch (_) {}
  }

  Future<void> _refreshBattery() async {
    try {
      final level = await _readerChannel.invokeMethod<int>('getBatteryLevel');
      if (mounted && level != null && level != _batteryLevel) {
        setState(() => _batteryLevel = level);
      }
    } catch (_) {}
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (call.method == 'onVolumeKey' && mounted && !_loading) {
      final dir = call.arguments?.toString();
      if (dir == 'up') {
        _stepScrollOrPage(forward: false);
      } else if (dir == 'down') {
        _stepScrollOrPage(forward: true);
      }
    }
    return null;
  }

  void _stepScrollOrPage({required bool forward}) {
    if (_mode == ComicReadingMode.webtoon) {
      if (!_webtoonController.hasClients) return;
      final step = MediaQuery.sizeOf(context).height * 0.72;
      final pos = _webtoonController.position;
      if (forward) {
        if (pos.pixels >= pos.maxScrollExtent - 8 &&
            _chapterIndex < widget.chapters.length - 1) {
          WenkuHaptics.light();
          _loadChapter(_chapterIndex + 1, startPage: 0);
        } else {
          final target = (pos.pixels + step).clamp(0.0, pos.maxScrollExtent);
          _webtoonController.animateTo(
            target,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        }
      } else {
        if (pos.pixels <= 8 && _chapterIndex > 0) {
          WenkuHaptics.light();
          _loadChapter(_chapterIndex - 1, startPage: 0);
        } else {
          final target = (pos.pixels - step).clamp(0.0, pos.maxScrollExtent);
          _webtoonController.animateTo(
            target,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        }
      }
    } else {
      if (forward) {
        _stepNext();
      } else {
        _stepPrev();
      }
    }
  }

  void _restartAutoPageTimer() {
    _autoPageTimer?.cancel();
    final sec = widget.store.readerAutoPageSeconds;
    if (sec <= 0) return;
    _autoPageTimer = Timer.periodic(Duration(seconds: sec), (_) {
      if (!mounted || _loading || _chromeVisible || _userTouching || _pages.isEmpty) {
        return;
      }
      _stepScrollOrPage(forward: true);
    });
  }

  void _updateClock() {
    final now = DateTime.now();
    final hh = now.hour.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final next = '$hh:$mm';
    if (next != _clockText) {
      if (mounted) {
        setState(() => _clockText = next);
      } else {
        _clockText = next;
      }
    }
  }

  void _applyImmersive(bool hidden) {
    SystemChrome.setEnabledSystemUIMode(
      hidden ? SystemUiMode.immersiveSticky : SystemUiMode.edgeToEdge,
    );
  }

  void _applyOrientation(ReaderOrientationMode mode) {
    switch (mode) {
      case ReaderOrientationMode.system:
        SystemChrome.setPreferredOrientations(const []);
      case ReaderOrientationMode.portrait:
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.portraitUp,
          DeviceOrientation.portraitDown,
        ]);
      case ReaderOrientationMode.landscape:
        SystemChrome.setPreferredOrientations(const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]);
    }
  }

  double _defaultPageHeight(double screenW, double screenH) {
    final scaleMode = widget.store.readerScale;
    if (scaleMode == ReaderScaleMode.fitHeight ||
        scaleMode == ReaderScaleMode.fitScreen) {
      return screenH;
    }
    return (screenW * 1.42).clamp(380.0, 720.0);
  }

  double _pageGapValue() => widget.store.readerPageGap ? 8.0 : 0.0;

  double _pageHeightAt(int idx, double screenW, double screenH) {
    final scaleMode = widget.store.readerScale;
    if (scaleMode == ReaderScaleMode.fitHeight ||
        scaleMode == ReaderScaleMode.fitScreen) {
      return screenH;
    }
    return _pageHeights[idx] ?? _defaultPageHeight(screenW, screenH);
  }

  double _pageOffsetFor(int targetIdx, double screenW, double screenH) {
    final gap = _pageGapValue();
    var sum = 0.0;
    for (var i = 0; i < targetIdx && i < _pages.length; i++) {
      sum += _pageHeightAt(i, screenW, screenH) + gap;
    }
    return sum;
  }

  int _pageIndexAtOffset(double offset, double screenW, double screenH) {
    if (_pages.isEmpty) return 0;
    final gap = _pageGapValue();
    final probe = offset + screenH * 0.28;
    var acc = 0.0;
    for (var i = 0; i < _pages.length; i++) {
      final h = _pageHeightAt(i, screenW, screenH) + gap;
      if (probe < acc + h || i == _pages.length - 1) {
        return i;
      }
      acc += h;
    }
    return _pages.length - 1;
  }

  void _onWebtoonImageMeasured(int idx, Size naturalSize) {
    if (!mounted || naturalSize.width <= 0 || naturalSize.height <= 0) return;
    if (widget.store.readerScale != ReaderScaleMode.fitWidth) return;
    final screen = MediaQuery.sizeOf(context);
    final newH = (screen.width * (naturalSize.height / naturalSize.width))
        .clamp(120.0, screen.width * 8.0);
    final oldH = _pageHeights[idx] ?? _defaultPageHeight(screen.width, screen.height);
    if ((newH - oldH).abs() < 1.5) {
      _pageHeights[idx] = newH;
      return;
    }
    final itemBottomBefore =
        _pageOffsetFor(idx, screen.width, screen.height) + oldH;
    final shouldAnchor = _mode == ComicReadingMode.webtoon &&
        _webtoonController.hasClients &&
        itemBottomBefore <= _webtoonController.offset + 24;
    final delta = newH - oldH;
    _pageHeights[idx] = newH;
    if (shouldAnchor) {
      // Synchronously correct scroll pixels BEFORE setState so the very same
      // frame lays out at the anchored offset — zero 1-frame jump or multi-image
      // callback jitter when resuming mid-chapter.
      final pos = _webtoonController.position;
      final corrected = (pos.pixels + delta).clamp(
        0.0,
        pos.maxScrollExtent + (delta > 0 ? delta : 0.0),
      );
      _suppressScrollSync = true;
      pos.correctPixels(corrected);
      setState(() {});
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _suppressScrollSync = false;
      });
    } else {
      setState(() {});
    }
  }

  void _animateWebtoonZoomTo(Matrix4 target, double targetScale) {
    _webtoonZoomAnimCtrl.stop();
    final anim = Matrix4Tween(
      begin: _webtoonZoomCtrl.value,
      end: target,
    ).animate(
      CurvedAnimation(
        parent: _webtoonZoomAnimCtrl,
        curve: Curves.easeOutCubic,
      ),
    );
    _webtoonZoomAnim = anim;
    void tick() {
      if (_webtoonZoomAnim == anim) {
        _webtoonZoomCtrl.value = anim.value;
      }
    }

    anim.addListener(tick);
    setState(() => _webtoonScale = targetScale);
    _webtoonZoomAnimCtrl.forward(from: 0).whenComplete(() {
      anim.removeListener(tick);
    });
  }

  void _toggleWebtoonDoubleTapZoom() {
    WenkuHaptics.tap();
    if (_webtoonScale > 1.05) {
      _animateWebtoonZoomTo(Matrix4.identity(), 1.0);
    } else {
      const targetScale = 2.2;
      final p = _webtoonDoubleTapPos;
      final m = Matrix4.identity()
        ..translateByDouble(-p.dx * (targetScale - 1), -p.dy * (targetScale - 1), 0, 1)
        ..scaleByDouble(targetScale, targetScale, 1, 1);
      _animateWebtoonZoomTo(m, targetScale);
    }
  }

  Future<void> _loadChapter(int index, {int startPage = 0}) async {
    _pageHeights.clear();
    _webtoonZoomCtrl.value = Matrix4.identity();
    _webtoonScale = 1.0;
    _pagedZoomed = false;
    setState(() {
      _chapterIndex = index;
      _loading = true;
      _error = null;
      _pages = [];
    });
    try {
      final List<String> imgs;
      bool isLocalPages = false;
      if (widget.comic.isLocal && widget.localPagesDir.isNotEmpty) {
        imgs = await LocalComicManager.instance
            .getLocalPagePaths(widget.localPagesDir);
        isLocalPages = true;
      } else {
        final offlinePages = DownloadManager.instance.getLocalChapterPages(
          widget.comic.sourceKey,
          widget.comic.id,
          widget.chapters[index].id,
        );
        if (offlinePages != null && offlinePages.isNotEmpty) {
          imgs = offlinePages;
          isLocalPages = true;
        } else {
          imgs = await ComicSourceManager.instance.loadChapterImages(
            widget.comic.sourceKey,
            widget.comic.id,
            widget.chapters[index].id,
          );
        }
      }
      if (!mounted) return;
      final safePage = imgs.isEmpty ? 0 : startPage.clamp(0, imgs.length - 1);
      _pageController?.dispose();
      _pageController = PageController(initialPage: safePage);
      _suppressScrollSync = _mode == ComicReadingMode.webtoon && safePage > 0;
      setState(() {
        _pages = imgs;
        _pagesAreLocal = isLocalPages;
        _currentPage = safePage;
        _loading = false;
      });
      _persistProgress();
      if (_mode == ComicReadingMode.webtoon) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_webtoonController.hasClients) {
            _suppressScrollSync = false;
            return;
          }
          if (safePage > 0) {
            final screen = MediaQuery.sizeOf(context);
            final target = _pageOffsetFor(safePage, screen.width, screen.height)
                .clamp(0.0, _webtoonController.position.maxScrollExtent);
            _webtoonController.jumpTo(target);
          } else {
            _webtoonController.jumpTo(0.0);
          }
          _suppressScrollSync = false;
        });
      }
    } catch (e) {
      _suppressScrollSync = false;
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
    }
  }

  void _onWebtoonScroll() {
    if (_suppressScrollSync || !_webtoonController.hasClients || _pages.isEmpty) {
      return;
    }
    final screen = MediaQuery.sizeOf(context);
    final approx =
        _pageIndexAtOffset(_webtoonController.offset, screen.width, screen.height);
    if (approx != _currentPage) {
      setState(() => _currentPage = approx);
      _persistProgress();
    }
  }

  void _persistProgress() {
    if (widget.chapters.isEmpty || _pages.isEmpty) return;
    final viewKey = '${_currentChapter.id}::$_currentPage';
    if (_viewedPageKeys.add(viewKey)) {
      widget.store.recordPageViewed(1);
    }
    widget.store.updateProgress(
      comic: widget.comic,
      chapterId: _currentChapter.id,
      chapterTitle: _currentChapter.title,
      chapterIndex: _chapterIndex,
      pageIndex: _currentPage,
      totalPages: _pages.length,
      localArchivePath: widget.localPagesDir,
    );
  }

  Future<void> _toggleCurrentBookmark() async {
    if (widget.chapters.isEmpty || _pages.isEmpty) return;
    WenkuHaptics.tap();
    final added = await widget.store.toggleBookmark(
      comic: widget.comic,
      chapterId: _currentChapter.id,
      chapterTitle: _currentChapter.title,
      chapterIndex: _chapterIndex,
      pageIndex: _currentPage,
      totalPages: _pages.length,
      localArchivePath: widget.localPagesDir,
    );
    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        duration: const Duration(milliseconds: 1400),
        content: Text(
          added
              ? '已添加书签：${_currentChapter.title} · 第 ${_currentPage + 1} 页'
              : '已移除本页书签',
        ),
      ),
    );
  }

  void _toggleChrome() {
    WenkuHaptics.tap();
    setState(() => _chromeVisible = !_chromeVisible);
    if (widget.store.readerFullscreen) {
      _applyImmersive(!_chromeVisible);
    }
  }

  void _jumpToPage(int page) {
    if (_pages.isEmpty) return;
    final target = page.clamp(0, _pages.length - 1);
    setState(() => _currentPage = target);
    if (_mode == ComicReadingMode.webtoon) {
      if (_webtoonController.hasClients) {
        final screen = MediaQuery.sizeOf(context);
        final offset = _pageOffsetFor(target, screen.width, screen.height)
            .clamp(0.0, _webtoonController.position.maxScrollExtent);
        _suppressScrollSync = true;
        _webtoonController.jumpTo(offset);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          _suppressScrollSync = false;
        });
      }
    } else {
      _pageController?.animateToPage(
        target,
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    }
    _persistProgress();
  }

  void _handlePagedTap(TapUpDetails details, double width) {
    final dx = details.localPosition.dx;
    if (dx < width * 0.28) {
      if (_mode == ComicReadingMode.rtl) {
        _stepNext();
      } else {
        _stepPrev();
      }
    } else if (dx > width * 0.72) {
      if (_mode == ComicReadingMode.rtl) {
        _stepPrev();
      } else {
        _stepNext();
      }
    } else {
      _toggleChrome();
    }
  }

  void _stepNext() {
    if (_currentPage < _pages.length - 1) {
      WenkuHaptics.tap();
      _jumpToPage(_currentPage + 1);
    } else if (_chapterIndex < widget.chapters.length - 1) {
      WenkuHaptics.light();
      _loadChapter(_chapterIndex + 1, startPage: 0);
    }
  }

  void _stepPrev() {
    if (_currentPage > 0) {
      WenkuHaptics.tap();
      _jumpToPage(_currentPage - 1);
    } else if (_chapterIndex > 0) {
      WenkuHaptics.light();
      _loadChapter(_chapterIndex - 1, startPage: 0);
    }
  }

  void _showChaptersSheet() {
    WenkuHaptics.tap();
    showArchiveSheet<void>(
      context: context,
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        return DraggableScrollableSheet(
          initialChildSize: 0.6,
          maxChildSize: 0.88,
          minChildSize: 0.35,
          builder: (_, controller) => Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                  child: Row(
                    children: [
                      Text(
                        '章节目录',
                        style: ArchiveDesign.headingStyle(ctx, size: 18),
                      ),
                      const Spacer(),
                      Text(
                        '共 ${widget.chapters.length} 话',
                        style: ArchiveDesign.codeStyle(ctx),
                      ),
                    ],
                  ),
                ),
                Divider(height: 1, color: ArchiveDesign.hairlineOf(ctx)),
                Expanded(
                  child: ListView.builder(
                    controller: controller,
                    itemCount: widget.chapters.length,
                    itemBuilder: (_, idx) {
                      final ch = widget.chapters[idx];
                      final active = idx == _chapterIndex;
                      return ListTile(
                        dense: true,
                        selected: active,
                        title: Text(
                          ch.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontWeight:
                                active ? FontWeight.w700 : FontWeight.w500,
                            color: active ? scheme.primary : scheme.onSurface,
                          ),
                        ),
                        trailing: active
                            ? Icon(Icons.play_arrow_rounded,
                                size: 18, color: scheme.primary)
                            : null,
                        onTap: () {
                          Navigator.pop(ctx);
                          if (!active) _loadChapter(idx, startPage: 0);
                        },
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

  /// Wenku8-styled archive reading menu sheet matching Discover/Shelf/Local aesthetics.
  void _showReaderMenuDialog() {
    WenkuHaptics.tap();
    showArchiveSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) {
          final store = widget.store;
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          return SafeArea(
            top: false,
            child: Container(
              decoration: BoxDecoration(
                color: scheme.surface,
                borderRadius:
                    const BorderRadius.vertical(top: Radius.circular(18)),
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: MediaQuery.sizeOf(ctx).height * 0.82,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Center(
                            child: Container(
                              width: 32,
                              height: 3.5,
                              decoration: BoxDecoration(
                                color: scheme.outlineVariant,
                                borderRadius: BorderRadius.circular(2),
                              ),
                            ),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'READER / CONTROL',
                            style: ArchiveDesign.codeStyle(ctx),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            '阅读菜单',
                            style: ArchiveDesign.headingStyle(ctx, size: 16.5),
                          ),
                        ],
                      ),
                    ),
                    Divider(height: 1, color: hairline),
                    Flexible(
                      child: SingleChildScrollView(
                        padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            _menuChipGroup<ReaderOrientationMode>(
                              ctx: ctx,
                              label: '屏幕方向',
                              value: store.readerOrientation,
                              items: ReaderOrientationMode.values,
                              itemLabel: (v) => v.label,
                              onChanged: (v) {
                                store.setReaderOrientation(v);
                                _applyOrientation(v);
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            const SizedBox(height: 12),
                            _menuChipGroup<ComicReadingMode>(
                              ctx: ctx,
                              label: '阅读方向',
                              value: _mode,
                              items: ComicReadingMode.values,
                              itemLabel: (v) => v.label,
                              onChanged: (v) {
                                _pageController?.dispose();
                                _pageController =
                                    PageController(initialPage: _currentPage);
                                setState(() => _mode = v);
                                store.setDefaultReadingMode(v);
                                setDialogState(() {});
                              },
                            ),
                            const SizedBox(height: 12),
                            _menuChipGroup<ReaderScaleMode>(
                              ctx: ctx,
                              label: '页面缩放',
                              value: store.readerScale,
                              items: ReaderScaleMode.values,
                              itemLabel: (v) => v.label,
                              onChanged: (v) {
                                store.setReaderScale(v);
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            const SizedBox(height: 12),
                            _menuChipGroup<ReaderStartPosition>(
                              ctx: ctx,
                              label: '开页位置',
                              value: store.readerStartPosition,
                              items: ReaderStartPosition.values,
                              itemLabel: (v) => v.label,
                              onChanged: (v) {
                                store.setReaderStartPosition(v);
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            const SizedBox(height: 14),
                            Divider(height: 1, color: hairline),
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Text(
                                  '自动翻页',
                                  style: TextStyle(
                                    color: scheme.onSurface,
                                    fontSize: 13,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                                const Spacer(),
                                Text(
                                  store.readerAutoPageSeconds == 0
                                      ? '关闭'
                                      : '${store.readerAutoPageSeconds} 秒',
                                  style: ArchiveDesign.codeStyle(ctx),
                                ),
                              ],
                            ),
                            SliderTheme(
                              data: SliderTheme.of(ctx).copyWith(
                                trackHeight: 2.5,
                                activeTrackColor: scheme.primary,
                                inactiveTrackColor:
                                    scheme.onSurface.withValues(alpha: 0.12),
                                thumbColor: scheme.primary,
                                thumbShape: const RoundSliderThumbShape(
                                  enabledThumbRadius: 7,
                                ),
                                overlayShape: const RoundSliderOverlayShape(
                                  overlayRadius: 14,
                                ),
                              ),
                              child: Slider(
                                value: store.readerAutoPageSeconds.toDouble(),
                                min: 0,
                                max: 30,
                                divisions: 30,
                                onChanged: (v) {
                                  store.setReaderAutoPageSeconds(v.round());
                                  _restartAutoPageTimer();
                                  setDialogState(() {});
                                },
                              ),
                            ),
                            Divider(height: 8, color: hairline),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '屏幕常亮',
                              value: store.readerKeepScreenOn,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderKeepScreenOn(v);
                                _setKeepScreenOn(v);
                                setDialogState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '显示时钟',
                              value: store.readerShowClock,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderShowClock(v);
                                _updateClock();
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '显示进度',
                              value: store.readerShowProgress,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderShowProgress(v);
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '显示电量',
                              value: store.readerShowBattery,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderShowBattery(v);
                                if (v) _refreshBattery();
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '显示页面间隔',
                              value: store.readerPageGap,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderPageGap(v);
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '使用音量键翻页',
                              value: store.readerVolumeKeyPaging,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderVolumeKeyPaging(v);
                                _setVolumeKeyPaging(v);
                                setDialogState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '全屏沉浸',
                              value: store.readerFullscreen,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderFullscreen(v);
                                _applyImmersive(v && !_chromeVisible);
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            _menuSwitchRow(
                              ctx: ctx,
                              label: '自定义屏幕亮度',
                              value: store.readerCustomBrightness,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                store.setReaderCustomBrightness(v);
                                _applyWindowBrightness();
                                setDialogState(() {});
                                setState(() {});
                              },
                            ),
                            if (store.readerCustomBrightness)
                              Padding(
                                padding: const EdgeInsets.only(top: 2),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.brightness_6_outlined,
                                      size: 15,
                                      color: scheme.onSurfaceVariant,
                                    ),
                                    Expanded(
                                      child: SliderTheme(
                                        data: SliderTheme.of(ctx).copyWith(
                                          trackHeight: 2.5,
                                          activeTrackColor: scheme.primary,
                                          inactiveTrackColor: scheme.onSurface
                                              .withValues(alpha: 0.12),
                                          thumbColor: scheme.primary,
                                          thumbShape:
                                              const RoundSliderThumbShape(
                                            enabledThumbRadius: 7,
                                          ),
                                          overlayShape:
                                              const RoundSliderOverlayShape(
                                            overlayRadius: 14,
                                          ),
                                        ),
                                        child: Slider(
                                          value: store.readerBrightness
                                              .clamp(0.05, 1.0),
                                          min: 0.05,
                                          max: 1.0,
                                          onChanged: (v) {
                                            store.setReaderBrightness(v);
                                            _setWindowBrightness(v);
                                            setDialogState(() {});
                                            setState(() {});
                                          },
                                        ),
                                      ),
                                    ),
                                    SizedBox(
                                      width: 36,
                                      child: Text(
                                        '${(store.readerBrightness * 100).round()}%',
                                        textAlign: TextAlign.right,
                                        style: ArchiveDesign.codeStyle(ctx),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                    Divider(height: 1, color: hairline),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: FilledButton(
                          onPressed: () {
                            WenkuHaptics.tap();
                            Navigator.pop(ctx);
                          },
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 36),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: const Text(
                            '完成',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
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
    );
  }

  Widget _menuChipGroup<T>({
    required BuildContext ctx,
    required String label,
    required T value,
    required List<T> items,
    required String Function(T) itemLabel,
    required ValueChanged<T> onChanged,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            fontWeight: FontWeight.w600,
            letterSpacing: 0.4,
            color: Theme.of(ctx).colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final item in items)
              ArchiveFilterChip(
                label: itemLabel(item),
                selected: value == item,
                onTap: () => onChanged(item),
              ),
          ],
        ),
      ],
    );
  }

  Widget _menuSwitchRow({
    required BuildContext ctx,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    final scheme = Theme.of(ctx).colorScheme;
    return SizedBox(
      height: 38,
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                color: scheme.onSurface.withValues(alpha: 0.88),
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          SizedBox(
            height: 26,
            width: 42,
            child: FittedBox(
              fit: BoxFit.contain,
              child: Switch.adaptive(
                value: value,
                onChanged: onChanged,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final store = widget.store;
    final bookmarked = widget.chapters.isNotEmpty &&
        _pages.isNotEmpty &&
        store.isBookmarked(
          widget.comic.uniqueKey,
          _currentChapter.id,
          _currentPage,
        );
    final statusParts = <String>[
      if (store.readerShowProgress) '${_currentPage + 1} / ${_pages.length}',
      if (store.readerShowClock && _clockText.isNotEmpty) _clockText,
      if (store.readerShowBattery && _batteryLevel >= 0) '$_batteryLevel%',
    ];
    final showStatusBadge =
        !_chromeVisible && !_loading && _pages.isNotEmpty && statusParts.isNotEmpty;

    return Scaffold(
      backgroundColor: Colors.black,
      body: Listener(
        onPointerDown: (_) => _userTouching = true,
        onPointerUp: (_) => _userTouching = false,
        onPointerCancel: (_) => _userTouching = false,
        child: Stack(
          fit: StackFit.expand,
          children: [
            _buildContent(),
            // Bottom system-gesture guard strip: absorbs touches starting in
            // the Android Home/Recents/app-switch gesture bar zone so swiping
            // up to Home/Recents or sideways along the pill never drags/flips
            // the comic underneath.
            Positioned(
              left: 0,
              right: 0,
              bottom: 0,
              height: MediaQuery.systemGestureInsetsOf(context)
                  .bottom
                  .clamp(32.0, 56.0),
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onVerticalDragStart: (_) {},
                onVerticalDragUpdate: (_) {},
                onVerticalDragEnd: (_) {},
                onHorizontalDragStart: (_) {},
                onHorizontalDragUpdate: (_) {},
                onHorizontalDragEnd: (_) {},
              ),
            ),
            // Subtle bottom-right status badge (progress + clock + battery)
            if (showStatusBadge)
              Positioned(
                right: 12,
                bottom: 12,
                child: SafeArea(
                  child: Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.55),
                      borderRadius: BorderRadius.circular(4),
                    ),
                    child: Text(
                      statusParts.join('  ·  '),
                      style: const TextStyle(
                        fontFamily: 'ReadingDisplay',
                        fontSize: 10.5,
                        color: Colors.white70,
                      ),
                    ),
                  ),
                ),
              ),
            // Top floating Wenku8 glass bar
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              top: _chromeVisible ? 0 : -110,
              left: 0,
              right: 0,
              child: SafeArea(
                bottom: false,
                minimum: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                child: WenkuGlassSurface(
                  borderRadius: BorderRadius.circular(20),
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded,
                            size: 18),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              widget.comic.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (widget.chapters.isNotEmpty)
                              Text(
                                _currentChapter.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ArchiveDesign.codeStyle(context),
                              ),
                          ],
                        ),
                      ),
                      IconButton(
                        tooltip: bookmarked ? '移除书签' : '添加书签',
                        icon: Icon(
                          bookmarked
                              ? Icons.bookmark_rounded
                              : Icons.bookmark_border_rounded,
                          size: 20,
                        ),
                        onPressed: _toggleCurrentBookmark,
                      ),
                      if (widget.chapters.length > 1)
                        IconButton(
                          tooltip: '目录',
                          icon: const Icon(Icons.format_list_bulleted_rounded,
                              size: 20),
                          onPressed: _showChaptersSheet,
                        ),
                      IconButton(
                        tooltip: '阅读菜单',
                        icon: const Icon(Icons.tune_rounded, size: 20),
                        onPressed: _showReaderMenuDialog,
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Bottom floating Wenku8 glass bar (clean, zero overflow)
            AnimatedPositioned(
              duration: const Duration(milliseconds: 220),
              curve: Curves.easeOutCubic,
              bottom: _chromeVisible ? 0 : -160,
              left: 0,
              right: 0,
              child: SafeArea(
                top: false,
                minimum: const EdgeInsets.fromLTRB(14, 0, 14, 14),
                child: WenkuGlassSurface(
                  borderRadius: BorderRadius.circular(22),
                  padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (_pages.length > 1)
                        Row(
                          children: [
                            Text(
                              '${_currentPage + 1}',
                              style: ArchiveDesign.codeStyle(context),
                            ),
                            Expanded(
                              child: Slider(
                                value: _currentPage
                                    .toDouble()
                                    .clamp(0, (_pages.length - 1).toDouble()),
                                min: 0,
                                max: (_pages.length - 1).toDouble(),
                                onChanged: (v) => _jumpToPage(v.round()),
                              ),
                            ),
                            Text(
                              '${_pages.length}',
                              style: ArchiveDesign.codeStyle(context),
                            ),
                          ],
                        ),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          TextButton.icon(
                            onPressed: _chapterIndex > 0
                                ? () => _loadChapter(_chapterIndex - 1)
                                : null,
                            icon: const Icon(Icons.chevron_left_rounded,
                                size: 18),
                            label: const Text('上一话'),
                          ),
                          TextButton.icon(
                            iconAlignment: IconAlignment.end,
                            onPressed:
                                _chapterIndex < widget.chapters.length - 1
                                    ? () => _loadChapter(_chapterIndex + 1)
                                    : null,
                            icon: const Icon(Icons.chevron_right_rounded,
                                size: 18),
                            label: const Text('下一话'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildContent() {
    if (_loading) {
      return const Center(
        child:
            CircularProgressIndicator(color: Colors.white70, strokeWidth: 2),
      );
    }
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.error_outline, color: Colors.white60, size: 36),
              const SizedBox(height: 10),
              Text(
                _error!,
                textAlign: TextAlign.center,
                style: const TextStyle(color: Colors.white70, fontSize: 13),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: () => _loadChapter(_chapterIndex),
                child: const Text('重试加载'),
              ),
            ],
          ),
        ),
      );
    }
    if (_pages.isEmpty) {
      return const Center(
        child: Text('本话暂无图片', style: TextStyle(color: Colors.white70)),
      );
    }

    final screen = MediaQuery.sizeOf(context);
    final scaleMode = widget.store.readerScale;
    final startPos = widget.store.readerStartPosition;
    final webtoonPlaceholderH = (screen.width * 1.42).clamp(380.0, 720.0);
    final pageGap = widget.store.readerPageGap ? 8.0 : 0.0;

    if (_mode == ComicReadingMode.webtoon) {
      return GestureDetector(
        onTap: _toggleChrome,
        onDoubleTapDown: (d) => _webtoonDoubleTapPos = d.localPosition,
        onDoubleTap: _toggleWebtoonDoubleTapZoom,
        child: InteractiveViewer(
          transformationController: _webtoonZoomCtrl,
          minScale: 1.0,
          maxScale: 3.5,
          panEnabled: _webtoonScale > 1.02,
          scaleEnabled: true,
          onInteractionUpdate: (_) {
            final s = _webtoonZoomCtrl.value.getMaxScaleOnAxis();
            if ((s > 1.02) != (_webtoonScale > 1.02)) {
              setState(() => _webtoonScale = s);
            }
          },
          onInteractionEnd: (_) {
            final s = _webtoonZoomCtrl.value.getMaxScaleOnAxis();
            if (s <= 1.02) {
              _webtoonZoomCtrl.value = Matrix4.identity();
              if (_webtoonScale != 1.0) setState(() => _webtoonScale = 1.0);
            } else if ((s - _webtoonScale).abs() > 0.01) {
              setState(() => _webtoonScale = s);
            }
          },
          child: ListView.separated(
            controller: _webtoonController,
            physics: _webtoonScale > 1.02
                ? const NeverScrollableScrollPhysics()
                : const ClampingScrollPhysics(),
            padding: EdgeInsets.zero,
            cacheExtent: 3600,
            itemCount: _pages.length,
            separatorBuilder: (_, _) =>
                pageGap > 0 ? SizedBox(height: pageGap) : const SizedBox.shrink(),
            itemBuilder: (_, idx) {
              if (scaleMode == ReaderScaleMode.fitHeight) {
                return _FitHeightPage(
                  height: screen.height,
                  startPosition: startPos,
                  child: ComicImage(
                    sourceKey: widget.comic.sourceKey,
                    urlOrPath: _pages[idx],
                    comicId: widget.comic.id,
                    epId: _currentChapter.id,
                    isLocal: _pagesAreLocal,
                    fit: BoxFit.fitHeight,
                    height: screen.height,
                    placeholderHeight: screen.height,
                    darkReaderPlaceholder: true,
                    pageNumber: idx + 1,
                  ),
                );
              }
              final fit = scaleMode == ReaderScaleMode.fitScreen
                  ? BoxFit.contain
                  : BoxFit.fitWidth;
              final cachedH = _pageHeights[idx];
              return SizedBox(
                width: screen.width,
                height: scaleMode == ReaderScaleMode.fitScreen
                    ? screen.height
                    : (cachedH ?? webtoonPlaceholderH),
                child: ComicImage(
                  sourceKey: widget.comic.sourceKey,
                  urlOrPath: _pages[idx],
                  comicId: widget.comic.id,
                  epId: _currentChapter.id,
                  isLocal: _pagesAreLocal,
                  fit: fit,
                  width: screen.width,
                  height: scaleMode == ReaderScaleMode.fitScreen
                      ? screen.height
                      : cachedH,
                  placeholderHeight: cachedH ?? webtoonPlaceholderH,
                  darkReaderPlaceholder: true,
                  pageNumber: idx + 1,
                  onImageDimensions: (sz) => _onWebtoonImageMeasured(idx, sz),
                ),
              );
            },
          ),
        ),
      );
    }

    final width = screen.width;
    return GestureDetector(
      onTapUp: (d) {
        if (_pagedZoomed) return;
        _handlePagedTap(d, width);
      },
      child: PageView.builder(
        controller: _pageController,
        physics: _pagedZoomed
            ? const NeverScrollableScrollPhysics()
            : const PageScrollPhysics(),
        reverse: _mode == ComicReadingMode.rtl,
        itemCount: _pages.length,
        onPageChanged: (idx) {
          if (_pagedZoomed) setState(() => _pagedZoomed = false);
          setState(() => _currentPage = idx);
          _persistProgress();
        },
        itemBuilder: (_, idx) {
          final Widget inner;
          if (scaleMode == ReaderScaleMode.fitHeight) {
            inner = _FitHeightPage(
              height: screen.height,
              startPosition: startPos,
              child: ComicImage(
                sourceKey: widget.comic.sourceKey,
                urlOrPath: _pages[idx],
                comicId: widget.comic.id,
                epId: _currentChapter.id,
                isLocal: _pagesAreLocal,
                fit: BoxFit.fitHeight,
                height: screen.height,
                placeholderHeight: screen.height,
                darkReaderPlaceholder: true,
                pageNumber: idx + 1,
              ),
            );
          } else {
            final fit = scaleMode == ReaderScaleMode.fitWidth
                ? BoxFit.fitWidth
                : BoxFit.contain;
            inner = Center(
              child: ComicImage(
                sourceKey: widget.comic.sourceKey,
                urlOrPath: _pages[idx],
                comicId: widget.comic.id,
                epId: _currentChapter.id,
                isLocal: _pagesAreLocal,
                fit: fit,
                width: width,
                placeholderHeight: screen.height * 0.72,
                darkReaderPlaceholder: true,
                pageNumber: idx + 1,
              ),
            );
          }
          return _ZoomablePagedItem(
            onZoomChanged: (zoomed) {
              if (_pagedZoomed != zoomed) {
                setState(() => _pagedZoomed = zoomed);
              }
            },
            child: inner,
          );
        },
      ),
    );
  }
}

class _ZoomablePagedItem extends StatefulWidget {
  const _ZoomablePagedItem({
    required this.onZoomChanged,
    required this.child,
  });

  final ValueChanged<bool> onZoomChanged;
  final Widget child;

  @override
  State<_ZoomablePagedItem> createState() => _ZoomablePagedItemState();
}

class _ZoomablePagedItemState extends State<_ZoomablePagedItem>
    with SingleTickerProviderStateMixin {
  final TransformationController _ctrl = TransformationController();
  late final AnimationController _animCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Animation<Matrix4>? _zoomAnim;
  double _scale = 1.0;
  Offset _doubleTapPos = Offset.zero;

  @override
  void dispose() {
    _animCtrl.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _animateTo(Matrix4 target, double targetScale) {
    _animCtrl.stop();
    final anim = Matrix4Tween(
      begin: _ctrl.value,
      end: target,
    ).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic),
    );
    _zoomAnim = anim;
    void tick() {
      if (_zoomAnim == anim) {
        _ctrl.value = anim.value;
      }
    }

    anim.addListener(tick);
    setState(() => _scale = targetScale);
    widget.onZoomChanged(targetScale > 1.02);
    _animCtrl.forward(from: 0).whenComplete(() {
      anim.removeListener(tick);
    });
  }

  void _toggleDoubleTap() {
    WenkuHaptics.tap();
    if (_scale > 1.05) {
      _animateTo(Matrix4.identity(), 1.0);
    } else {
      const target = 2.2;
      final p = _doubleTapPos;
      final m = Matrix4.identity()
        ..translateByDouble(-p.dx * (target - 1), -p.dy * (target - 1), 0, 1)
        ..scaleByDouble(target, target, 1, 1);
      _animateTo(m, target);
    }
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onDoubleTapDown: (d) => _doubleTapPos = d.localPosition,
      onDoubleTap: _toggleDoubleTap,
      child: InteractiveViewer(
        transformationController: _ctrl,
        minScale: 1.0,
        maxScale: 4.0,
        panEnabled: _scale > 1.02,
        scaleEnabled: true,
        onInteractionUpdate: (_) {
          final s = _ctrl.value.getMaxScaleOnAxis();
          final zoomed = s > 1.02;
          if (zoomed != (_scale > 1.02)) {
            setState(() => _scale = s);
            widget.onZoomChanged(zoomed);
          }
        },
        onInteractionEnd: (_) {
          final s = _ctrl.value.getMaxScaleOnAxis();
          if (s <= 1.02) {
            _ctrl.value = Matrix4.identity();
            if (_scale != 1.0) setState(() => _scale = 1.0);
            widget.onZoomChanged(false);
          } else {
            if ((s - _scale).abs() > 0.01) setState(() => _scale = s);
            widget.onZoomChanged(true);
          }
        },
        child: widget.child,
      ),
    );
  }
}

/// Renders a full-height page with horizontal panning when wider than the viewport,
/// honoring the user's [ReaderStartPosition] (`topLeft` / `center` / `topRight`).
class _FitHeightPage extends StatefulWidget {
  const _FitHeightPage({
    required this.height,
    required this.startPosition,
    required this.child,
  });

  final double height;
  final ReaderStartPosition startPosition;
  final Widget child;

  @override
  State<_FitHeightPage> createState() => _FitHeightPageState();
}

class _FitHeightPageState extends State<_FitHeightPage> {
  final ScrollController _hCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    _alignStart();
  }

  @override
  void didUpdateWidget(covariant _FitHeightPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.startPosition != widget.startPosition) {
      _alignStart();
    }
  }

  void _alignStart() {
    if (widget.startPosition != ReaderStartPosition.center) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_hCtrl.hasClients) return;
      final max = _hCtrl.position.maxScrollExtent;
      if (max > 0) {
        _hCtrl.jumpTo(max * 0.5);
      }
    });
  }

  @override
  void dispose() {
    _hCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: widget.height,
      child: SingleChildScrollView(
        controller: _hCtrl,
        scrollDirection: Axis.horizontal,
        reverse: widget.startPosition == ReaderStartPosition.topRight,
        child: widget.child,
      ),
    );
  }
}
