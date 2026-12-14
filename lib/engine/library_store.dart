import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/archive_theme.dart';
import 'comic_models.dart';
import 'comic_source_manager.dart';
import 'local_comic_manager.dart';
import 'local_novel_manager.dart';

class LibraryStore extends ChangeNotifier {
  LibraryStore._(this._prefs);

  final SharedPreferences _prefs;
  static const _kShelfKey = 'wc_shelf_v1';
  static const _kHistoryKey = 'wc_history_v1';
  static const _kBookmarksKey = 'wc_bookmarks_v1';
  static const _kThemeMode = 'wc_theme_mode';
  static const _kPalette = 'wc_palette';
  static const _kReadingMode = 'wc_reading_mode';
  static const _kGridCols = 'wc_grid_cols';
  static const _kHaptics = 'wc_haptics';
  static const _kShowExploreShelf3d = 'wc_show_explore_shelf3d_v1';
  static const _kShowShelfShelf3d = 'wc_show_shelf_shelf3d_v1';
  static const _kShowLocalShelf3d = 'wc_show_local_shelf3d_v1';

  // Pins, custom sort order, and update checker preferences
  static const _kPinnedShelfKeys = 'wc_pinned_shelf_keys_v1';
  static const _kPinnedLocalKeys = 'wc_pinned_local_keys_v1';
  static const _kShelfCustomOrder = 'wc_shelf_custom_order_v1';
  static const _kLocalCustomOrder = 'wc_local_custom_order_v1';
  static const _kAutoCheckUpdate = 'wc_auto_check_update_v1';
  static const _kLastUpdateCheckMs = 'wc_last_update_check_ms_v1';
  static const _kIgnoredUpdateVersion = 'wc_ignored_update_version_v1';
  static const _kShelfSortMode = 'wc_shelf_sort_mode_v1';
  static const _kLocalSortMode = 'wc_local_sort_mode_v1';
  static const _kTotalPagesRead = 'wc_total_pages_read_v1';

  // Novel reader preferences
  static const _kNovelFontSize = 'wc_novel_font_size_v1';
  static const _kNovelLineHeight = 'wc_novel_line_height_v1';
  static const _kNovelParaSpacing = 'wc_novel_para_spacing_v1';
  static const _kNovelHorizontalPad = 'wc_novel_hpad_v1';
  static const _kNovelIndent = 'wc_novel_indent_v1';
  static const _kNovelPaperTheme = 'wc_novel_paper_theme_v1';
  static const _kNovelScrollMode = 'wc_novel_scroll_mode_v1';
  static const _kNovelAutoScrollSpeed = 'wc_novel_autoscroll_speed_v1';
  static const _kNovelTtsRate = 'wc_novel_tts_rate_v1';
  static const _kNovelTtsEngine = 'wc_novel_tts_engine_v1';
  static const _kNovelTtsVoice = 'wc_novel_tts_voice_v1';
  static const _kNovelCustomFontPath = 'wc_novel_font_path_v1';
  static const _kNovelCustomFontName = 'wc_novel_font_name_v1';

  // Reader menu preferences
  static const _kReaderOrientation = 'wc_reader_orientation';
  static const _kReaderScale = 'wc_reader_scale';
  static const _kReaderStartPos = 'wc_reader_start_pos';
  static const _kReaderAutoPageSec = 'wc_reader_auto_page_sec';
  static const _kReaderKeepScreenOn = 'wc_reader_keep_screen_on';
  static const _kReaderShowClock = 'wc_reader_show_clock';
  static const _kReaderShowProgress = 'wc_reader_show_progress';
  static const _kReaderShowBattery = 'wc_reader_show_battery';
  static const _kReaderPageGap = 'wc_reader_page_gap';
  static const _kReaderVolumePaging = 'wc_reader_volume_paging';
  static const _kReaderFullscreen = 'wc_reader_fullscreen';
  static const _kReaderCustomBrightness = 'wc_reader_custom_brightness';
  static const _kReaderBrightnessValue = 'wc_reader_brightness_value';

  final Map<String, ShelfRecord> _shelf = {};
  final Map<String, ShelfRecord> _history = {};
  final List<ComicBookmark> _bookmarks = [];

  /// Fires ONLY when global [themeMode] or [palette] changes so [MaterialApp]
  /// is never rebuilt on page turns or progress updates.
  final ValueNotifier<int> themeEpoch = ValueNotifier<int>(0);
  Timer? _shelfSaveDebounce;
  Timer? _historySaveDebounce;

  ThemeMode _themeMode = ThemeMode.system;
  PalettePreset _palette = PalettePreset.monochrome;
  ComicReadingMode _defaultReadingMode = ComicReadingMode.webtoon;
  int _gridColumns = 3;
  bool _hapticsEnabled = true;
  bool _showExploreShelf3d = true;
  bool _showShelfShelf3d = true;
  bool _showLocalShelf3d = true;

  final Set<String> _pinnedShelfKeys = {};
  final Set<String> _pinnedLocalKeys = {};
  final List<String> _shelfCustomOrder = [];
  final List<String> _localCustomOrder = [];

  bool _autoCheckUpdate = true;
  int _lastUpdateCheckMs = 0;
  String _ignoredUpdateVersion = '';
  String _shelfSortMode = 'recent';
  String _localSortMode = 'recent';
  int _totalPagesRead = 0;

  double _novelFontSize = 18.0;
  double _novelLineHeight = 1.75;
  double _novelParagraphSpacing = 12.0;
  double _novelHorizontalPadding = 22.0;
  bool _novelIndent = true;
  NovelPaperTheme _novelPaperTheme = NovelPaperTheme.warmPaper;
  NovelPaperTheme _novelLightPaper = NovelPaperTheme.warmPaper;
  NovelPaperTheme _novelDarkPaper = NovelPaperTheme.charcoal;
  bool _novelScrollMode = true;
  double _novelAutoScrollSpeed = 45.0;
  double _novelTtsRate = 1.0;
  String _novelTtsEngine = '';
  String _novelTtsVoice = '';
  String _novelCustomFontPath = '';
  String _novelCustomFontName = '';

