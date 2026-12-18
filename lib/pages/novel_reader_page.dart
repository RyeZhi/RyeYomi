import 'dart:async';
import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';

import '../engine/comic_models.dart';
import '../engine/library_store.dart';
import '../engine/local_novel_manager.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_theme.dart';

class NovelReaderPage extends StatefulWidget {
  const NovelReaderPage({
    super.key,
    required this.store,
    required this.summary,
    required this.novelDirPath,
    this.initialChapterIndex = 0,
    this.initialBlockIndex = 0,
  });

  final LibraryStore store;
  final ComicSummary summary;
  final String novelDirPath;
  final int initialChapterIndex;
  final int initialBlockIndex;

  @override
  State<NovelReaderPage> createState() => _NovelReaderPageState();
}

class _NovelReaderPageState extends State<NovelReaderPage>
    with SingleTickerProviderStateMixin {
  static const _nativeChannel = MethodChannel('org.wenkucomic/reader_native');

  NovelManifest? _manifest;
  List<NovelBlock> _blocks = const [];
  int _chapterIndex = 0;
  int _currentBlockIndex = 0;
  bool _loading = true;
  String? _error;
  bool _chromeVisible = false;

  // Chapter blocks & pagination caches (for instant zero-lag cross-chapter paging)
  final Map<int, List<NovelBlock>> _blocksCache = {};
  final Map<int, List<List<_PagedItem>>> _pagesCache = {};
  final Map<int, int> _chapterPageCounts = {};
  List<_FlatPage> _flatPages = const [];
  int _flatPageIndex = 0;
  int _winStartChapter = 0;
  int _winEndChapter = 0;
  Size _viewportSize = Size.zero;
  EdgeInsets _safePadding = EdgeInsets.zero;
  String _layoutSig = '';
  int _layoutEpoch = 0;
  int _pageViewKeySeq = 0;
  double? _sliderDragChapter;

  // Reader-local paper theme: initialized from global dark/light polarity on open,
  // independent thereafter without mutating global app theme.
  NovelPaperTheme _activePaper = NovelPaperTheme.warmPaper;
  bool _paperInitialized = false;
  Brightness _globalBrightnessOnOpen = Brightness.light;
  BuildContext? _themedContext;

  BuildContext get _sheetContext => _themedContext ?? context;

  // Scroll & paged controllers
  final ScrollController _scrollCtrl = ScrollController();
  PageController? _pageCtrl;
  final Map<int, GlobalKey> _blockKeys = {};
  DateTime? _lastEdgeSwitchAt;
  double _scrollOverscrollAccum = 0.0;

  // Auto-scroll (Scheme A: temporary scroll mode, never mutates persisted preference)
  bool _autoScrolling = false;
  bool _tempScrollForAutoScroll = false;
  bool _pointerDown = false;
  Ticker? _autoScrollTicker;
  Duration _lastTick = Duration.zero;

  // Native TTS
  bool _ttsPlaying = false;
  int _ttsChapterIndex = -1;
  int _ttsBlockIndex = -1;
  int _ttsUtteranceSeq = 0;
  int _ttsSleepMinutes = 0; // 0 = off, 15 / 30 / 60
  DateTime? _ttsSleepDeadline;
  Timer? _ttsSleepTimer;

  // Status bar (clock + battery)
  Timer? _statusTimer;
  String _clockText = '';
  int _batteryLevel = -1;
  String? _loadedFontFamily;

  bool get _effectiveScrollMode =>
      widget.store.novelScrollMode || _tempScrollForAutoScroll;

  @override
  void initState() {
    super.initState();
    _chapterIndex = widget.initialChapterIndex;
    _currentBlockIndex = widget.initialBlockIndex;
    _nativeChannel.setMethodCallHandler(_handleNativeCall);
    _scrollCtrl.addListener(_onScrollChanged);
    _applyNativePreferences();
    _startStatusTimer();
    _initReader();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_paperInitialized) {
      _paperInitialized = true;
      _globalBrightnessOnOpen = Theme.of(context).brightness;
      _activePaper = _globalBrightnessOnOpen == Brightness.dark
          ? widget.store.novelDarkPaper
          : widget.store.novelLightPaper;
      SystemChrome.setSystemUIOverlayStyle(
        archiveSystemUiStyle(
          _activePaper.isDark ? Brightness.dark : Brightness.light,
        ),
      );
    }
  }

  void _setActivePaper(NovelPaperTheme paper) {
    setState(() => _activePaper = paper);
    widget.store.setNovelPaperTheme(paper);
    SystemChrome.setSystemUIOverlayStyle(
      archiveSystemUiStyle(paper.isDark ? Brightness.dark : Brightness.light),
    );
  }

  @override
  void dispose() {
    _layoutEpoch++;
    _stopAutoScroll(updateUi: false);
    _stopTts(updateUi: false);
    _ttsSleepTimer?.cancel();
    _statusTimer?.cancel();
    _nativeChannel.setMethodCallHandler(null);
    _setKeepScreenOn(false);
    _setVolumeKeyPaging(false);
    _setWindowBrightness(-1.0);
    _applyImmersive(false);
    SystemChrome.setSystemUIOverlayStyle(
      archiveSystemUiStyle(_globalBrightnessOnOpen),
    );
    _scrollCtrl.dispose();
    _pageCtrl?.dispose();
    super.dispose();
  }

  Future<void> _initReader() async {
    final fontPath = widget.store.novelCustomFontPath;
    if (fontPath.isNotEmpty) {
      final ok =
          await LocalNovelManager.instance.ensureCustomFontLoaded(fontPath);
      if (ok) _loadedFontFamily = LocalNovelManager.userFontFamily;
    }

    final manifest =
        await LocalNovelManager.instance.loadManifest(widget.novelDirPath);
    if (!mounted) return;
    if (manifest == null || manifest.chapters.isEmpty) {
      setState(() {
        _loading = false;
        _error = '无法读取本地小说内容，文件可能已损坏或被移除';
      });
      return;
    }
    _manifest = manifest;
    final safeIdx = _chapterIndex.clamp(0, manifest.chapters.length - 1);
    await _jumpToChapter(safeIdx, startBlock: _currentBlockIndex);
  }

  Future<List<NovelBlock>> _getOrLoadBlocks(int chapterIdx) async {
    final cached = _blocksCache[chapterIdx];
    if (cached != null) return cached;
    final m = _manifest;
    if (m == null || chapterIdx < 0 || chapterIdx >= m.chapters.length) {
      return const [];
    }
    final loaded = await LocalNovelManager.instance
        .loadChapterBlocks(widget.novelDirPath, m.chapters[chapterIdx]);
    _blocksCache[chapterIdx] = loaded;
    return loaded;
  }

  String _computeLayoutSig(Size viewport, EdgeInsets safePad) {
    return '${viewport.width.round()}x${viewport.height.round()}_'
        '${safePad.top.round()}x${safePad.bottom.round()}_'
        '${widget.store.novelFontSize}_${widget.store.novelLineHeight}_'
        '${widget.store.novelParagraphSpacing}_${widget.store.novelHorizontalPadding}_'
        '${widget.store.novelIndent}_$_loadedFontFamily';
  }

  List<List<_PagedItem>> _paginateChapter(
    int chapterIdx,
    List<NovelBlock> blocks,
    Size viewport,
    EdgeInsets safePad,
  ) {
    final cached = _pagesCache[chapterIdx];
    if (cached != null) return cached;

    final maxW = (viewport.width - widget.store.novelHorizontalPadding * 2)
        .clamp(120.0, 900.0);
    final maxH = (viewport.height - safePad.top - safePad.bottom - 72)
        .clamp(220.0, 2000.0);
    final style = _bodyTextStyle(Color(_activePaper.fgHex));
    final paraGap = widget.store.novelParagraphSpacing;
    final lineH = (widget.store.novelFontSize * widget.store.novelLineHeight)
        .clamp(16.0, 80.0);

    final pages = <List<_PagedItem>>[];
    var cur = <_PagedItem>[];
    var usedH = 0.0;

    final m = _manifest;
    final chTitle = (m != null && chapterIdx < m.chapters.length)
        ? m.chapters[chapterIdx].title
        : widget.summary.title;
    final titleTp = TextPainter(
      text: TextSpan(
        text: chTitle,
        style: TextStyle(
          fontFamily: _loadedFontFamily,
          fontSize: (widget.store.novelFontSize + 4).clamp(18.0, 32.0),
          fontWeight: FontWeight.w800,
          height: 1.3,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: maxW);
    final headerH = 20.0 + titleTp.height + 18.0;
    cur.add(_PagedItem.header(chapterIdx, chTitle));
    usedH = headerH;

    for (var i = 0; i < blocks.length; i++) {
      final b = blocks[i];
      if (b.isImage) {
        final imgH = (maxH * 0.56).clamp(180.0, 380.0);
        if (cur.isNotEmpty && usedH + imgH > maxH) {
          pages.add(cur);
          cur = [];
          usedH = 0.0;
        }
        cur.add(_PagedItem.image(i, b.imagePath, imgH));
        usedH += imgH + paraGap;
        continue;
      }

      var remaining =
          widget.store.novelIndent ? '\u3000\u3000${b.text}' : b.text;
      if (remaining.trim().isEmpty) continue;

      while (remaining.isNotEmpty) {
        final availH = maxH - usedH;
        if (availH < lineH && cur.isNotEmpty) {
          pages.add(cur);
          cur = [];
          usedH = 0.0;
          continue;
        }
        final tp = TextPainter(
          text: TextSpan(text: remaining, style: style),
          textDirection: TextDirection.ltr,
        )..layout(maxWidth: maxW);

        if (tp.height <= availH + 0.5) {
          cur.add(_PagedItem.text(i, remaining, addParagraphGap: true));
          usedH += tp.height + paraGap;
          remaining = '';
        } else {
          final lines = tp.computeLineMetrics();
          var accH = 0.0;
          var fitLines = 0;
          for (final lm in lines) {
            if (accH + lm.height <= availH + 0.5) {
              accH += lm.height;
              fitLines++;
            } else {
              break;
            }
          }
          if (fitLines == 0) {
            if (cur.isNotEmpty) {
              pages.add(cur);
              cur = [];
              usedH = 0.0;
              continue;
            }
            accH = lines.isNotEmpty ? lines.first.height : lineH;
          }
          final probeY = (accH - 1.0).clamp(0.0, tp.height);
          final pos = tp.getPositionForOffset(Offset(maxW, probeY));
          var splitOffset = pos.offset;
          if (splitOffset <= 0 || splitOffset > remaining.length) {
            splitOffset = remaining.length;
          }
          final head = remaining.substring(0, splitOffset);
          final tail = remaining.substring(splitOffset);
          cur.add(_PagedItem.text(i, head, addParagraphGap: tail.isEmpty));
          pages.add(cur);
          cur = [];
          usedH = 0.0;
          remaining = tail;
        }
      }
    }
    if (cur.isNotEmpty) pages.add(cur);
    if (pages.isEmpty) pages.add(const []);

    _pagesCache[chapterIdx] = pages;
    _chapterPageCounts[chapterIdx] = pages.length;
    return pages;
  }

  /// Frame-budgeted window preloader:
  /// 1. Paginates ONLY [centerChapter] immediately (< 8ms instant open!).
  /// 2. Yields between adjacent chapters (`[center - 2 .. center + 3]` + short
  ///    chapters until >= 10 pages ahead are ready) so the UI never stutters.
  /// 3. LRU-evicts chapters far from [centerChapter] to keep RAM tiny (< 2 MB).
  Future<void> _preloadWindowAround(
    int centerChapter, {
    bool rebuildTrack = true,
  }) async {
    final m = _manifest;
    if (m == null || _viewportSize == Size.zero) return;
    final epoch = _layoutEpoch;

    // 1. Instant first-frame paginate of the current chapter only
    final curBlocks = await _getOrLoadBlocks(centerChapter);
    if (epoch != _layoutEpoch || !mounted) return;
    _paginateChapter(centerChapter, curBlocks, _viewportSize, _safePadding);
    if (rebuildTrack && _flatPages.isEmpty) {
      _rebuildFlatTrack(
        centerChapter,
        centerChapter,
        anchorChapter: _chapterIndex,
        anchorBlock: _currentBlockIndex,
      );
    }

    // 2. Wait for the book-open route transition to finish BEFORE paginating
    //    neighbor chapters so the 3D cover animation runs at locked 60/120fps
    //    with zero TextPainter or setState jitter on the UI thread.
    final routeAnim = ModalRoute.of(context)?.animation;
    if (routeAnim != null && !routeAnim.isCompleted) {
      final done = Completer<void>();
      void onStatus(AnimationStatus status) {
        if (status == AnimationStatus.completed ||
            status == AnimationStatus.dismissed) {
          routeAnim.removeStatusListener(onStatus);
          if (!done.isCompleted) done.complete();
        }
      }
      routeAnim.addStatusListener(onStatus);
      await done.future.timeout(
        const Duration(milliseconds: 1200),
        onTimeout: () => routeAnim.removeStatusListener(onStatus),
      );
    } else {
      await Future<void>.delayed(const Duration(milliseconds: 24));
    }
    if (epoch != _layoutEpoch || !mounted) return;

    final start = (centerChapter - 2).clamp(0, m.chapters.length - 1);
    var end = (centerChapter + 3).clamp(0, m.chapters.length - 1);

    for (var ci = start; ci <= end; ci++) {
      if (ci == centerChapter) continue;
      if (epoch != _layoutEpoch || !mounted) return;
      if (!_pagesCache.containsKey(ci)) {
        final b = await _getOrLoadBlocks(ci);
        if (epoch != _layoutEpoch || !mounted) return;
        _paginateChapter(ci, b, _viewportSize, _safePadding);
        await Future<void>.delayed(const Duration(milliseconds: 12));
      }
    }

    // Guarantee >= 10 pages ready ahead for rapid flipping through short chapters
    var aheadPages = 0;
    for (var ci = centerChapter + 1; ci <= end; ci++) {
      aheadPages += _pagesCache[ci]?.length ?? 0;
    }
    while (aheadPages < 10 && end + 1 < m.chapters.length) {
      end++;
      if (epoch != _layoutEpoch || !mounted) return;
      final b = await _getOrLoadBlocks(end);
      if (epoch != _layoutEpoch || !mounted) return;
      final pages = _paginateChapter(end, b, _viewportSize, _safePadding);
      aheadPages += pages.length;
      await Future<void>.delayed(const Duration(milliseconds: 12));
    }

    if (epoch != _layoutEpoch || !mounted) return;
    if (rebuildTrack) {
      _rebuildFlatTrack(
        start,
        end,
        anchorChapter: _chapterIndex,
        anchorBlock: _currentBlockIndex,
      );
    } else if (mounted) {
      setState(() {});
    }

    // 3. Evict distant chapters (> 14 away) to keep memory usage ultra-low
    if (_blocksCache.length > 16) {
      _blocksCache.removeWhere((k, _) => (k - centerChapter).abs() > 14);
    }
    if (_pagesCache.length > 16) {
      _pagesCache.removeWhere((k, _) => (k - centerChapter).abs() > 14);
    }
  }

  void _rebuildFlatTrack(
    int startCh,
    int endCh, {
    required int anchorChapter,
    required int anchorBlock,
    bool jumpToEndOfAnchor = false,
  }) {
    final flat = <_FlatPage>[];
    for (var ci = startCh; ci <= endCh; ci++) {
      final chPages = _pagesCache[ci];
      if (chPages == null) continue;
      for (var pi = 0; pi < chPages.length; pi++) {
        flat.add(_FlatPage(
          chapterIndex: ci,
          pageInChapter: pi,
          items: chPages[pi],
        ));
      }
    }
    if (flat.isEmpty) return;

    var targetFlatIdx = 0;
    if (jumpToEndOfAnchor) {
      for (var i = flat.length - 1; i >= 0; i--) {
        if (flat[i].chapterIndex == anchorChapter) {
          targetFlatIdx = i;
          break;
        }
      }
    } else {
      var found = false;
      for (var i = 0; i < flat.length; i++) {
        if (flat[i].chapterIndex == anchorChapter &&
            flat[i].items.any((it) => it.blockIndex == anchorBlock)) {
          targetFlatIdx = i;
          found = true;
          break;
        }
      }
      if (!found) {
        for (var i = 0; i < flat.length; i++) {
          if (flat[i].chapterIndex == anchorChapter) {
            targetFlatIdx = i;
            break;
          }
        }
      }
    }

    _winStartChapter = startCh;
    _winEndChapter = endCh;
    _flatPages = flat;
    _flatPageIndex = targetFlatIdx;
    _pageCtrl?.dispose();
    _pageCtrl = PageController(initialPage: targetFlatIdx);
    _pageViewKeySeq++;
    if (mounted) setState(() {});
  }

  Future<void> _jumpToChapter(
    int index, {
    int startBlock = 0,
    bool jumpToEnd = false,
    bool resumeTts = false,
  }) async {
    final m = _manifest;
    if (m == null || index < 0 || index >= m.chapters.length) return;
    final hasCache = _blocksCache.containsKey(index);
    if (!hasCache) {
      setState(() {
        _loading = true;
        _error = null;
        _chapterIndex = index;
        _blockKeys.clear();
      });
    } else {
      _chapterIndex = index;
      _blockKeys.clear();
    }

    final blocks = await _getOrLoadBlocks(index);
    if (!mounted) return;
    final safeBlock =
        blocks.isEmpty ? 0 : startBlock.clamp(0, blocks.length - 1);

    setState(() {
      _blocks = blocks;
      _currentBlockIndex = safeBlock;
      _scrollOverscrollAccum = 0.0;
      _loading = false;
    });
    _persistProgress();

    if (!_effectiveScrollMode && _viewportSize != Size.zero) {
      _paginateChapter(index, blocks, _viewportSize, _safePadding);
      if (index >= _winStartChapter &&
          index <= _winEndChapter &&
          _flatPages.isNotEmpty) {
        // Already in track — jump instantaneously without rebuilding PageView!
        var target = -1;
        if (jumpToEnd) {
          for (var i = _flatPages.length - 1; i >= 0; i--) {
            if (_flatPages[i].chapterIndex == index) {
              target = i;
              break;
            }
          }
        } else {
          for (var i = 0; i < _flatPages.length; i++) {
            if (_flatPages[i].chapterIndex == index &&
                _flatPages[i].items.any((it) => it.blockIndex == safeBlock)) {
              target = i;
              break;
            }
          }
          if (target < 0) {
            target = _flatPages.indexWhere((fp) => fp.chapterIndex == index);
          }
        }
        if (target >= 0 && _pageCtrl != null && _pageCtrl!.hasClients) {
          _flatPageIndex = target;
          _pageCtrl!.jumpToPage(target);
        }
        unawaited(_preloadWindowAround(index, rebuildTrack: false));
      } else {
        await _preloadWindowAround(index, rebuildTrack: true);
      }
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollCtrl.hasClients) return;
        if (jumpToEnd) {
          _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
        } else if (safeBlock > 0 && blocks.length > 1) {
          final ratio = safeBlock / blocks.length;
          _scrollCtrl.jumpTo(
            (_scrollCtrl.position.maxScrollExtent * ratio)
                .clamp(0.0, _scrollCtrl.position.maxScrollExtent),
          );
        } else {
          _scrollCtrl.jumpTo(0);
        }
      });
      if (_viewportSize != Size.zero) {
        unawaited(_preloadWindowAround(index, rebuildTrack: false));
      }
    }

    if (resumeTts) {
      _startTtsFrom(index, 0);
    }
  }

  /// O(1) global page stats (exact for visited/preloaded chapters, calibrated average
  /// for unvisited chapters — zero UI freeze even on 5000-chapter novels).
  ({int current, int total, double percent}) _globalPageStats({
    int? overrideChapter,
  }) {
    final m = _manifest;
    if (m == null || m.chapters.isEmpty) {
      return (current: 1, total: 1, percent: 0);
    }
    final targetCh = (overrideChapter ?? _chapterIndex)
        .clamp(0, m.chapters.length - 1);
    var pagesBefore = 0;
    var knownTotal = 0;
    var knownCount = 0;
    for (var ci = 0; ci < m.chapters.length; ci++) {
      final cnt = _chapterPageCounts[ci];
      if (cnt != null) {
        knownTotal += cnt;
        knownCount++;
        if (ci < targetCh) pagesBefore += cnt;
      }
    }
    final avg = knownCount > 0 ? (knownTotal / knownCount) : 4.0;
    for (var ci = 0; ci < m.chapters.length; ci++) {
      if (!_chapterPageCounts.containsKey(ci)) {
        final est = avg.round().clamp(1, 50);
        knownTotal += est;
        if (ci < targetCh) pagesBefore += est;
      }
    }

    int pageInCh = 0;
    if (overrideChapter == null) {
      if (!_effectiveScrollMode &&
          _flatPageIndex >= 0 &&
          _flatPageIndex < _flatPages.length) {
        pageInCh = _flatPages[_flatPageIndex].pageInChapter;
      } else {
        final chTotal = _chapterPageCounts[targetCh] ?? 1;
        final ratio = _blocks.length <= 1
            ? 0.0
            : (_currentBlockIndex / (_blocks.length - 1)).clamp(0.0, 1.0);
        pageInCh = (ratio * (chTotal - 1)).round().clamp(0, chTotal - 1);
      }
    }
    final total = knownTotal.clamp(1, 9999999);
    final current = (pagesBefore + pageInCh + 1).clamp(1, total);
    final pct = (current * 100.0 / total).clamp(0.0, 100.0);
    return (current: current, total: total, percent: pct);
  }

  void _persistProgress() {
    final m = _manifest;
    if (m == null || m.chapters.isEmpty) return;
    final ch = m.chapters[_chapterIndex];
    widget.store.updateProgress(
      comic: widget.summary,
      chapterId: ch.id,
      chapterTitle: ch.title,
      chapterIndex: _chapterIndex,
      pageIndex: _currentBlockIndex,
      totalPages: _blocks.length,
      localArchivePath: widget.novelDirPath,
    );
  }

  void _onScrollChanged() {
    if (!_scrollCtrl.hasClients || _blocks.isEmpty) return;
    final topBlock = _detectTopVisibleScrollBlock();
    if (topBlock != null && topBlock != _currentBlockIndex) {
      _currentBlockIndex = topBlock;
      _persistProgress();
    }
  }

  /// Finds the topmost text/image block currently visible in scroll viewport
  /// so TTS and auto-scroll-exit always match EXACTLY what the user sees!
  int? _detectTopVisibleScrollBlock() {
    final topEdge = MediaQuery.paddingOf(context).top + 20;
    int? bestIdx;
    double bestDist = double.infinity;
    for (final entry in _blockKeys.entries) {
      final ctx = entry.value.currentContext;
      if (ctx == null) continue;
      final ro = ctx.findRenderObject();
      if (ro is! RenderBox || !ro.hasSize) continue;
      final y = ro.localToGlobal(Offset.zero).dy;
      final bottom = y + ro.size.height;
      if (bottom > topEdge) {
        final dist = (y - topEdge).abs();
        if (dist < bestDist) {
          bestDist = dist;
          bestIdx = entry.key;
        }
      }
    }
    if (bestIdx != null) return bestIdx;
    if (_scrollCtrl.hasClients && _scrollCtrl.position.maxScrollExtent > 0) {
      final ratio =
          (_scrollCtrl.offset / _scrollCtrl.position.maxScrollExtent)
              .clamp(0.0, 1.0);
      return (ratio * (_blocks.length - 1)).round().clamp(0, _blocks.length - 1);
    }
    return null;
  }

  /// What-you-see-is-what-you-hear anchor block for starting TTS.
  int _currentVisibleStartBlock() {
    if (!_effectiveScrollMode &&
        _flatPageIndex >= 0 &&
        _flatPageIndex < _flatPages.length) {
      final items = _flatPages[_flatPageIndex].items;
      for (final it in items) {
        if (it.blockIndex >= 0) return it.blockIndex;
      }
    }
    return _detectTopVisibleScrollBlock() ?? _currentBlockIndex;
  }

  // ---- Native platform helpers ----
  void _applyNativePreferences() {
    _setKeepScreenOn(widget.store.readerKeepScreenOn);
    _setVolumeKeyPaging(widget.store.readerVolumeKeyPaging);
    _applyImmersive(widget.store.readerFullscreen);
    if (widget.store.readerCustomBrightness) {
      _setWindowBrightness(widget.store.readerBrightness);
    } else {
      _setWindowBrightness(-1.0);
    }
  }

  Future<void> _setKeepScreenOn(bool enabled) async {
    try {
      await _nativeChannel.invokeMethod('setKeepScreenOn', enabled);
    } catch (_) {}
  }

  Future<void> _setVolumeKeyPaging(bool enabled) async {
    try {
      await _nativeChannel.invokeMethod('setVolumeKeyPaging', enabled);
    } catch (_) {}
  }

  Future<void> _setWindowBrightness(double value) async {
    try {
      await _nativeChannel.invokeMethod('setWindowBrightness', value);
    } catch (_) {}
  }

  void _applyImmersive(bool fullscreen) {
    if (fullscreen) {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    } else {
      SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    }
  }

  void _startStatusTimer() {
    _updateClockAndBattery();
    _statusTimer = Timer.periodic(
      const Duration(seconds: 30),
      (_) => _updateClockAndBattery(),
    );
  }

  Future<void> _updateClockAndBattery() async {
    final now = DateTime.now();
    final t =
        '${now.hour.toString().padLeft(2, '0')}:${now.minute.toString().padLeft(2, '0')}';
    int bat = _batteryLevel;
    try {
      final b = await _nativeChannel.invokeMethod<int>('getBatteryLevel');
      if (b != null) bat = b;
    } catch (_) {}
    if (mounted) {
      setState(() {
        _clockText = t;
        _batteryLevel = bat;
      });
    }
  }

  Future<dynamic> _handleNativeCall(MethodCall call) async {
    if (!mounted) return;
    if (call.method == 'onVolumeKey') {
      final dir = call.arguments?.toString();
      if (dir == 'up') {
        _turnPageOrScroll(forward: false);
      } else if (dir == 'down') {
        _turnPageOrScroll(forward: true);
      }
    } else if (call.method == 'onTtsDone') {
      final id = call.arguments?.toString() ?? '';
      if (_ttsPlaying && id == 'u_$_ttsUtteranceSeq') {
        _startTtsFrom(_ttsChapterIndex, _ttsBlockIndex + 1);
      }
    } else if (call.method == 'onTtsError') {
      final id = call.arguments?.toString() ?? '';
      if (id == 'INIT_FAILED') {
        _stopTts();
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(content: Text('系统未安装可用语音引擎（TTS）')),
          );
        }
      } else if (_ttsPlaying && id == 'u_$_ttsUtteranceSeq') {
        _startTtsFrom(_ttsChapterIndex, _ttsBlockIndex + 1);
      }
    }
  }

  // ---- Auto-scroll (Scheme A: temporary scroll, restores paged mode on stop) ----
  void _startAutoScroll() {
    WenkuHaptics.tap();
    _stopTts();
    final wasPaged = !widget.store.novelScrollMode;
    final anchorBlock = _currentVisibleStartBlock();
    _lastTick = Duration.zero;
    _autoScrollTicker?.dispose();
    _autoScrollTicker = createTicker(_onAutoScrollTick)..start();
    setState(() {
      _autoScrolling = true;
      _tempScrollForAutoScroll = wasPaged;
      _currentBlockIndex = anchorBlock;
      _chromeVisible = false;
    });
    if (wasPaged) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !_scrollCtrl.hasClients || _blocks.length <= 1) return;
        final ratio =
            (anchorBlock / (_blocks.length - 1)).clamp(0.0, 1.0);
        _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent * ratio);
      });
    }
  }

  void _stopAutoScroll({bool updateUi = true}) {
    _autoScrollTicker?.stop();
    _autoScrollTicker?.dispose();
    _autoScrollTicker = null;
    _lastTick = Duration.zero;
    final restorePaged = _tempScrollForAutoScroll;
    final anchorBlock = _detectTopVisibleScrollBlock() ?? _currentBlockIndex;
    _tempScrollForAutoScroll = false;
    _autoScrolling = false;
    if (updateUi && mounted) {
      setState(() => _currentBlockIndex = anchorBlock);
      if (restorePaged && _viewportSize != Size.zero) {
        _preloadWindowAround(_chapterIndex, rebuildTrack: true);
      }
    }
  }

  void _onAutoScrollTick(Duration elapsed) {
    if (!_autoScrolling || _pointerDown || !_scrollCtrl.hasClients || _loading) {
      _lastTick = elapsed;
      return;
    }
    if (_lastTick == Duration.zero) {
      _lastTick = elapsed;
      return;
    }
    final dtSec = (elapsed - _lastTick).inMicroseconds / 1e6;
    _lastTick = elapsed;
    if (dtSec <= 0 || dtSec > 0.25) return;

    final pos = _scrollCtrl.position;
    final next = pos.pixels + widget.store.novelAutoScrollSpeed * dtSec;
    if (next >= pos.maxScrollExtent) {
      final m = _manifest;
      if (m != null && _chapterIndex + 1 < m.chapters.length) {
        _jumpToChapter(_chapterIndex + 1, startBlock: 0);
      } else {
        _stopAutoScroll();
      }
    } else {
      _scrollCtrl.jumpTo(next);
    }
  }

  // ---- Native TTS (What-you-see-is-what-you-hear + engine/voice selection) ----
  Future<void> _startTtsFrom(int chapterIdx, int startBlockIdx) async {
    final m = _manifest;
    if (m == null || chapterIdx < 0 || chapterIdx >= m.chapters.length) {
      _stopTts();
      return;
    }
    _stopAutoScroll();
    if (chapterIdx != _chapterIndex) {
      await _jumpToChapter(chapterIdx, startBlock: startBlockIdx);
      if (!mounted) return;
    }
    final blocks = await _getOrLoadBlocks(chapterIdx);
    if (!mounted) return;

    var idx = startBlockIdx.clamp(0, blocks.isEmpty ? 0 : blocks.length - 1);
    while (idx < blocks.length &&
        (blocks[idx].isImage || blocks[idx].text.trim().isEmpty)) {
      idx++;
    }
    if (idx >= blocks.length) {
      if (chapterIdx + 1 < m.chapters.length) {
        await _startTtsFrom(chapterIdx + 1, 0);
      } else {
        _stopTts();
      }
      return;
    }

    _ttsUtteranceSeq++;
    final seqId = 'u_$_ttsUtteranceSeq';
    setState(() {
      _ttsPlaying = true;
      _ttsChapterIndex = chapterIdx;
      _ttsBlockIndex = idx;
      _currentBlockIndex = idx;
    });
    _persistProgress();
    _followBlockInView(chapterIdx, idx);

    try {
      await _nativeChannel.invokeMethod('ttsSpeak', {
        'text': blocks[idx].text,
        'rate': widget.store.novelTtsRate,
        'utteranceId': seqId,
        'engine': widget.store.novelTtsEngine,
        'voice': widget.store.novelTtsVoice,
      });
    } catch (_) {
      _stopTts();
    }
  }

  void _stepTtsParagraph(int delta) {
    WenkuHaptics.tap();
    final ch = _ttsChapterIndex >= 0 ? _ttsChapterIndex : _chapterIndex;
    final blocks = _blocksCache[ch] ?? _blocks;
    var target = _ttsBlockIndex + delta;
    while (target >= 0 &&
        target < blocks.length &&
        (blocks[target].isImage || blocks[target].text.trim().isEmpty)) {
      target += delta >= 0 ? 1 : -1;
    }
    if (target < 0) target = 0;
    _startTtsFrom(ch, target);
  }

  void _stopTts({bool updateUi = true}) {
    _ttsUtteranceSeq++;
    try {
      _nativeChannel.invokeMethod('ttsStop');
    } catch (_) {}
    if (updateUi && mounted) {
      setState(() => _ttsPlaying = false);
    } else {
      _ttsPlaying = false;
    }
  }

  void _cycleTtsSleepTimer() {
    WenkuHaptics.tap();
    const options = [0, 15, 30, 60];
    final nextIdx = (options.indexOf(_ttsSleepMinutes) + 1) % options.length;
    final mins = options[nextIdx];
    _ttsSleepTimer?.cancel();
    if (mins == 0) {
      setState(() {
        _ttsSleepMinutes = 0;
        _ttsSleepDeadline = null;
      });
    } else {
      final deadline = DateTime.now().add(Duration(minutes: mins));
      _ttsSleepTimer = Timer(Duration(minutes: mins), () {
        if (mounted) {
          _stopTts();
          setState(() {
            _ttsSleepMinutes = 0;
            _ttsSleepDeadline = null;
          });
        }
      });
      setState(() {
        _ttsSleepMinutes = mins;
        _ttsSleepDeadline = deadline;
      });
    }
  }

  void _followBlockInView(int chapterIdx, int blockIdx) {
    if (!_effectiveScrollMode) {
      if (_pageCtrl != null && _pageCtrl!.hasClients && _flatPages.isNotEmpty) {
        final target = _flatPages.indexWhere(
          (fp) =>
              fp.chapterIndex == chapterIdx &&
              fp.items.any((it) => it.blockIndex == blockIdx),
        );
        if (target >= 0 && target != _flatPageIndex) {
          _pageCtrl!.animateToPage(
            target,
            duration: const Duration(milliseconds: 240),
            curve: Curves.easeOutCubic,
          );
        }
      }
      return;
    }
    final key = _blockKeys[blockIdx];
    final ctx = key?.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(
        ctx,
        alignment: 0.25,
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
      );
    }
  }

  void _onLongPressParagraph(int chapterIdx, int blockIdx) {
    WenkuHaptics.tap();
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
          child: Row(
            children: [
              const Icon(Icons.headphones_outlined, size: 20),
              const SizedBox(width: 12),
              const Expanded(
                child: Text(
                  '从当前选中段落开始听书？',
                  style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w600),
                ),
              ),
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('取消'),
              ),
              const SizedBox(width: 6),
              FilledButton(
                onPressed: () {
                  Navigator.pop(ctx);
                  _startTtsFrom(chapterIdx, blockIdx);
                },
                child: const Text('开始朗读'),
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _triggerScrollEdgeChapterSwitch({required bool next}) {
    final m = _manifest;
    if (m == null || _loading) return;
    final now = DateTime.now();
    if (_lastEdgeSwitchAt != null &&
        now.difference(_lastEdgeSwitchAt!) < const Duration(milliseconds: 500)) {
      return;
    }
    if (next) {
      if (_chapterIndex + 1 >= m.chapters.length) return;
      _lastEdgeSwitchAt = now;
      WenkuHaptics.tap();
      _jumpToChapter(_chapterIndex + 1, startBlock: 0, resumeTts: _ttsPlaying);
    } else {
      if (_chapterIndex <= 0) return;
      _lastEdgeSwitchAt = now;
      WenkuHaptics.tap();
      _jumpToChapter(_chapterIndex - 1, jumpToEnd: true, resumeTts: _ttsPlaying);
    }
  }

  void _turnPageOrScroll({required bool forward}) {
    final m = _manifest;
    if (m == null) return;
    if (_effectiveScrollMode) {
      if (!_scrollCtrl.hasClients) return;
      final step = MediaQuery.sizeOf(context).height * 0.78;
      final pos = _scrollCtrl.position;
      if (forward) {
        if (pos.pixels >= pos.maxScrollExtent - 8) {
          if (_chapterIndex + 1 < m.chapters.length) {
            _jumpToChapter(_chapterIndex + 1);
          }
        } else {
          _scrollCtrl.animateTo(
            (pos.pixels + step).clamp(0.0, pos.maxScrollExtent),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      } else {
        if (pos.pixels <= 8) {
          if (_chapterIndex > 0) {
            _jumpToChapter(_chapterIndex - 1, jumpToEnd: true);
          }
        } else {
          _scrollCtrl.animateTo(
            (pos.pixels - step).clamp(0.0, pos.maxScrollExtent),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOutCubic,
          );
        }
      }
    } else {
      if (_pageCtrl == null || !_pageCtrl!.hasClients) return;
      if (forward) {
        if (_flatPageIndex + 1 < _flatPages.length) {
          _pageCtrl!.nextPage(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          );
        }
      } else {
        if (_flatPageIndex > 0) {
          _pageCtrl!.previousPage(
            duration: const Duration(milliseconds: 200),
            curve: Curves.easeOutCubic,
          );
        }
      }
    }
  }

  TextStyle _bodyTextStyle(Color fg) {
    return TextStyle(
      fontFamily: _loadedFontFamily,
      fontSize: widget.store.novelFontSize,
      height: widget.store.novelLineHeight,
      color: fg,
      letterSpacing: 0.35,
    );
  }

  // ---- Assist Console Sheet (Anti-Misclick TTS + Auto-Scroll + Voice Picker) ----
  void _openAssistConsoleSheet() {
    WenkuHaptics.tap();
    setState(() => _chromeVisible = false);
    showModalBottomSheet<void>(
      context: _sheetContext,
      isScrollControlled: true,
      backgroundColor: Theme.of(_sheetContext).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.store,
        builder: (ctx, _) {
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 34,
                      height: 4,
                      decoration: BoxDecoration(
                        color: hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('NOVEL / ASSIST', style: ArchiveDesign.codeStyle(ctx)),
                  const SizedBox(height: 5),
                  Text(
                    '听书与自动滚动',
                    style: ArchiveDesign.headingStyle(ctx, size: 19),
                  ),
                  const SizedBox(height: 14),
                  Container(height: 0.7, color: hairline),
                  const SizedBox(height: 14),
                  // Section 1: TTS
                  Row(
                    children: [
                      const Icon(Icons.headphones_outlined, size: 18),
                      const SizedBox(width: 8),
                      const Text(
                        '语音朗读（TTS）',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const Spacer(),
                      OutlinedButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          _openTtsVoicePicker();
                        },
                        style: OutlinedButton.styleFrom(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          minimumSize: const Size(0, 32),
                        ),
                        child: const Text('引擎 / 音色',
                            style: TextStyle(fontSize: 12)),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _sliderRow(
                    '语速',
                    '${widget.store.novelTtsRate.toStringAsFixed(1)}×',
                    widget.store.novelTtsRate,
                    0.5,
                    2.5,
                    (v) => widget.store.setNovelTtsRate(v),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      TextButton(
                        onPressed: () {
                          _cycleTtsSleepTimer();
                        },
                        child: Text(
                          _ttsSleepMinutes == 0
                              ? '定时关闭：关'
                              : '定时关闭：$_ttsSleepMinutes 分钟',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      const Spacer(),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          if (_ttsPlaying) {
                            _stopTts();
                          } else {
                            final startBlk = _currentVisibleStartBlock();
                            _startTtsFrom(_chapterIndex, startBlk);
                          }
                        },
                        icon: Icon(
                          _ttsPlaying
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                        ),
                        label: Text(_ttsPlaying ? '停止朗读' : '从当前页开始朗读'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Container(height: 0.7, color: hairline),
                  const SizedBox(height: 14),
                  // Section 2: Auto-Scroll (Scheme A)
                  const Row(
                    children: [
                      Icon(Icons.swap_vert_rounded, size: 18),
                      SizedBox(width: 8),
                      Text(
                        '自动滚动',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  _sliderRow(
                    '速度',
                    widget.store.novelAutoScrollSpeed.toStringAsFixed(0),
                    widget.store.novelAutoScrollSpeed,
                    15,
                    150,
                    (v) => widget.store.setNovelAutoScrollSpeed(v),
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          '停止后自动恢复原翻页模式',
                          style: TextStyle(
                            fontSize: 12,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                      FilledButton.icon(
                        onPressed: () {
                          Navigator.pop(ctx);
                          if (_autoScrolling) {
                            _stopAutoScroll();
                          } else {
                            _startAutoScroll();
                          }
                        },
                        icon: Icon(
                          _autoScrolling
                              ? Icons.stop_rounded
                              : Icons.play_arrow_rounded,
                          size: 18,
                        ),
                        label: Text(_autoScrolling ? '停止滚动' : '开始自动滚动'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Future<void> _openTtsVoicePicker() async {
    WenkuHaptics.tap();
    Map<dynamic, dynamic>? data;
    try {
      data = await _nativeChannel.invokeMethod<Map<dynamic, dynamic>>(
        'ttsGetEnginesAndVoices',
        widget.store.novelTtsEngine,
      );
    } catch (_) {}
    if (!mounted) return;
    final engines = (data?['engines'] as List? ?? const [])
        .whereType<Map>()
        .map((e) => (
              name: e['name']?.toString() ?? '',
              label: e['label']?.toString() ?? '',
            ))
        .toList();
    final voices = (data?['voices'] as List? ?? const [])
        .whereType<Map>()
        .map((v) => (
              name: v['name']?.toString() ?? '',
              locale: v['locale']?.toString() ?? '',
            ))
        .toList();
    final activeEngine = widget.store.novelTtsEngine.isNotEmpty
        ? widget.store.novelTtsEngine
        : (data?['defaultEngine']?.toString() ?? '');

    await showModalBottomSheet<void>(
      context: _sheetContext,
      isScrollControlled: true,
      backgroundColor: Theme.of(_sheetContext).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        final scheme = Theme.of(ctx).colorScheme;
        final hairline = ArchiveDesign.hairlineOf(ctx);
        final maxH = MediaQuery.of(ctx).size.height * 0.78;
        return SafeArea(
          top: false,
          child: ConstrainedBox(
            constraints: BoxConstraints(maxHeight: maxH),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SizedBox(height: 10),
                Center(
                  child: Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text('TTS / ENGINE & VOICE',
                          style: ArchiveDesign.codeStyle(ctx)),
                      const SizedBox(height: 5),
                      Text('选择语音引擎与音色',
                          style: ArchiveDesign.headingStyle(ctx, size: 19)),
                    ],
                  ),
                ),
                Container(height: 0.7, color: hairline),
                Flexible(
                  child: ListView(
                    shrinkWrap: true,
                    padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                    children: [
                      Text('已安装语音引擎',
                          style: TextStyle(
                              fontSize: 12.5, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      if (engines.isEmpty)
                        Text('未检测到可用系统 TTS 引擎',
                            style: TextStyle(color: scheme.onSurfaceVariant))
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final eng in engines)
                              ArchiveFilterChip(
                                label: eng.label.isNotEmpty
                                    ? eng.label
                                    : eng.name,
                                selected: eng.name == activeEngine,
                                onTap: () async {
                                  WenkuHaptics.tap();
                                  await widget.store.setNovelTtsEngine(eng.name);
                                  if (ctx.mounted) {
                                    Navigator.pop(ctx);
                                    _openTtsVoicePicker();
                                  }
                                },
                              ),
                          ],
                        ),
                      const SizedBox(height: 16),
                      Text('当前引擎可用音色（中文优先）',
                          style: TextStyle(
                              fontSize: 12.5, color: scheme.onSurfaceVariant)),
                      const SizedBox(height: 8),
                      if (voices.isEmpty)
                        Text('当前引擎使用默认音色',
                            style: TextStyle(color: scheme.onSurfaceVariant))
                      else
                        for (final v in voices) ...[
                          ListTile(
                            dense: true,
                            contentPadding: EdgeInsets.zero,
                            title: Text(v.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(fontSize: 13.5)),
                            subtitle: Text(v.locale,
                                style: TextStyle(
                                    fontSize: 11.5,
                                    color: scheme.onSurfaceVariant)),
                            trailing: widget.store.novelTtsVoice == v.name
                                ? Icon(Icons.check_rounded,
                                    size: 18, color: scheme.primary)
                                : null,
                            onTap: () async {
                              WenkuHaptics.tap();
                              await widget.store.setNovelTtsVoice(v.name);
                              if (ctx.mounted) {
                                Navigator.pop(ctx);
                                ScaffoldMessenger.of(context).showSnackBar(
                                  SnackBar(content: Text('已切换音色：${v.name}')),
                                );
                              }
                            },
                          ),
                          Container(height: 0.65, color: hairline),
                        ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  void _toggleNightPaperQuick() {
    WenkuHaptics.tap();
    _setActivePaper(
      _activePaper.isDark
          ? widget.store.novelLightPaper
          : widget.store.novelDarkPaper,
    );
  }

  // ---- TOC, Search, Settings Sheets ----
  void _openTocSheet() {
    final m = _manifest;
    if (m == null) return;
    WenkuHaptics.tap();
    var reversed = false;
    showModalBottomSheet<void>(
      context: _sheetContext,
      isScrollControlled: true,
      backgroundColor: Theme.of(_sheetContext).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          final maxH = MediaQuery.of(ctx).size.height * 0.78;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 14, 10),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('NOVEL / CONTENTS',
                                  style: ArchiveDesign.codeStyle(ctx)),
                              const SizedBox(height: 4),
                              Text(
                                '目录（共 ${m.chapters.length} 章）',
                                style: ArchiveDesign.headingStyle(ctx, size: 19),
                              ),
                            ],
                          ),
                        ),
                        TextButton(
                          onPressed: () {
                            WenkuHaptics.tap();
                            setSheet(() => reversed = !reversed);
                          },
                          child: Text(reversed ? '正序' : '倒序'),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 0.7, color: hairline),
                  Expanded(
                    child: ListView.separated(
                      padding: const EdgeInsets.fromLTRB(20, 6, 20, 20),
                      itemCount: m.chapters.length,
                      separatorBuilder: (_, _) =>
                          Container(height: 0.65, color: hairline),
                      itemBuilder: (_, idx) {
                        final realIdx =
                            reversed ? (m.chapters.length - 1 - idx) : idx;
                        final ch = m.chapters[realIdx];
                        final active = realIdx == _chapterIndex;
                        return InkWell(
                          onTap: () {
                            Navigator.pop(ctx);
                            setState(() => _chromeVisible = false);
                            _jumpToChapter(realIdx, startBlock: 0);
                          },
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 13),
                            child: Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    ch.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize: 14,
                                      fontWeight: active
                                          ? FontWeight.w700
                                          : FontWeight.w400,
                                      color: active
                                          ? scheme.primary
                                          : scheme.onSurface,
                                    ),
                                  ),
                                ),
                                if (active)
                                  Text(
                                    '当前',
                                    style: ArchiveDesign.codeStyle(ctx,
                                        color: scheme.primary),
                                  ),
                              ],
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  void _openSearchSheet() {
    final m = _manifest;
    if (m == null) return;
    WenkuHaptics.tap();
    final ctrl = TextEditingController();
    var searching = false;
    var results = <NovelSearchResult>[];

    showModalBottomSheet<void>(
      context: _sheetContext,
      isScrollControlled: true,
      backgroundColor: Theme.of(_sheetContext).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          final maxH = MediaQuery.of(ctx).size.height * 0.82;

          Future<void> runSearch() async {
            final q = ctrl.text.trim();
            if (q.isEmpty) return;
            setSheet(() => searching = true);
            final hits = await LocalNovelManager.instance
                .searchInNovel(widget.novelDirPath, m, q);
            if (!ctx.mounted) return;
            setSheet(() {
              results = hits;
              searching = false;
            });
          }

          return SafeArea(
            top: false,
            child: Padding(
              padding: EdgeInsets.only(
                bottom: MediaQuery.of(ctx).viewInsets.bottom,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: maxH),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const SizedBox(height: 10),
                    Container(
                      width: 34,
                      height: 4,
                      decoration: BoxDecoration(
                        color: hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('NOVEL / SEARCH',
                              style: ArchiveDesign.codeStyle(ctx)),
                          const SizedBox(height: 5),
                          Text('全文搜索',
                              style: ArchiveDesign.headingStyle(ctx, size: 19)),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: TextField(
                                  controller: ctrl,
                                  autofocus: true,
                                  textInputAction: TextInputAction.search,
                                  onSubmitted: (_) => runSearch(),
                                  decoration: const InputDecoration(
                                    hintText: '输入关键词搜索全书正文...',
                                    isDense: true,
                                    border: OutlineInputBorder(),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              FilledButton(
                                onPressed: searching ? null : runSearch,
                                child: const Text('搜索'),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    Container(height: 0.7, color: hairline),
                    if (searching)
                      const Padding(
                        padding: EdgeInsets.all(28),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    else if (results.isEmpty && ctrl.text.trim().isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.all(28),
                        child: Text(
                          '未找到匹配片段',
                          style: TextStyle(color: scheme.onSurfaceVariant),
                        ),
                      )
                    else
                      Flexible(
                        child: ListView.separated(
                          shrinkWrap: true,
                          padding: const EdgeInsets.fromLTRB(20, 8, 20, 20),
                          itemCount: results.length,
                          separatorBuilder: (_, _) =>
                              Container(height: 0.65, color: hairline),
                          itemBuilder: (_, idx) {
                            final hit = results[idx];
                            return InkWell(
                              onTap: () {
                                Navigator.pop(ctx);
                                setState(() => _chromeVisible = false);
                                _jumpToChapter(
                                  hit.chapterIndex,
                                  startBlock: hit.blockIndex,
                                );
                              },
                              child: Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 10),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      hit.chapterTitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.primary,
                                      ),
                                    ),
                                    const SizedBox(height: 4),
                                    Text(
                                      hit.snippet,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 13.5,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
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

  void _openSettingsSheet() {
    WenkuHaptics.tap();
    showModalBottomSheet<void>(
      context: _sheetContext,
      isScrollControlled: true,
      backgroundColor: Theme.of(_sheetContext).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => ListenableBuilder(
        listenable: widget.store,
        builder: (ctx, _) {
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          final maxH = MediaQuery.of(ctx).size.height * 0.84;

          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const SizedBox(height: 10),
                  Container(
                    width: 34,
                    height: 4,
                    decoration: BoxDecoration(
                      color: hairline,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                    child: Align(
                      alignment: Alignment.centerLeft,
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text('NOVEL / TYPOGRAPHY',
                              style: ArchiveDesign.codeStyle(ctx)),
                          const SizedBox(height: 5),
                          Text('排版与阅读设置',
                              style: ArchiveDesign.headingStyle(ctx, size: 19)),
                        ],
                      ),
                    ),
                  ),
                  Container(height: 0.7, color: hairline),
                  Flexible(
                    child: ListView(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 24),
                      children: [
                        Text('纸色主题',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: scheme.onSurfaceVariant)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final t in NovelPaperTheme.values)
                              ArchiveFilterChip(
                                label: t.label,
                                selected: _activePaper == t,
                                onTap: () {
                                  WenkuHaptics.tap();
                                  _setActivePaper(t);
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Text('翻页方式',
                            style: TextStyle(
                                fontSize: 12.5,
                                color: scheme.onSurfaceVariant)),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          children: [
                            ArchiveFilterChip(
                              label: '上下滚动',
                              selected: widget.store.novelScrollMode,
                              onTap: () {
                                WenkuHaptics.tap();
                                widget.store.setNovelScrollMode(true);
                              },
                            ),
                            ArchiveFilterChip(
                              label: '左右翻页',
                              selected: !widget.store.novelScrollMode,
                              onTap: () {
                                WenkuHaptics.tap();
                                _stopAutoScroll();
                                widget.store.setNovelScrollMode(false);
                              },
                            ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _sliderRow(
                          '字号',
                          widget.store.novelFontSize.toStringAsFixed(0),
                          widget.store.novelFontSize,
                          13,
                          28,
                          (v) => widget.store.setNovelFontSize(v),
                        ),
                        _sliderRow(
                          '行距',
                          widget.store.novelLineHeight.toStringAsFixed(2),
                          widget.store.novelLineHeight,
                          1.3,
                          2.4,
                          (v) => widget.store.setNovelLineHeight(v),
                        ),
                        _sliderRow(
                          '段距',
                          widget.store.novelParagraphSpacing.toStringAsFixed(0),
                          widget.store.novelParagraphSpacing,
                          4,
                          28,
                          (v) => widget.store.setNovelParagraphSpacing(v),
                        ),
                        _sliderRow(
                          '页边距',
                          widget.store.novelHorizontalPadding.toStringAsFixed(0),
                          widget.store.novelHorizontalPadding,
                          12,
                          40,
                          (v) => widget.store.setNovelHorizontalPadding(v),
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('首行缩进（空两格）',
                              style: TextStyle(fontSize: 14)),
                          value: widget.store.novelIndent,
                          onChanged: (v) {
                            WenkuHaptics.tap();
                            widget.store.setNovelIndent(v);
                          },
                        ),
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('正文字体',
                              style: TextStyle(fontSize: 14)),
                          subtitle: Text(
                            widget.store.novelCustomFontName.isEmpty
                                ? '系统默认字体'
                                : widget.store.novelCustomFontName,
                            style: TextStyle(
                                fontSize: 12, color: scheme.onSurfaceVariant),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (widget.store.novelCustomFontName.isNotEmpty)
                                TextButton(
                                  onPressed: () async {
                                    await widget.store.setNovelCustomFont('', '');
                                    if (mounted) {
                                      setState(() => _loadedFontFamily = null);
                                    }
                                  },
                                  child: const Text('恢复默认'),
                                ),
                              OutlinedButton(
                                onPressed: () async {
                                  final f = await openFile(
                                    acceptedTypeGroups: const [
                                      XTypeGroup(
                                        label: '字体文件 (.ttf / .otf)',
                                        extensions: ['ttf', 'otf'],
                                      ),
                                    ],
                                  );
                                  if (f == null) return;
                                  try {
                                    final imported = await LocalNovelManager
                                        .instance
                                        .importCustomFont(f.path);
                                    await widget.store.setNovelCustomFont(
                                      imported.path,
                                      imported.name,
                                    );
                                    if (mounted) {
                                      setState(() {
                                        _loadedFontFamily =
                                            LocalNovelManager.userFontFamily;
                                        _layoutSig = '';
                                      });
                                    }
                                  } catch (e) {
                                    if (ctx.mounted) {
                                      ScaffoldMessenger.of(ctx).showSnackBar(
                                        SnackBar(content: Text('导入字体失败：$e')),
                                      );
                                    }
                                  }
                                },
                                child: const Text('导入字体'),
                              ),
                            ],
                          ),
                        ),
                        Divider(height: 20, color: hairline),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('屏幕常亮',
                              style: TextStyle(fontSize: 14)),
                          value: widget.store.readerKeepScreenOn,
                          onChanged: (v) {
                            widget.store.setReaderKeepScreenOn(v);
                            _setKeepScreenOn(v);
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('音量键翻页',
                              style: TextStyle(fontSize: 14)),
                          value: widget.store.readerVolumeKeyPaging,
                          onChanged: (v) {
                            widget.store.setReaderVolumeKeyPaging(v);
                            _setVolumeKeyPaging(v);
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('全屏沉浸',
                              style: TextStyle(fontSize: 14)),
                          value: widget.store.readerFullscreen,
                          onChanged: (v) {
                            widget.store.setReaderFullscreen(v);
                            _applyImmersive(v);
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: const Text('自定义屏幕亮度',
                              style: TextStyle(fontSize: 14)),
                          value: widget.store.readerCustomBrightness,
                          onChanged: (v) {
                            widget.store.setReaderCustomBrightness(v);
                            _setWindowBrightness(
                              v ? widget.store.readerBrightness : -1.0,
                            );
                          },
                        ),
                        if (widget.store.readerCustomBrightness)
                          Slider(
                            value: widget.store.readerBrightness,
                            min: 0.05,
                            max: 1.0,
                            onChanged: (v) {
                              widget.store.setReaderBrightness(v);
                              _setWindowBrightness(v);
                            },
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  Widget _sliderRow(
    String label,
    String valueText,
    double value,
    double min,
    double max,
    ValueChanged<double> onChanged,
  ) {
    return Row(
      children: [
        SizedBox(
          width: 48,
          child: Text(label, style: const TextStyle(fontSize: 13.5)),
        ),
        Expanded(
          child: Slider(
            value: value.clamp(min, max),
            min: min,
            max: max,
            onChanged: onChanged,
          ),
        ),
        SizedBox(
          width: 38,
          child: Text(
            valueText,
            textAlign: TextAlign.right,
            style: const TextStyle(fontFamily: 'ReadingDisplay', fontSize: 12),
          ),
        ),
      ],
    );
  }

  void _openIllustrationPreview(String imagePath) {
    WenkuHaptics.tap();
    Navigator.of(context).push(
      PageRouteBuilder<void>(
        opaque: true,
        pageBuilder: (_, _, _) => _IllustrationPreviewPage(imagePath: imagePath),
        transitionsBuilder: (_, anim, _, child) =>
            FadeTransition(opacity: anim, child: child),
      ),
    );
  }

  Widget _buildScrollBlockWidget(
      int idx, Color fg, Color muted, Color highlightBg) {
    final b = _blocks[idx];
    final key = _blockKeys.putIfAbsent(idx, () => GlobalKey());
    if (b.isImage) {
      return Padding(
        key: key,
        padding: EdgeInsets.only(bottom: widget.store.novelParagraphSpacing),
        child: GestureDetector(
          onTap: () => _openIllustrationPreview(b.imagePath),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(6),
            child: Image.file(
              File(b.imagePath),
              fit: BoxFit.contain,
              errorBuilder: (_, _, _) => const SizedBox.shrink(),
            ),
          ),
        ),
      );
    }
    final display = widget.store.novelIndent ? '\u3000\u3000${b.text}' : b.text;
    final speaking =
        _ttsPlaying && _ttsChapterIndex == _chapterIndex && idx == _ttsBlockIndex;
    return GestureDetector(
      key: key,
      onLongPress: () => _onLongPressParagraph(_chapterIndex, idx),
      child: Container(
        margin: EdgeInsets.only(bottom: widget.store.novelParagraphSpacing),
        padding: speaking
            ? const EdgeInsets.symmetric(horizontal: 6, vertical: 3)
            : EdgeInsets.zero,
        decoration: speaking
            ? BoxDecoration(
                color: highlightBg,
                borderRadius: BorderRadius.circular(6),
              )
            : null,
        child: Text(display, style: _bodyTextStyle(fg)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final paper = _activePaper;
        final bg = Color(paper.bgHex);
        final fg = Color(paper.fgHex);
        final muted = Color(paper.mutedHex);
        final isDarkPaper = paper.isDark;
        final readerTheme = buildArchiveTheme(
          isDarkPaper ? Brightness.dark : Brightness.light,
          preset: widget.store.palette,
        );
        final highlightBg = isDarkPaper
            ? Colors.white.withValues(alpha: 0.1)
            : Colors.black.withValues(alpha: 0.06);
        final m = _manifest;
        final chTitle = (m != null && _chapterIndex < m.chapters.length)
            ? m.chapters[_chapterIndex].title
            : widget.summary.title;
        final bookmarked = m != null &&
            m.chapters.isNotEmpty &&
            widget.store.isBookmarked(
              widget.summary.uniqueKey,
              m.chapters[_chapterIndex].id,
              _currentBlockIndex,
            );
        final stats = _globalPageStats();
        final previewChIdx = _sliderDragChapter?.round() ?? _chapterIndex;
        final previewStats = _sliderDragChapter != null
            ? _globalPageStats(overrideChapter: previewChIdx)
            : stats;
        final previewChTitle = (m != null && previewChIdx < m.chapters.length)
            ? m.chapters[previewChIdx].title
            : chTitle;

        return AnnotatedRegion<SystemUiOverlayStyle>(
          value: archiveSystemUiStyle(
            isDarkPaper ? Brightness.dark : Brightness.light,
          ),
          child: Theme(
            data: readerTheme,
            child: Builder(
              builder: (context) {
                _themedContext = context;
                return Scaffold(
                backgroundColor: bg,
                body: LayoutBuilder(
            builder: (ctx, constraints) {
              final sz = Size(constraints.maxWidth, constraints.maxHeight);
              final safePad = MediaQuery.paddingOf(ctx);
              final nextSig = _computeLayoutSig(sz, safePad);
              if (nextSig != _layoutSig && sz.width > 0 && sz.height > 0) {
                _viewportSize = sz;
                _safePadding = safePad;
                _layoutSig = nextSig;
                _layoutEpoch++;
                _pagesCache.clear();
                _chapterPageCounts.clear();
                _flatPages = const [];
                if (m != null && !_loading) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    if (mounted) {
                      _preloadWindowAround(
                        _chapterIndex,
                        rebuildTrack: !_effectiveScrollMode,
                      );
                    }
                  });
                }
              }

              return Stack(
                children: [
                  // Main reading surface (no abrupt spinner flash during route transition)
                  if (_loading)
                    const SizedBox.shrink()
                  else if (_error != null)
                    Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Text(_error!, style: TextStyle(color: muted)),
                      ),
                    )
                  else if (_effectiveScrollMode)
                    Listener(
                      onPointerDown: (_) {
                        _pointerDown = true;
                        _scrollOverscrollAccum = 0.0;
                      },
                      onPointerUp: (_) {
                        _pointerDown = false;
                        _scrollOverscrollAccum = 0.0;
                      },
                      onPointerCancel: (_) {
                        _pointerDown = false;
                        _scrollOverscrollAccum = 0.0;
                      },
                      child: NotificationListener<ScrollNotification>(
                        onNotification: (n) {
                          if (n is OverscrollNotification) {
                            if ((n.overscroll > 0 &&
                                    _scrollOverscrollAccum < 0) ||
                                (n.overscroll < 0 &&
                                    _scrollOverscrollAccum > 0)) {
                              _scrollOverscrollAccum = 0.0;
                            }
                            _scrollOverscrollAccum += n.overscroll;
                            if (_scrollOverscrollAccum > 42) {
                              _scrollOverscrollAccum = 0.0;
                              _triggerScrollEdgeChapterSwitch(next: true);
                            } else if (_scrollOverscrollAccum < -42) {
                              _scrollOverscrollAccum = 0.0;
                              _triggerScrollEdgeChapterSwitch(next: false);
                            }
                          } else if (n is ScrollEndNotification) {
                            _scrollOverscrollAccum = 0.0;
                          }
                          return false;
                        },
                        child: GestureDetector(
                          behavior: HitTestBehavior.translucent,
                          onTap: () =>
                              setState(() => _chromeVisible = !_chromeVisible),
                          child: ListView.builder(
                            controller: _scrollCtrl,
                            physics: const ClampingScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              widget.store.novelHorizontalPadding,
                              safePad.top + 28,
                              widget.store.novelHorizontalPadding,
                              safePad.bottom + 90,
                            ),
                            itemCount: _blocks.length + 2,
                            itemBuilder: (_, idx) {
                              if (idx == 0) {
                                return Padding(
                                  padding: const EdgeInsets.only(bottom: 22),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        'CHAPTER ${(_chapterIndex + 1).toString().padLeft(2, '0')}',
                                        style: TextStyle(
                                          fontFamily: 'ReadingDisplay',
                                          fontSize: 10.5,
                                          letterSpacing: 1.4,
                                          color: muted,
                                        ),
                                      ),
                                      const SizedBox(height: 6),
                                      Text(
                                        chTitle,
                                        style: TextStyle(
                                          fontFamily: _loadedFontFamily,
                                          fontSize:
                                              (widget.store.novelFontSize + 4)
                                                  .clamp(18.0, 32.0),
                                          fontWeight: FontWeight.w800,
                                          height: 1.3,
                                          color: fg,
                                        ),
                                      ),
                                    ],
                                  ),
                                );
                              }
                              if (idx == _blocks.length + 1) {
                                final hasNext = m != null &&
                                    _chapterIndex + 1 < m.chapters.length;
                                return Padding(
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 28),
                                  child: Center(
                                    child: hasNext
                                        ? OutlinedButton(
                                            style: OutlinedButton.styleFrom(
                                              foregroundColor: fg,
                                              side: BorderSide(
                                                color: muted.withValues(
                                                    alpha: 0.4),
                                              ),
                                            ),
                                            onPressed: () =>
                                                _jumpToChapter(_chapterIndex + 1),
                                            child: const Text('阅读下一章'),
                                          )
                                        : Text(
                                            '— 本书已读完 —',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: muted,
                                            ),
                                          ),
                                  ),
                                );
                              }
                              return _buildScrollBlockWidget(
                                idx - 1,
                                fg,
                                muted,
                                highlightBg,
                              );
                            },
                          ),
                        ),
                      ),
                    )
                  else if (_flatPages.isEmpty)
                    const SizedBox.shrink()
                  else
                    TweenAnimationBuilder<double>(
                      tween: Tween(begin: 0.0, end: 1.0),
                      duration: const Duration(milliseconds: 180),
                      curve: Curves.easeOut,
                      builder: (_, opacity, child) =>
                          Opacity(opacity: opacity, child: child),
                      child: GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTapUp: (d) {
                        final x = d.localPosition.dx / sz.width;
                        if (x < 0.30) {
                          _turnPageOrScroll(forward: false);
                        } else if (x > 0.70) {
                          _turnPageOrScroll(forward: true);
                        } else {
                          setState(() => _chromeVisible = !_chromeVisible);
                        }
                      },
                      child: PageView.builder(
                        key: ValueKey('pv_track_$_pageViewKeySeq'),
                        controller: _pageCtrl,
                        itemCount: _flatPages.length,
                        onPageChanged: (flatIdx) {
                          final fp = _flatPages[flatIdx];
                          final switchedChapter =
                              fp.chapterIndex != _chapterIndex;
                          _flatPageIndex = flatIdx;
                          if (switchedChapter) {
                            _chapterIndex = fp.chapterIndex;
                            _blocks = _blocksCache[_chapterIndex] ?? _blocks;
                          }
                          final firstBlock = fp.items
                              .where((it) => it.blockIndex >= 0)
                              .map((it) => it.blockIndex)
                              .firstOrNull;
                          if (firstBlock != null) {
                            _currentBlockIndex = firstBlock;
                          }
                          setState(() {});
                          _persistProgress();

                          // Silently shift/extend window when nearing either edge
                          final nearEnd =
                              _flatPages.length - 1 - flatIdx <= 4 &&
                                  m != null &&
                                  _winEndChapter + 1 < m.chapters.length;
                          final nearStart =
                              flatIdx <= 3 && _winStartChapter > 0;
                          if (nearEnd || nearStart) {
                            unawaited(_preloadWindowAround(
                              _chapterIndex,
                              rebuildTrack: true,
                            ));
                          }
                        },
                        itemBuilder: (_, flatIdx) {
                          final fp = _flatPages[flatIdx];
                          return Padding(
                            padding: EdgeInsets.fromLTRB(
                              widget.store.novelHorizontalPadding,
                              safePad.top + 28,
                              widget.store.novelHorizontalPadding,
                              safePad.bottom + 36,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                for (final item in fp.items)
                                  if (item.isHeader)
                                    Padding(
                                      padding:
                                          const EdgeInsets.only(bottom: 18),
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'CHAPTER ${(item.headerChapterIndex + 1).toString().padLeft(2, '0')}',
                                            style: TextStyle(
                                              fontFamily: 'ReadingDisplay',
                                              fontSize: 10.5,
                                              letterSpacing: 1.4,
                                              color: muted,
                                            ),
                                          ),
                                          const SizedBox(height: 6),
                                          Text(
                                            item.headerTitle!,
                                            style: TextStyle(
                                              fontFamily: _loadedFontFamily,
                                              fontSize:
                                                  (widget.store.novelFontSize +
                                                          4)
                                                      .clamp(18.0, 32.0),
                                              fontWeight: FontWeight.w800,
                                              height: 1.3,
                                              color: fg,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else if (item.imagePath != null)
                                    Padding(
                                      padding: EdgeInsets.only(
                                        bottom:
                                            widget.store.novelParagraphSpacing,
                                      ),
                                      child: GestureDetector(
                                        onTap: () => _openIllustrationPreview(
                                            item.imagePath!),
                                        child: SizedBox(
                                          height: item.imageHeight,
                                          width: double.infinity,
                                          child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            child: Image.file(
                                              File(item.imagePath!),
                                              fit: BoxFit.contain,
                                              errorBuilder: (_, _, _) =>
                                                  const SizedBox.shrink(),
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  else
                                    GestureDetector(
                                      onLongPress: () => _onLongPressParagraph(
                                        fp.chapterIndex,
                                        item.blockIndex,
                                      ),
                                      child: Container(
                                        margin: EdgeInsets.only(
                                          bottom: item.addParagraphGap
                                              ? widget
                                                  .store.novelParagraphSpacing
                                              : 0,
                                        ),
                                        padding: _ttsPlaying &&
                                                _ttsChapterIndex ==
                                                    fp.chapterIndex &&
                                                item.blockIndex ==
                                                    _ttsBlockIndex
                                            ? const EdgeInsets.symmetric(
                                                horizontal: 6, vertical: 2)
                                            : EdgeInsets.zero,
                                        decoration: _ttsPlaying &&
                                                _ttsChapterIndex ==
                                                    fp.chapterIndex &&
                                                item.blockIndex ==
                                                    _ttsBlockIndex
                                            ? BoxDecoration(
                                                color: highlightBg,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              )
                                            : null,
                                        child: Text(
                                          item.textSlice ?? '',
                                          style: _bodyTextStyle(fg),
                                        ),
                                      ),
                                    ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                    ),

                  // Bottom system-gesture guard strip: absorbs touches starting
                  // in the Android Home/Recents/app-switch gesture bar zone.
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

                  // Bottom status bar with GLOBAL page count & percentage
                  if (!_loading && _error == null && !_chromeVisible)
                    Positioned(
                      left: widget.store.novelHorizontalPadding,
                      right: widget.store.novelHorizontalPadding,
                      bottom: safePad.bottom + 8,
                      child: IgnorePointer(
                        child: Row(
                          children: [
                            Expanded(
                              child: Text(
                                chTitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(fontSize: 10.5, color: muted),
                              ),
                            ),
                            const SizedBox(width: 10),
                            Text(
                              '${stats.current}/${stats.total} · ${stats.percent.toStringAsFixed(1)}%',
                              style: TextStyle(
                                fontFamily: 'ReadingDisplay',
                                fontSize: 10.5,
                                color: muted,
                              ),
                            ),
                            if (_clockText.isNotEmpty) ...[
                              const SizedBox(width: 8),
                              Text(
                                _clockText,
                                style: TextStyle(
                                  fontFamily: 'ReadingDisplay',
                                  fontSize: 10.5,
                                  color: muted,
                                ),
                              ),
                            ],
                            if (_batteryLevel >= 0) ...[
                              const SizedBox(width: 6),
                              Text(
                                '$_batteryLevel%',
                                style: TextStyle(
                                  fontFamily: 'ReadingDisplay',
                                  fontSize: 10.5,
                                  color: muted,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),

                  // Floating Auto-Scroll control pill (only while actively running)
                  if (_autoScrolling)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: safePad.bottom + 24,
                      child: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(16),
                        color: Theme.of(context).colorScheme.surface,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 8, 10, 8),
                          child: Row(
                            children: [
                              const Text('自动滚动',
                                  style: TextStyle(
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600)),
                              Expanded(
                                child: Slider(
                                  value: widget.store.novelAutoScrollSpeed,
                                  min: 15,
                                  max: 150,
                                  onChanged: (v) =>
                                      widget.store.setNovelAutoScrollSpeed(v),
                                ),
                              ),
                              IconButton(
                                icon: const Icon(Icons.stop_circle_outlined,
                                    size: 22),
                                onPressed: _stopAutoScroll,
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Floating TTS bar (only while actively speaking)
                  if (_ttsPlaying)
                    Positioned(
                      left: 16,
                      right: 16,
                      bottom: safePad.bottom + 24,
                      child: Material(
                        elevation: 6,
                        borderRadius: BorderRadius.circular(16),
                        color: Theme.of(context).colorScheme.surface,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(10, 6, 10, 6),
                          child: Row(
                            children: [
                              IconButton(
                                icon: const Icon(Icons.skip_previous_rounded,
                                    size: 20),
                                onPressed: () => _stepTtsParagraph(-1),
                              ),
                              IconButton(
                                icon: const Icon(Icons.stop_rounded, size: 22),
                                onPressed: _stopTts,
                              ),
                              IconButton(
                                icon: const Icon(Icons.skip_next_rounded,
                                    size: 20),
                                onPressed: () => _stepTtsParagraph(1),
                              ),
                              const Spacer(),
                              TextButton(
                                onPressed: _openTtsVoicePicker,
                                child: const Text('音色',
                                    style: TextStyle(fontSize: 12)),
                              ),
                              TextButton(
                                onPressed: _cycleTtsSleepTimer,
                                child: Text(
                                  _ttsSleepMinutes == 0
                                      ? '定时'
                                      : '${_ttsSleepDeadline != null ? _ttsSleepDeadline!.difference(DateTime.now()).inMinutes.clamp(1, 60) : _ttsSleepMinutes}分',
                                  style: const TextStyle(fontSize: 12),
                                ),
                              ),
                              TextButton(
                                onPressed: _openAssistConsoleSheet,
                                child: Text(
                                  '${widget.store.novelTtsRate.toStringAsFixed(1)}×',
                                  style: const TextStyle(
                                    fontFamily: 'ReadingDisplay',
                                    fontSize: 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Top chrome bar
                  if (_chromeVisible)
                    Positioned(
                      top: 0,
                      left: 0,
                      right: 0,
                      child: Container(
                        color: Theme.of(context)
                            .colorScheme
                            .surface
                            .withValues(alpha: 0.96),
                        child: SafeArea(
                          bottom: false,
                          child: SizedBox(
                            height: 54,
                            child: Row(
                              children: [
                                IconButton(
                                  icon: const Icon(
                                      Icons.arrow_back_ios_new_rounded,
                                      size: 18),
                                  onPressed: () => Navigator.of(context).pop(),
                                ),
                                Expanded(
                                  child: Column(
                                    mainAxisAlignment: MainAxisAlignment.center,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        widget.summary.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14.5,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        chTitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                IconButton(
                                  tooltip: '全文搜索',
                                  icon: ArchiveIcon.symbol(
                                    ArchiveSymbol.search,
                                    size: 19,
                                  ),
                                  onPressed: _openSearchSheet,
                                ),
                                IconButton(
                                  tooltip: bookmarked ? '取消书签' : '添加书签',
                                  icon: ArchiveIcon.symbol(
                                    bookmarked
                                        ? ArchiveSymbol.bookmarked
                                        : ArchiveSymbol.bookmark,
                                    size: 19,
                                  ),
                                  onPressed: m == null
                                      ? null
                                      : () async {
                                          WenkuHaptics.tap();
                                          final added =
                                              await widget.store.toggleBookmark(
                                            comic: widget.summary,
                                            chapterId:
                                                m.chapters[_chapterIndex].id,
                                            chapterTitle: chTitle,
                                            chapterIndex: _chapterIndex,
                                            pageIndex: _currentBlockIndex,
                                            totalPages: _blocks.length,
                                            localArchivePath:
                                                widget.novelDirPath,
                                          );
                                          if (context.mounted) {
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                content: Text(
                                                  added ? '已添加小说书签' : '已移除书签',
                                                ),
                                              ),
                                            );
                                          }
                                        },
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Bottom chrome bar: symmetrical 4 buttons (目录 / 辅助 / 夜间 / 排版)
                  if (_chromeVisible && m != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 0,
                      child: Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context)
                              .colorScheme
                              .surface
                              .withValues(alpha: 0.96),
                          border: Border(
                            top: BorderSide(
                              color: ArchiveDesign.hairlineOf(context),
                              width: 0.7,
                            ),
                          ),
                        ),
                        child: SafeArea(
                          top: false,
                          child: Padding(
                            padding: const EdgeInsets.fromLTRB(12, 8, 12, 10),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Padding(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                  ),
                                  child: Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          previewChTitle,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                            color: Theme.of(context)
                                                .colorScheme
                                                .onSurface,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Text(
                                        '${previewStats.current}/${previewStats.total} · ${previewStats.percent.toStringAsFixed(1)}%',
                                        style: TextStyle(
                                          fontFamily: 'ReadingDisplay',
                                          fontSize: 11.5,
                                          color: Theme.of(context)
                                              .colorScheme
                                              .onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                Row(
                                  children: [
                                    IconButton(
                                      tooltip: '上一章',
                                      visualDensity: VisualDensity.compact,
                                      icon: ArchiveIcon.symbol(
                                        ArchiveSymbol.arrowLeft,
                                        size: 17,
                                        color: _chapterIndex > 0
                                            ? Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                            : Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant
                                                .withValues(alpha: 0.35),
                                      ),
                                      onPressed: _chapterIndex > 0
                                          ? () =>
                                              _jumpToChapter(_chapterIndex - 1)
                                          : null,
                                    ),
                                    Expanded(
                                      child: Slider(
                                        value: (_sliderDragChapter ??
                                                _chapterIndex.toDouble())
                                            .clamp(
                                          0,
                                          (m.chapters.length - 1)
                                              .clamp(1, 99999)
                                              .toDouble(),
                                        ),
                                        min: 0,
                                        max: (m.chapters.length - 1)
                                            .clamp(1, 99999)
                                            .toDouble(),
                                        onChanged: m.chapters.length <= 1
                                            ? null
                                            : (v) {
                                                setState(() =>
                                                    _sliderDragChapter = v);
                                              },
                                        onChangeEnd: m.chapters.length <= 1
                                            ? null
                                            : (v) {
                                                final next = v.round();
                                                setState(() =>
                                                    _sliderDragChapter = null);
                                                if (next != _chapterIndex) {
                                                  _jumpToChapter(next);
                                                }
                                              },
                                      ),
                                    ),
                                    IconButton(
                                      tooltip: '下一章',
                                      visualDensity: VisualDensity.compact,
                                      icon: ArchiveIcon.symbol(
                                        ArchiveSymbol.arrowRight,
                                        size: 17,
                                        color: _chapterIndex + 1 <
                                                m.chapters.length
                                            ? Theme.of(context)
                                                .colorScheme
                                                .onSurface
                                            : Theme.of(context)
                                                .colorScheme
                                                .onSurfaceVariant
                                                .withValues(alpha: 0.35),
                                      ),
                                      onPressed:
                                          _chapterIndex + 1 < m.chapters.length
                                              ? () => _jumpToChapter(
                                                  _chapterIndex + 1)
                                              : null,
                                    ),
                                  ],
                                ),
                                Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceAround,
                                  children: [
                                    _ChromeIconBtn(
                                      symbol: ArchiveSymbol.contents,
                                      label: '目录',
                                      onTap: _openTocSheet,
                                    ),
                                    _ChromeIconBtn(
                                      symbol: ArchiveSymbol.headphones,
                                      label: '辅助',
                                      onTap: _openAssistConsoleSheet,
                                    ),
                                    _ChromeIconBtn(
                                      symbol: ArchiveSymbol.moon,
                                      label: isDarkPaper ? '日间' : '夜间',
                                      onTap: _toggleNightPaperQuick,
                                    ),
                                    _ChromeIconBtn(
                                      symbol: ArchiveSymbol.typography,
                                      label: '排版',
                                      onTap: _openSettingsSheet,
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                ],
              );
            },
          ),
        );
              },
            ),
          ),
        );
      },
    );
  }
}

class _ChromeIconBtn extends StatelessWidget {
  const _ChromeIconBtn({
    required this.symbol,
    required this.label,
    required this.onTap,
  });

  final ArchiveSymbol symbol;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ArchiveIcon.symbol(symbol, size: 19, color: scheme.onSurface),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(fontSize: 11, color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _IllustrationPreviewPage extends StatefulWidget {
  const _IllustrationPreviewPage({required this.imagePath});

  final String imagePath;

  @override
  State<_IllustrationPreviewPage> createState() =>
      _IllustrationPreviewPageState();
}

class _IllustrationPreviewPageState extends State<_IllustrationPreviewPage>
    with SingleTickerProviderStateMixin {
  final TransformationController _ctrl = TransformationController();
  late final AnimationController _animCtrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 240),
  );
  Animation<Matrix4>? _anim;
  double _scale = 1.0;
  Offset _tapPos = Offset.zero;

  @override
  void dispose() {
    _animCtrl.dispose();
    _ctrl.dispose();
    super.dispose();
  }

  void _toggleDoubleTap() {
    WenkuHaptics.tap();
    final targetScale = _scale > 1.05 ? 1.0 : 2.2;
    final target = targetScale == 1.0
        ? Matrix4.identity()
        : (Matrix4.identity()
          ..translateByDouble(-_tapPos.dx * (targetScale - 1),
              -_tapPos.dy * (targetScale - 1), 0, 1)
          ..scaleByDouble(targetScale, targetScale, 1, 1));
    _animCtrl.stop();
    final a = Matrix4Tween(begin: _ctrl.value, end: target).animate(
      CurvedAnimation(parent: _animCtrl, curve: Curves.easeOutCubic),
    );
    _anim = a;
    void tick() {
      if (_anim == a) _ctrl.value = a.value;
    }

    a.addListener(tick);
    setState(() => _scale = targetScale);
    _animCtrl.forward(from: 0).whenComplete(() => a.removeListener(tick));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(
        children: [
          Center(
            child: GestureDetector(
              onTap: () => Navigator.of(context).pop(),
              onDoubleTapDown: (d) => _tapPos = d.localPosition,
              onDoubleTap: _toggleDoubleTap,
              child: InteractiveViewer(
                transformationController: _ctrl,
                minScale: 1.0,
                maxScale: 4.0,
                child: Image.file(
                  File(widget.imagePath),
                  fit: BoxFit.contain,
                ),
              ),
            ),
          ),
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            right: 12,
            child: IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.white70),
              onPressed: () => Navigator.of(context).pop(),
            ),
          ),
        ],
      ),
    );
  }
}

class _FlatPage {
  const _FlatPage({
    required this.chapterIndex,
    required this.pageInChapter,
    required this.items,
  });

  final int chapterIndex;
  final int pageInChapter;
  final List<_PagedItem> items;
}

class _PagedItem {
  const _PagedItem.header(this.headerChapterIndex, this.headerTitle)
      : isHeader = true,
        blockIndex = -1,
        textSlice = null,
        imagePath = null,
        imageHeight = 0,
        addParagraphGap = false;

  const _PagedItem.text(
    this.blockIndex,
    this.textSlice, {
    required this.addParagraphGap,
  })  : isHeader = false,
        headerChapterIndex = -1,
        headerTitle = null,
        imagePath = null,
        imageHeight = 0;

  const _PagedItem.image(
    this.blockIndex,
    this.imagePath,
    this.imageHeight,
  )   : isHeader = false,
        headerChapterIndex = -1,
        headerTitle = null,
        textSlice = null,
        addParagraphGap = false;

  final bool isHeader;
  final int headerChapterIndex;
  final String? headerTitle;
  final int blockIndex;
  final String? textSlice;
  final String? imagePath;
  final double imageHeight;
  final bool addParagraphGap;
}
