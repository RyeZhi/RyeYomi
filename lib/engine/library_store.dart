import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../theme/archive_theme.dart';
import 'comic_models.dart';
import 'local_comic_manager.dart';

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

  ThemeMode _themeMode = ThemeMode.system;
  PalettePreset _palette = PalettePreset.monochrome;
  ComicReadingMode _defaultReadingMode = ComicReadingMode.webtoon;
  int _gridColumns = 3;
  bool _hapticsEnabled = true;
  bool _showExploreShelf3d = true;
  bool _showShelfShelf3d = true;
  bool _showLocalShelf3d = true;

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
    final encoded = jsonEncode(_shelf.values.map((e) => e.toJson()).toList());
    await _prefs.setString(_kShelfKey, encoded);
  }

  Future<void> _saveHistory() async {
    final encoded = jsonEncode(_history.values.map((e) => e.toJson()).toList());
    await _prefs.setString(_kHistoryKey, encoded);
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
        await LocalComicManager.instance.deleteLocalComic(existing.comic.id);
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
    await _saveHistory();
    if (prevShelf != null) {
      await _saveShelf();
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
    notifyListeners();
    await _prefs.setInt(_kThemeMode, mode.index);
  }

  Future<void> setPalette(PalettePreset preset) async {
    _palette = preset;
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
  /// and preferences into a portable JSON backup string.
  String exportBackupJson() {
    final payload = {
      'app': 'RyeYomi',
      'schema': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'shelf': _shelf.values
          .where((r) => !r.comic.isLocal)
          .map((e) => e.toJson())
          .toList(),
      'history': _history.values.map((e) => e.toJson()).toList(),
      'bookmarks': _bookmarks.map((e) => e.toJson()).toList(),
      'settings': {
        'themeMode': _themeMode.index,
        'palette': _palette.name,
        'defaultReadingMode': _defaultReadingMode.name,
        'gridColumns': _gridColumns,
        'hapticsEnabled': _hapticsEnabled,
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

  /// Imports and merges shelf, history, bookmarks, and preferences from a JSON backup.
  Future<({int shelf, int history, int bookmarks})> importBackupJson(
    String raw,
  ) async {
    final decoded = jsonDecode(raw);
    if (decoded is! Map) {
      throw Exception('无效的备份文件格式（非 JSON 对象）');
    }

    var shelfAdded = 0;
    var historyAdded = 0;
    var bookmarksAdded = 0;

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

    if (decoded['settings'] is Map) {
      final s = Map<String, dynamic>.from(decoded['settings'] as Map);
      if (s['gridColumns'] is num) {
        await setGridColumns((s['gridColumns'] as num).toInt());
      }
      if (s['hapticsEnabled'] is bool) {
        await setHapticsEnabled(s['hapticsEnabled'] as bool);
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
    );
  }
}