  ReaderOrientationMode _readerOrientation = ReaderOrientationMode.system;
  ReaderScaleMode _readerScale = ReaderScaleMode.fitWidth;
  ReaderStartPosition _readerStartPosition = ReaderStartPosition.topLeft;
  int _readerAutoPageSeconds = 0;
  bool _readerKeepScreenOn = true;
  bool _readerShowClock = false;
  bool _readerShowProgress = true;
  bool _readerShowBattery = false;
  bool _readerPageGap = false;
  bool _readerVolumeKeyPaging = false;
  bool _readerFullscreen = true;
  bool _readerCustomBrightness = false;
  double _readerBrightness = 1.0;

  ThemeMode get themeMode => _themeMode;
  PalettePreset get palette => _palette;
  ComicReadingMode get defaultReadingMode => _defaultReadingMode;
  int get gridColumns => 3;
  bool get hapticsEnabled => _hapticsEnabled;
  bool get showExploreShelf3d => _showExploreShelf3d;
  bool get showShelfShelf3d => _showShelfShelf3d;
  bool get showLocalShelf3d => _showLocalShelf3d;

  bool get autoCheckUpdate => _autoCheckUpdate;
  int get lastUpdateCheckMs => _lastUpdateCheckMs;
  String get ignoredUpdateVersion => _ignoredUpdateVersion;
  String get shelfSortMode => _shelfSortMode;
  String get localSortMode => _localSortMode;
  int get totalPagesRead => _totalPagesRead;

  double get novelFontSize => _novelFontSize;
  double get novelLineHeight => _novelLineHeight;
  double get novelParagraphSpacing => _novelParagraphSpacing;
  double get novelHorizontalPadding => _novelHorizontalPadding;
  bool get novelIndent => _novelIndent;
  NovelPaperTheme get novelPaperTheme => _novelPaperTheme;
  NovelPaperTheme get novelLightPaper => _novelLightPaper;
  NovelPaperTheme get novelDarkPaper => _novelDarkPaper;
  bool get novelScrollMode => _novelScrollMode;
  double get novelAutoScrollSpeed => _novelAutoScrollSpeed;
  double get novelTtsRate => _novelTtsRate;
  String get novelTtsEngine => _novelTtsEngine;
  String get novelTtsVoice => _novelTtsVoice;
  String get novelCustomFontPath => _novelCustomFontPath;
  String get novelCustomFontName => _novelCustomFontName;

  Future<void> setNovelFontSize(double v) async {
    _novelFontSize = v.clamp(13.0, 28.0);
    notifyListeners();
    await _prefs.setDouble(_kNovelFontSize, _novelFontSize);
  }

  Future<void> setNovelLineHeight(double v) async {
    _novelLineHeight = v.clamp(1.3, 2.4);
    notifyListeners();
    await _prefs.setDouble(_kNovelLineHeight, _novelLineHeight);
  }

  Future<void> setNovelParagraphSpacing(double v) async {
    _novelParagraphSpacing = v.clamp(4.0, 28.0);
    notifyListeners();
    await _prefs.setDouble(_kNovelParaSpacing, _novelParagraphSpacing);
  }

  Future<void> setNovelHorizontalPadding(double v) async {
    _novelHorizontalPadding = v.clamp(12.0, 40.0);
    notifyListeners();
    await _prefs.setDouble(_kNovelHorizontalPad, _novelHorizontalPadding);
  }

  Future<void> setNovelIndent(bool v) async {
    _novelIndent = v;
    notifyListeners();
    await _prefs.setBool(_kNovelIndent, v);
  }

  Future<void> setNovelPaperTheme(NovelPaperTheme v) async {
    _novelPaperTheme = v;
    if (v.isDark) {
      _novelDarkPaper = v;
    } else {
      _novelLightPaper = v;
    }
    notifyListeners();
    await _prefs.setString(_kNovelPaperTheme, v.name);
  }

  Future<void> setNovelScrollMode(bool v) async {
    _novelScrollMode = v;
    notifyListeners();
    await _prefs.setBool(_kNovelScrollMode, v);
  }

  Future<void> setNovelAutoScrollSpeed(double v) async {
    _novelAutoScrollSpeed = v.clamp(15.0, 150.0);
    notifyListeners();
    await _prefs.setDouble(_kNovelAutoScrollSpeed, _novelAutoScrollSpeed);
  }

  Future<void> setNovelTtsRate(double v) async {
    _novelTtsRate = v.clamp(0.5, 2.5);
    notifyListeners();
    await _prefs.setDouble(_kNovelTtsRate, _novelTtsRate);
  }

  Future<void> setNovelTtsEngine(String engine) async {
    _novelTtsEngine = engine;
    _novelTtsVoice = '';
    notifyListeners();
    await _prefs.setString(_kNovelTtsEngine, engine);
    await _prefs.setString(_kNovelTtsVoice, '');
  }

  Future<void> setNovelTtsVoice(String voice) async {
    _novelTtsVoice = voice;
    notifyListeners();
    await _prefs.setString(_kNovelTtsVoice, voice);
  }

  Future<void> setNovelCustomFont(String path, String name) async {
    _novelCustomFontPath = path;
    _novelCustomFontName = name;
    notifyListeners();
    await _prefs.setString(_kNovelCustomFontPath, path);
    await _prefs.setString(_kNovelCustomFontName, name);
  }

  Future<void> setShelfSortMode(String mode) async {
    if (_shelfSortMode == mode) return;
    _shelfSortMode = mode;
    notifyListeners();
    await _prefs.setString(_kShelfSortMode, mode);
  }

  Future<void> setLocalSortMode(String mode) async {
    if (_localSortMode == mode) return;
    _localSortMode = mode;
    notifyListeners();
    await _prefs.setString(_kLocalSortMode, mode);
  }

  Future<void> recordPageViewed([int delta = 1]) async {
    if (delta <= 0) return;
    _totalPagesRead += delta;
    await _prefs.setInt(_kTotalPagesRead, _totalPagesRead);
  }

  Set<String> get pinnedShelfKeys => Set.unmodifiable(_pinnedShelfKeys);
  Set<String> get pinnedLocalKeys => Set.unmodifiable(_pinnedLocalKeys);
  List<String> get shelfCustomOrder => List.unmodifiable(_shelfCustomOrder);
  List<String> get localCustomOrder => List.unmodifiable(_localCustomOrder);

  bool isShelfPinned(String uniqueKey) => _pinnedShelfKeys.contains(uniqueKey);
  bool isLocalPinned(String uniqueKey) => _pinnedLocalKeys.contains(uniqueKey);

  Future<void> setAutoCheckUpdate(bool v) async {
    _autoCheckUpdate = v;
    notifyListeners();
    await _prefs.setBool(_kAutoCheckUpdate, v);
  }

  Future<void> setLastUpdateCheckMs(int ms) async {
    _lastUpdateCheckMs = ms;
    await _prefs.setInt(_kLastUpdateCheckMs, ms);
  }

  Future<void> setIgnoredUpdateVersion(String ver) async {
    _ignoredUpdateVersion = ver;
    notifyListeners();
    await _prefs.setString(_kIgnoredUpdateVersion, ver);
  }

  Future<void> setShelfPinnedBatch(Iterable<String> keys, bool pinned) async {
    var changed = false;
    for (final k in keys) {
      if (pinned) {
        changed |= _pinnedShelfKeys.add(k);
      } else {
        changed |= _pinnedShelfKeys.remove(k);
      }
    }
    if (!changed) return;
    notifyListeners();
    await _prefs.setStringList(_kPinnedShelfKeys, _pinnedShelfKeys.toList());
  }

  Future<void> setLocalPinnedBatch(Iterable<String> keys, bool pinned) async {
    var changed = false;
    for (final k in keys) {
      if (pinned) {
        changed |= _pinnedLocalKeys.add(k);
      } else {
        changed |= _pinnedLocalKeys.remove(k);
      }
    }
    if (!changed) return;
    notifyListeners();
    await _prefs.setStringList(_kPinnedLocalKeys, _pinnedLocalKeys.toList());
  }

  Future<void> setShelfCustomOrder(List<String> orderedKeys) async {
    _shelfCustomOrder
      ..clear()
      ..addAll(orderedKeys);
    notifyListeners();
    await _prefs.setStringList(_kShelfCustomOrder, _shelfCustomOrder);
  }

  Future<void> setLocalCustomOrder(List<String> orderedKeys) async {
    _localCustomOrder
      ..clear()
      ..addAll(orderedKeys);
    notifyListeners();
    await _prefs.setStringList(_kLocalCustomOrder, _localCustomOrder);
  }

  /// Removes a batch of online comics from the shelf.
  Future<int> removeFromShelfBatch(Iterable<String> uniqueKeys) async {
    var removed = 0;
    for (final k in uniqueKeys) {
      if (_shelf.remove(k) != null) {
        _pinnedShelfKeys.remove(k);
        _shelfCustomOrder.remove(k);
        removed++;
      }
    }
    if (removed == 0) return 0;
    notifyListeners();
    await _saveShelf();
    await _prefs.setStringList(_kPinnedShelfKeys, _pinnedShelfKeys.toList());
    await _prefs.setStringList(_kShelfCustomOrder, _shelfCustomOrder);
    return removed;
  }

  /// Resets reading progress (chapter & page) for a batch of comics without
  /// removing them from the shelf.
  Future<int> resetProgressBatch(Iterable<String> uniqueKeys) async {
    var reset = 0;
    for (final k in uniqueKeys) {
      final shelfRec = _shelf[k];
      if (shelfRec != null) {
        _shelf[k] = ShelfRecord(
          comic: shelfRec.comic,
          updatedAtMs: shelfRec.updatedAtMs,
          localArchivePath: shelfRec.localArchivePath,
        );
        reset++;
      }
      final histRec = _history[k];
      if (histRec != null) {
        _history.remove(k);
        if (shelfRec == null) reset++;
      }
    }
    if (reset == 0) return 0;
    notifyListeners();
    await _saveShelf();
    await _saveHistory();
    return reset;
  }

  /// Migrates an online shelf comic to another source, preserving pin state,
  /// custom order slot, and optional matched chapter/page progress.
  Future<void> migrateShelfComic({
    required String oldUniqueKey,
    required ComicSummary newComic,
    bool keepOld = false,
    String? chapterId,
    String? chapterTitle,
    int? chapterIndex,
    int? pageIndex,
    int? totalPages,
  }) async {
    final oldRec = _shelf[oldUniqueKey] ?? _history[oldUniqueKey];
    final newKey = newComic.uniqueKey;
    final now = DateTime.now().millisecondsSinceEpoch;

    final newRec = ShelfRecord(
      comic: newComic,
      lastChapterId: chapterId ?? '',
      lastChapterTitle: chapterTitle ?? oldRec?.lastChapterTitle ?? '',
      lastChapterIndex: chapterIndex ?? oldRec?.lastChapterIndex ?? 0,
      lastPageIndex: pageIndex ?? oldRec?.lastPageIndex ?? 0,
      totalPages: totalPages ?? oldRec?.totalPages ?? 0,
      updatedAtMs: now,
    );

    _shelf[newKey] = newRec;
    if (oldRec != null &&
        (newRec.lastChapterId.isNotEmpty ||
            newRec.lastChapterTitle.isNotEmpty ||
            newRec.lastPageIndex > 0 ||
            newRec.totalPages > 0)) {
      _history[newKey] = newRec;
    }

    if (_pinnedShelfKeys.contains(oldUniqueKey)) {
      _pinnedShelfKeys.add(newKey);
    }
    final customIdx = _shelfCustomOrder.indexOf(oldUniqueKey);
    if (customIdx >= 0) {
      _shelfCustomOrder.remove(newKey);
      if (keepOld) {
        _shelfCustomOrder.insert(customIdx, newKey);
      } else {
        _shelfCustomOrder[customIdx] = newKey;
      }
    }

    if (!keepOld && oldUniqueKey != newKey) {
      _shelf.remove(oldUniqueKey);
      _pinnedShelfKeys.remove(oldUniqueKey);
      _shelfCustomOrder.remove(oldUniqueKey);
    }

    notifyListeners();
    await _saveShelf();
    await _saveHistory();
    await _prefs.setStringList(_kPinnedShelfKeys, _pinnedShelfKeys.toList());
    await _prefs.setStringList(_kShelfCustomOrder, _shelfCustomOrder);
  }

  Future<void> setShowExploreShelf3d(bool v) async {
    _showExploreShelf3d = v;
    notifyListeners();
    await _prefs.setBool(_kShowExploreShelf3d, v);
  }

  Future<void> setShowShelfShelf3d(bool v) async {
    _showShelfShelf3d = v;
    notifyListeners();
    await _prefs.setBool(_kShowShelfShelf3d, v);
  }

  Future<void> setShowLocalShelf3d(bool v) async {
    _showLocalShelf3d = v;
    notifyListeners();
    await _prefs.setBool(_kShowLocalShelf3d, v);
  }

  ReaderOrientationMode get readerOrientation => _readerOrientation;
  ReaderScaleMode get readerScale => _readerScale;
  ReaderStartPosition get readerStartPosition => _readerStartPosition;
  int get readerAutoPageSeconds => _readerAutoPageSeconds;
  bool get readerKeepScreenOn => _readerKeepScreenOn;
  bool get readerShowClock => _readerShowClock;
  bool get readerShowProgress => _readerShowProgress;
  bool get readerShowBattery => _readerShowBattery;
  bool get readerPageGap => _readerPageGap;
  bool get readerVolumeKeyPaging => _readerVolumeKeyPaging;
  bool get readerFullscreen => _readerFullscreen;
  bool get readerCustomBrightness => _readerCustomBrightness;
  double get readerBrightness => _readerBrightness;

  List<ShelfRecord> get shelfRecords {
    final list = _shelf.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  /// All reading history (online non-shelf + online shelf + local), newest first.
  /// Stored persistently without count limit or time expiration.
  List<ShelfRecord> get historyRecords {
    final list = _history.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  /// Manually added exact-page bookmarks, newest first.
  List<ComicBookmark> get bookmarks => List.unmodifiable(_bookmarks);

  bool isInShelf(String uniqueKey) => _shelf.containsKey(uniqueKey);
  ShelfRecord? recordFor(String uniqueKey) =>
      _shelf[uniqueKey] ?? _history[uniqueKey];
  ShelfRecord? historyFor(String uniqueKey) => _history[uniqueKey];

  String _bookmarkKey(String comicUniqueKey, String chapterId, int pageIndex) =>
      '$comicUniqueKey::$chapterId::$pageIndex';

  bool isBookmarked(String comicUniqueKey, String chapterId, int pageIndex) {
    final id = _bookmarkKey(comicUniqueKey, chapterId, pageIndex);
    return _bookmarks.any((b) => b.id == id);
  }

  static Future<LibraryStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    final store = LibraryStore._(prefs);
    store._restore();
    return store;
  }

  void _restore() {
    final modeIdx = _prefs.getInt(_kThemeMode);
    if (modeIdx != null && modeIdx >= 0 && modeIdx < ThemeMode.values.length) {
      _themeMode = ThemeMode.values[modeIdx];
    }
    final palName = _prefs.getString(_kPalette);
    if (palName != null) {
      _palette = PalettePreset.values.firstWhere(
        (p) => p.name == palName,
        orElse: () => PalettePreset.monochrome,
      );
    }
    final rmName = _prefs.getString(_kReadingMode);
    if (rmName != null) {
      _defaultReadingMode = ComicReadingMode.values.firstWhere(
        (m) => m.name == rmName,
        orElse: () => ComicReadingMode.webtoon,
      );
    }
    _gridColumns = (_prefs.getInt(_kGridCols) ?? 3).clamp(2, 4);
    _hapticsEnabled = _prefs.getBool(_kHaptics) ?? true;
    _showExploreShelf3d = _prefs.getBool(_kShowExploreShelf3d) ?? true;
    _showShelfShelf3d = _prefs.getBool(_kShowShelfShelf3d) ?? true;
    _showLocalShelf3d = _prefs.getBool(_kShowLocalShelf3d) ?? true;
    _pinnedShelfKeys
      ..clear()
      ..addAll(_prefs.getStringList(_kPinnedShelfKeys) ?? const []);
    _pinnedLocalKeys
      ..clear()
      ..addAll(_prefs.getStringList(_kPinnedLocalKeys) ?? const []);
    _shelfCustomOrder
      ..clear()
      ..addAll(_prefs.getStringList(_kShelfCustomOrder) ?? const []);
    _localCustomOrder
      ..clear()
      ..addAll(_prefs.getStringList(_kLocalCustomOrder) ?? const []);
    _autoCheckUpdate = _prefs.getBool(_kAutoCheckUpdate) ?? true;
    _lastUpdateCheckMs = _prefs.getInt(_kLastUpdateCheckMs) ?? 0;
    _ignoredUpdateVersion = _prefs.getString(_kIgnoredUpdateVersion) ?? '';
    _shelfSortMode = _prefs.getString(_kShelfSortMode) ?? 'recent';
    _localSortMode = _prefs.getString(_kLocalSortMode) ?? 'recent';
    _totalPagesRead = _prefs.getInt(_kTotalPagesRead) ?? 0;

    _novelFontSize = (_prefs.getDouble(_kNovelFontSize) ?? 18.0).clamp(13.0, 28.0);
    _novelLineHeight = (_prefs.getDouble(_kNovelLineHeight) ?? 1.75).clamp(1.3, 2.4);
    _novelParagraphSpacing =
        (_prefs.getDouble(_kNovelParaSpacing) ?? 12.0).clamp(4.0, 28.0);
    _novelHorizontalPadding =
        (_prefs.getDouble(_kNovelHorizontalPad) ?? 22.0).clamp(12.0, 40.0);
    _novelIndent = _prefs.getBool(_kNovelIndent) ?? true;
    final nTheme = _prefs.getString(_kNovelPaperTheme);
    if (nTheme != null) {
      _novelPaperTheme = NovelPaperTheme.values.firstWhere(
        (t) => t.name == nTheme,
        orElse: () => NovelPaperTheme.warmPaper,
      );
    }
    _novelScrollMode = _prefs.getBool(_kNovelScrollMode) ?? true;
    _novelAutoScrollSpeed =
        (_prefs.getDouble(_kNovelAutoScrollSpeed) ?? 45.0).clamp(15.0, 150.0);
    _novelTtsRate = (_prefs.getDouble(_kNovelTtsRate) ?? 1.0).clamp(0.5, 2.5);
    _novelTtsEngine = _prefs.getString(_kNovelTtsEngine) ?? '';
    _novelTtsVoice = _prefs.getString(_kNovelTtsVoice) ?? '';
    _novelCustomFontPath = _prefs.getString(_kNovelCustomFontPath) ?? '';
    _novelCustomFontName = _prefs.getString(_kNovelCustomFontName) ?? '';
    WenkuHaptics.enabled = _hapticsEnabled;

    final oriName = _prefs.getString(_kReaderOrientation);
    if (oriName != null) {
      _readerOrientation = ReaderOrientationMode.values.firstWhere(
        (o) => o.name == oriName,
        orElse: () => ReaderOrientationMode.system,
      );
    }
    final scaleName = _prefs.getString(_kReaderScale);
    if (scaleName != null) {
      _readerScale = ReaderScaleMode.values.firstWhere(
        (s) => s.name == scaleName,
        orElse: () => ReaderScaleMode.fitWidth,
      );
    }
    final posName = _prefs.getString(_kReaderStartPos);
    if (posName != null) {
      _readerStartPosition = ReaderStartPosition.values.firstWhere(
        (p) => p.name == posName,
        orElse: () => ReaderStartPosition.topLeft,
      );
    }
    _readerAutoPageSeconds =
        (_prefs.getInt(_kReaderAutoPageSec) ?? 0).clamp(0, 30);
    _readerKeepScreenOn = _prefs.getBool(_kReaderKeepScreenOn) ?? true;
    _readerShowClock = _prefs.getBool(_kReaderShowClock) ?? false;
    _readerShowProgress = _prefs.getBool(_kReaderShowProgress) ?? true;
    _readerShowBattery = _prefs.getBool(_kReaderShowBattery) ?? false;
    _readerPageGap = _prefs.getBool(_kReaderPageGap) ?? false;
    _readerVolumeKeyPaging = _prefs.getBool(_kReaderVolumePaging) ?? false;
    _readerFullscreen = _prefs.getBool(_kReaderFullscreen) ?? true;
    _readerCustomBrightness = _prefs.getBool(_kReaderCustomBrightness) ?? false;
    _readerBrightness =
        (_prefs.getDouble(_kReaderBrightnessValue) ?? 1.0).clamp(0.25, 1.0);

    final rawShelf = _prefs.getString(_kShelfKey);
    if (rawShelf != null && rawShelf.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawShelf);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final rec = ShelfRecord.fromJson(Map<String, dynamic>.from(item));
              _shelf[rec.comic.uniqueKey] = rec;
            }
          }
        }
      } catch (_) {}
    }

    final rawHistory = _prefs.getString(_kHistoryKey);
    if (rawHistory != null && rawHistory.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawHistory);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              final rec = ShelfRecord.fromJson(Map<String, dynamic>.from(item));
              _history[rec.comic.uniqueKey] = rec;
            }
          }
        }
      } catch (_) {}
    } else {
      // One-time migration: copy any existing shelf progress into history
      for (final rec in _shelf.values) {
        if (rec.totalPages > 0 || rec.lastChapterTitle.isNotEmpty) {
          _history[rec.comic.uniqueKey] = rec;
        }
      }
    }

    final rawBookmarks = _prefs.getString(_kBookmarksKey);
    if (rawBookmarks != null && rawBookmarks.isNotEmpty) {
      try {
        final decoded = jsonDecode(rawBookmarks);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              _bookmarks.add(
                ComicBookmark.fromJson(Map<String, dynamic>.from(item)),
              );
            }
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _saveShelf() async {
    _shelfSaveDebounce?.cancel();
    final encoded = jsonEncode(_shelf.values.map((e) => e.toJson()).toList());
    await _prefs.setString(_kShelfKey, encoded);
  }

  void _scheduleSaveShelf() {
    _shelfSaveDebounce?.cancel();
    _shelfSaveDebounce = Timer(const Duration(milliseconds: 400), () {
      final encoded = jsonEncode(_shelf.values.map((e) => e.toJson()).toList());
      _prefs.setString(_kShelfKey, encoded);
    });
  }

  Future<void> _saveHistory() async {
    _historySaveDebounce?.cancel();
    final encoded = jsonEncode(_history.values.map((e) => e.toJson()).toList());
    await _prefs.setString(_kHistoryKey, encoded);
  }

  void _scheduleSaveHistory() {
    _historySaveDebounce?.cancel();
    _historySaveDebounce = Timer(const Duration(milliseconds: 400), () {
      final encoded = jsonEncode(_history.values.map((e) => e.toJson()).toList());
      _prefs.setString(_kHistoryKey, encoded);
    });
  }

  Future<void> _saveBookmarks() async {
    final encoded = jsonEncode(_bookmarks.map((e) => e.toJson()).toList());
    await _prefs.setString(_kBookmarksKey, encoded);
  }

  Future<void> addOrUpdateShelf(ShelfRecord record) async {
    _shelf[record.comic.uniqueKey] = record.copyWith(
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
    );
    notifyListeners();
    await _saveShelf();
  }

  Future<void> toggleFavorite(ComicSummary comic) async {
    final key = comic.uniqueKey;
    if (_shelf.containsKey(key)) {
      final existing = _shelf.remove(key);
      if (existing != null && existing.comic.isLocal) {
        if (existing.comic.isNovel) {
          await LocalNovelManager.instance.deleteNovel(existing.comic.id);
        } else {
          await LocalComicManager.instance.deleteLocalComic(existing.comic.id);
        }
        _history.remove(key);
        _bookmarks.removeWhere((b) => b.comic.uniqueKey == key);
        await _saveHistory();
        await _saveBookmarks();
      }
    } else {
      final hist = _history[key];
      _shelf[key] = (hist ?? ShelfRecord(comic: comic)).copyWith(
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
    }
    notifyListeners();
    await _saveShelf();
  }

  /// Always records progress in independent history (for both online non-shelf,
  /// online shelf, and local comics), and syncs to shelf if present.
  Future<void> updateProgress({
    required ComicSummary comic,
    required String chapterId,
    required String chapterTitle,
    required int chapterIndex,
    required int pageIndex,
    required int totalPages,
    String localArchivePath = '',
  }) async {
    final key = comic.uniqueKey;
    final now = DateTime.now().millisecondsSinceEpoch;
    final prevHist = _history[key];
    final prevShelf = _shelf[key];
    final resolvedLocalPath = localArchivePath.isNotEmpty
        ? localArchivePath
        : (prevShelf?.localArchivePath ?? prevHist?.localArchivePath ?? '');

    final updated = ShelfRecord(
      comic: comic,
      lastChapterId: chapterId,
      lastChapterTitle: chapterTitle,
      lastChapterIndex: chapterIndex,
      lastPageIndex: pageIndex,
      totalPages: totalPages,
      updatedAtMs: now,
      localArchivePath: resolvedLocalPath,
    );

    _history[key] = updated;
    if (prevShelf != null) {
      _shelf[key] = updated;
    }
    notifyListeners();
    _scheduleSaveHistory();
    if (prevShelf != null) {
      _scheduleSaveShelf();
    }
  }

  Future<void> removeHistory(String uniqueKey) async {
    _history.remove(uniqueKey);
    notifyListeners();
    await _saveHistory();
  }

  Future<void> clearHistory() async {
    _history.clear();
    notifyListeners();
    await _saveHistory();
  }

  /// Toggles an exact-page bookmark. Returns `true` if added, `false` if removed.
  Future<bool> toggleBookmark({
    required ComicSummary comic,
    required String chapterId,
    required String chapterTitle,
    required int chapterIndex,
    required int pageIndex,
    required int totalPages,
    String localArchivePath = '',
  }) async {
    final id = _bookmarkKey(comic.uniqueKey, chapterId, pageIndex);
    final idx = _bookmarks.indexWhere((b) => b.id == id);
    final bool added;
    if (idx >= 0) {
      _bookmarks.removeAt(idx);
      added = false;
    } else {
      _bookmarks.insert(
        0,
        ComicBookmark(
          id: id,
          comic: comic,
          chapterId: chapterId,
          chapterTitle: chapterTitle,
          chapterIndex: chapterIndex,
          pageIndex: pageIndex,
          totalPages: totalPages,
          createdAtMs: DateTime.now().millisecondsSinceEpoch,
          localArchivePath: localArchivePath,
        ),
      );
      added = true;
    }
    notifyListeners();
    await _saveBookmarks();
    return added;
  }

  Future<void> removeBookmark(String bookmarkId) async {
    _bookmarks.removeWhere((b) => b.id == bookmarkId);
    notifyListeners();
    await _saveBookmarks();
  }

  Future<void> setThemeMode(ThemeMode mode) async {
    _themeMode = mode;
    themeEpoch.value++;
    notifyListeners();
    await _prefs.setInt(_kThemeMode, mode.index);
  }

  Future<void> setPalette(PalettePreset preset) async {
    _palette = preset;
    themeEpoch.value++;
    notifyListeners();
    await _prefs.setString(_kPalette, preset.name);
  }

  Future<void> setDefaultReadingMode(ComicReadingMode mode) async {
    _defaultReadingMode = mode;
    notifyListeners();
    await _prefs.setString(_kReadingMode, mode.name);
  }

  Future<void> setGridColumns(int cols) async {
    _gridColumns = 3;
    notifyListeners();
    await _prefs.setInt(_kGridCols, 3);
  }

  Future<void> setHapticsEnabled(bool enabled) async {
    _hapticsEnabled = enabled;
    WenkuHaptics.enabled = enabled;
    notifyListeners();
    await _prefs.setBool(_kHaptics, enabled);
  }

  Future<void> setReaderOrientation(ReaderOrientationMode mode) async {
    _readerOrientation = mode;
    notifyListeners();
    await _prefs.setString(_kReaderOrientation, mode.name);
  }

  Future<void> setReaderScale(ReaderScaleMode mode) async {
    _readerScale = mode;
    notifyListeners();
    await _prefs.setString(_kReaderScale, mode.name);
  }

  Future<void> setReaderStartPosition(ReaderStartPosition pos) async {
    _readerStartPosition = pos;
    notifyListeners();
    await _prefs.setString(_kReaderStartPos, pos.name);
  }

  Future<void> setReaderAutoPageSeconds(int sec) async {
    _readerAutoPageSeconds = sec.clamp(0, 30);
    notifyListeners();
    await _prefs.setInt(_kReaderAutoPageSec, _readerAutoPageSeconds);
  }

  Future<void> setReaderKeepScreenOn(bool v) async {
    _readerKeepScreenOn = v;
    notifyListeners();
    await _prefs.setBool(_kReaderKeepScreenOn, v);
  }

  Future<void> setReaderShowClock(bool v) async {
    _readerShowClock = v;
    notifyListeners();
    await _prefs.setBool(_kReaderShowClock, v);
  }

  Future<void> setReaderShowProgress(bool v) async {
    _readerShowProgress = v;
    notifyListeners();
    await _prefs.setBool(_kReaderShowProgress, v);
  }

  Future<void> setReaderShowBattery(bool v) async {
    _readerShowBattery = v;
    notifyListeners();
    await _prefs.setBool(_kReaderShowBattery, v);
  }

  Future<void> setReaderPageGap(bool v) async {
    _readerPageGap = v;
    notifyListeners();
    await _prefs.setBool(_kReaderPageGap, v);
  }

  Future<void> setReaderVolumeKeyPaging(bool v) async {
    _readerVolumeKeyPaging = v;
    notifyListeners();
    await _prefs.setBool(_kReaderVolumePaging, v);
  }

  Future<void> setReaderFullscreen(bool v) async {
    _readerFullscreen = v;
    notifyListeners();
    await _prefs.setBool(_kReaderFullscreen, v);
  }

  Future<void> setReaderCustomBrightness(bool v) async {
    _readerCustomBrightness = v;
    notifyListeners();
    await _prefs.setBool(_kReaderCustomBrightness, v);
  }

  Future<void> setReaderBrightness(double v) async {
    _readerBrightness = v.clamp(0.05, 1.0);
    notifyListeners();
    await _prefs.setDouble(_kReaderBrightnessValue, _readerBrightness);
  }

  /// Exports shelf (online favorites), reading history, manual bookmarks,
  /// custom order/pins, installed JS comic sources, and preferences into a
  /// portable JSON backup string.
  String exportBackupJson({bool includeSources = true}) {
    final sourceMgr = ComicSourceManager.instance;
    final exportedSources =
        includeSources ? sourceMgr.exportSourcesForBackup() : const <Map<String, dynamic>>[];
    final payload = {
      'app': 'RyeYomi',
      'schema': 2,
      'exportedAt': DateTime.now().toIso8601String(),
      'shelf': _shelf.values
          .where((r) => !r.comic.isLocal)
          .map((e) => e.toJson())
          .toList(),
      'history': _history.values.map((e) => e.toJson()).toList(),
      'bookmarks': _bookmarks.map((e) => e.toJson()).toList(),
      'pinnedShelfKeys': _pinnedShelfKeys.toList(),
      'pinnedLocalKeys': _pinnedLocalKeys.toList(),
      'shelfCustomOrder': _shelfCustomOrder,
      'localCustomOrder': _localCustomOrder,
      'totalPagesRead': _totalPagesRead,
      if (includeSources) 'sources': exportedSources,
      if (includeSources)
        'sourceOrder': sourceMgr.sources.map((s) => s.key).toList(),
      if (includeSources && sourceMgr.lastUsedSourceKey != null)
        'lastActiveSourceKey': sourceMgr.lastUsedSourceKey,
      'settings': {
        'themeMode': _themeMode.index,
        'palette': _palette.name,
        'defaultReadingMode': _defaultReadingMode.name,
        'gridColumns': _gridColumns,
        'hapticsEnabled': _hapticsEnabled,
        'autoCheckUpdate': _autoCheckUpdate,
        'shelfSortMode': _shelfSortMode,
        'localSortMode': _localSortMode,
        'showExploreShelf3d': _showExploreShelf3d,
        'showShelfShelf3d': _showShelfShelf3d,
        'showLocalShelf3d': _showLocalShelf3d,
        'readerOrientation': _readerOrientation.name,
        'readerScale': _readerScale.name,
        'readerStartPosition': _readerStartPosition.name,
        'readerAutoPageSeconds': _readerAutoPageSeconds,
        'readerKeepScreenOn': _readerKeepScreenOn,
        'readerShowClock': _readerShowClock,
        'readerShowProgress': _readerShowProgress,
        'readerShowBattery': _readerShowBattery,
        'readerPageGap': _readerPageGap,
        'readerVolumeKeyPaging': _readerVolumeKeyPaging,
        'readerFullscreen': _readerFullscreen,
      },
    };
    return const JsonEncoder.withIndent('  ').convert(payload);
  }

  /// Imports and merges shelf, history, bookmarks, pins/custom order,
  /// comic sources, and preferences from a JSON backup (v1 & v2 compatible).
  Future<({int shelf, int history, int bookmarks, int sources})> importBackupJson(
    String raw,
  ) async {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw Exception('无效的备份文件格式（非 JSON 对象）');
    }

    var shelfAdded = 0;
    var historyAdded = 0;
    var bookmarksAdded = 0;
    var sourcesAdded = 0;

    if (decoded['shelf'] is List) {
      for (final item in decoded['shelf'] as List) {
        if (item is! Map) continue;
        final rec = ShelfRecord.fromJson(Map<String, dynamic>.from(item));
        if (rec.comic.id.isEmpty || rec.comic.isLocal) continue;
        final existing = _shelf[rec.comic.uniqueKey];
        if (existing == null || rec.updatedAtMs >= existing.updatedAtMs) {
          _shelf[rec.comic.uniqueKey] = rec;
          shelfAdded++;
        }
      }
    }

    if (decoded['history'] is List) {
      for (final item in decoded['history'] as List) {
        if (item is! Map) continue;
        final rec = ShelfRecord.fromJson(Map<String, dynamic>.from(item));
        if (rec.comic.id.isEmpty) continue;
        final existing = _history[rec.comic.uniqueKey];
        if (existing == null || rec.updatedAtMs >= existing.updatedAtMs) {
          _history[rec.comic.uniqueKey] = rec;
          historyAdded++;
        }
      }
    }

    if (decoded['bookmarks'] is List) {
      final existingIds = _bookmarks.map((b) => b.id).toSet();
      for (final item in decoded['bookmarks'] as List) {
        if (item is! Map) continue;
        final bm = ComicBookmark.fromJson(Map<String, dynamic>.from(item));
        if (bm.id.isEmpty || existingIds.contains(bm.id)) continue;
        _bookmarks.add(bm);
        existingIds.add(bm.id);
        bookmarksAdded++;
      }
      _bookmarks.sort((a, b) => b.createdAtMs.compareTo(a.createdAtMs));
    }

    if (decoded['pinnedShelfKeys'] is List) {
      for (final k in decoded['pinnedShelfKeys'] as List) {
        if (k is String && k.isNotEmpty) _pinnedShelfKeys.add(k);
      }
      await _prefs.setStringList(_kPinnedShelfKeys, _pinnedShelfKeys.toList());
    }
    if (decoded['pinnedLocalKeys'] is List) {
      for (final k in decoded['pinnedLocalKeys'] as List) {
        if (k is String && k.isNotEmpty) _pinnedLocalKeys.add(k);
      }
      await _prefs.setStringList(_kPinnedLocalKeys, _pinnedLocalKeys.toList());
    }
    if (decoded['shelfCustomOrder'] is List) {
      final list = (decoded['shelfCustomOrder'] as List)
          .whereType<String>()
          .where((k) => k.isNotEmpty)
          .toList();
      if (list.isNotEmpty) {
        _shelfCustomOrder
          ..clear()
          ..addAll(list);
        await _prefs.setStringList(_kShelfCustomOrder, _shelfCustomOrder);
      }
    }
    if (decoded['localCustomOrder'] is List) {
      final list = (decoded['localCustomOrder'] as List)
          .whereType<String>()
          .where((k) => k.isNotEmpty)
          .toList();
      if (list.isNotEmpty) {
        _localCustomOrder
          ..clear()
          ..addAll(list);
        await _prefs.setStringList(_kLocalCustomOrder, _localCustomOrder);
      }
    }

    if (decoded['sources'] is List) {
      final order = decoded['sourceOrder'] is List
          ? (decoded['sourceOrder'] as List).whereType<String>().toList()
          : null;
      final lastKey = decoded['lastActiveSourceKey']?.toString();
      sourcesAdded = await ComicSourceManager.instance.importSourcesFromBackup(
        decoded['sources'] as List,
        sourceOrder: order,
        lastActiveSourceKey: lastKey,
      );
    }

    if (decoded['totalPagesRead'] is num) {
      final restoredPages = (decoded['totalPagesRead'] as num).toInt();
      if (restoredPages > _totalPagesRead) {
        _totalPagesRead = restoredPages;
        await _prefs.setInt(_kTotalPagesRead, _totalPagesRead);
      }
    }

    if (decoded['settings'] is Map) {
      final s = Map<String, dynamic>.from(decoded['settings'] as Map);
      if (s['themeMode'] is num) {
        final idx = (s['themeMode'] as num).toInt();
        if (idx >= 0 && idx < ThemeMode.values.length) {
          await setThemeMode(ThemeMode.values[idx]);
        }
      }
      if (s['palette'] is String) {
        final pal = PalettePreset.values.where((p) => p.name == s['palette']);
        if (pal.isNotEmpty) await setPalette(pal.first);
      }
      if (s['gridColumns'] is num) {
        await setGridColumns((s['gridColumns'] as num).toInt());
      }
      if (s['hapticsEnabled'] is bool) {
        await setHapticsEnabled(s['hapticsEnabled'] as bool);
      }
      if (s['autoCheckUpdate'] is bool) {
        await setAutoCheckUpdate(s['autoCheckUpdate'] as bool);
      }
      if (s['shelfSortMode'] is String) {
        await setShelfSortMode(s['shelfSortMode'] as String);
      }
      if (s['localSortMode'] is String) {
        await setLocalSortMode(s['localSortMode'] as String);
      }
      if (s['showExploreShelf3d'] is bool) {
        await setShowExploreShelf3d(s['showExploreShelf3d'] as bool);
      }
      if (s['showShelfShelf3d'] is bool) {
        await setShowShelfShelf3d(s['showShelfShelf3d'] as bool);
      }
      if (s['showLocalShelf3d'] is bool) {
        await setShowLocalShelf3d(s['showLocalShelf3d'] as bool);
      }
      if (s['defaultReadingMode'] is String) {
        final rm = ComicReadingMode.values.where(
          (m) => m.name == s['defaultReadingMode'],
        );
        if (rm.isNotEmpty) await setDefaultReadingMode(rm.first);
      }
    }

    await _saveShelf();
    await _saveHistory();
    await _saveBookmarks();
    notifyListeners();
    return (
      shelf: shelfAdded,
      history: historyAdded,
      bookmarks: bookmarksAdded,
      sources: sourcesAdded,
    );
  }
}
