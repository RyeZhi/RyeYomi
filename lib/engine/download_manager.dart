import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'comic_models.dart';
import 'comic_source_manager.dart';
import 'js_engine.dart';

class DownloadedChapterInfo {
  const DownloadedChapterInfo({
    required this.id,
    required this.title,
    required this.pageCount,
    required this.downloadedAtMs,
    this.dirName = '',
  });

  final String id;
  final String title;
  final int pageCount;
  final int downloadedAtMs;
  final String dirName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'pageCount': pageCount,
        'downloadedAtMs': downloadedAtMs,
        if (dirName.isNotEmpty) 'dirName': dirName,
      };

  factory DownloadedChapterInfo.fromJson(Map<String, dynamic> json) =>
      DownloadedChapterInfo(
        id: json['id']?.toString() ?? '',
        title: json['title']?.toString() ?? '',
        pageCount: (json['pageCount'] as num?)?.toInt() ?? 0,
        downloadedAtMs: (json['downloadedAtMs'] as num?)?.toInt() ?? 0,
        dirName: json['dirName']?.toString() ?? '',
      );
}

class DownloadedComic {
  const DownloadedComic({
    required this.comic,
    required this.localCoverPath,
    required this.chapters,
    required this.updatedAtMs,
  });

  final ComicSummary comic;
  final String localCoverPath;
  final List<DownloadedChapterInfo> chapters;
  final int updatedAtMs;

  int get totalPages => chapters.fold<int>(0, (s, c) => s + c.pageCount);

  ComicSummary toOfflineSummary() => ComicSummary(
        id: comic.id,
        sourceKey: comic.sourceKey,
        title: comic.title,
        cover: localCoverPath.isNotEmpty ? localCoverPath : comic.cover,
        subtitle: '离线下载 · ${chapters.length} 话',
        description: comic.description,
        tags: comic.tags,
        isLocal: localCoverPath.isNotEmpty,
      );

  Map<String, dynamic> toJson() => {
        'comic': comic.toJson(),
        'localCoverPath': localCoverPath,
        'chapters': chapters.map((c) => c.toJson()).toList(),
        'updatedAtMs': updatedAtMs,
      };

  factory DownloadedComic.fromJson(Map<String, dynamic> json) =>
      DownloadedComic(
        comic: ComicSummary.fromJson(
          Map<String, dynamic>.from(json['comic'] as Map? ?? const {}),
        ),
        localCoverPath: json['localCoverPath']?.toString() ?? '',
        chapters: (json['chapters'] as List? ?? const [])
            .whereType<Map>()
            .map(
              (m) => DownloadedChapterInfo.fromJson(
                Map<String, dynamic>.from(m),
              ),
            )
            .toList(),
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
      );
}

class _DownloadJob {
  _DownloadJob({
    required this.comic,
    required this.chapter,
  });

  final ComicSummary comic;
  final ComicChapter chapter;
  final Completer<bool> completer = Completer<bool>();
}

typedef ChapterImagesFetcher = Future<List<String>> Function(
  String sourceKey,
  String comicId,
  String epId,
);

typedef ImageBytesDownloader = Future<Uint8List?> Function(
  String sourceKey,
  String comicId,
  String epId,
  String url,
);

/// Manages offline downloaded chapters for online JS comic sources.
/// Uses a single serialized FIFO queue, MD5 collision-free folder names,
/// live-state merges, and atomic manifest writes.
class DownloadManager extends ChangeNotifier {
  DownloadManager._();
  static final DownloadManager instance = DownloadManager._();

  final Map<String, DownloadedComic> _comics = {};
  final Set<String> _queuedChapterKeys = {};
  final Queue<_DownloadJob> _queue = Queue<_DownloadJob>();
  bool _workerRunning = false;

  String _rootDir = '';
  bool _initialized = false;

  String? _activeComicKey;
  String _activeStatus = '';
  double _activeProgress = 0;

  @visibleForTesting
  ChapterImagesFetcher? debugImagesFetcher;
  @visibleForTesting
  ImageBytesDownloader? debugImageDownloader;

  bool get isDownloading => _workerRunning || _queuedChapterKeys.isNotEmpty;
  String? get activeComicKey => _activeComicKey;
  String get activeStatus => _activeStatus;
  double get activeProgress => _activeProgress;

  List<DownloadedComic> get downloadedComics {
    final list = _comics.values.toList()
      ..sort((a, b) => b.updatedAtMs.compareTo(a.updatedAtMs));
    return list;
  }

  String _hashId(String raw) =>
      md5.convert(utf8.encode(raw)).toString().substring(0, 16);

  String _comicFolderName(String sourceKey, String comicId) =>
      'c_${_hashId('$sourceKey::$comicId')}';

  String _chapterDirName(String epId) => 'ep_${_hashId(epId)}';

  String _comicKey(String sourceKey, String comicId) => '$sourceKey::$comicId';

  String _chapterTaskKey(String sourceKey, String comicId, String epId) =>
      '$sourceKey::$comicId::$epId';

  Directory _comicDir(String sourceKey, String comicId) =>
      Directory('$_rootDir/${_comicFolderName(sourceKey, comicId)}');

  Directory _chapterDir(
    String sourceKey,
    String comicId,
    String epId, {
    String? explicitDirName,
  }) {
    final dirName = (explicitDirName != null && explicitDirName.isNotEmpty)
        ? explicitDirName
        : _chapterDirName(epId);
    return Directory('${_comicDir(sourceKey, comicId).path}/$dirName');
  }

  bool isChapterDownloading(String sourceKey, String comicId, String epId) =>
      _queuedChapterKeys.contains(_chapterTaskKey(sourceKey, comicId, epId));

  bool isComicDownloading(String sourceKey, String comicId) {
    final prefix = '$sourceKey::$comicId::';
    return _queuedChapterKeys.any((k) => k.startsWith(prefix));
  }

  Future<void> init({String? overrideRootDir}) async {
    if (_initialized && overrideRootDir == null) return;
    if (overrideRootDir != null) {
      _rootDir = overrideRootDir;
    } else {
      final doc = await getApplicationDocumentsDirectory();
      _rootDir = '${doc.path}/wenku_comic/downloads';
    }
    final root = Directory(_rootDir);
    await root.create(recursive: true);
    _comics.clear();

    for (final entity in root.listSync().whereType<Directory>()) {
      final manifest = File('${entity.path}/manifest.json');
      if (!manifest.existsSync()) continue;
      try {
        final decoded = jsonDecode(await manifest.readAsString());
        if (decoded is Map) {
          final dc =
              DownloadedComic.fromJson(Map<String, dynamic>.from(decoded));
          final dedup = <String, DownloadedChapterInfo>{};
          for (final ch in dc.chapters) {
            if (ch.id.isEmpty) continue;
            // Verify chapter folder actually has at least 1 image file on disk
            final dir = _resolveExistingChapterDir(entity.path, ch);
            if (dir != null) {
              dedup[ch.id] = DownloadedChapterInfo(
                id: ch.id,
                title: ch.title,
                pageCount: ch.pageCount,
                downloadedAtMs: ch.downloadedAtMs,
                dirName: dir.uri.pathSegments
                    .where((s) => s.isNotEmpty)
                    .last,
              );
            }
          }
          if (dedup.isNotEmpty) {
            _comics[dc.comic.uniqueKey] = DownloadedComic(
              comic: dc.comic,
              localCoverPath: dc.localCoverPath,
              chapters: dedup.values.toList(),
              updatedAtMs: dc.updatedAtMs,
            );
          }
        }
      } catch (_) {}
    }
    _initialized = true;
    notifyListeners();
  }

  @visibleForTesting
  void resetForTest() {
    _comics.clear();
    _queuedChapterKeys.clear();
    _queue.clear();
    _workerRunning = false;
    _activeComicKey = null;
    _activeStatus = '';
    _activeProgress = 0;
    _initialized = false;
  }

  Directory? _resolveExistingChapterDir(
    String comicDirPath,
    DownloadedChapterInfo ch,
  ) {
    final candidates = <String>[
      if (ch.dirName.isNotEmpty) ch.dirName,
      _chapterDirName(ch.id),
      'ep_${ch.id.replaceAll(RegExp(r'[^a-zA-Z0-9_\-]'), '_')}',
    ];
    for (final name in candidates) {
      final d = Directory('$comicDirPath/$name');
      if (d.existsSync() &&
          d.listSync().whereType<File>().any((f) => f.path.endsWith('.img'))) {
        return d;
      }
    }
    return null;
  }

  bool isChapterDownloaded(String sourceKey, String comicId, String epId) {
    final dc = _comics[_comicKey(sourceKey, comicId)];
    if (dc == null) return false;
    return dc.chapters.any((c) => c.id == epId);
  }

  int downloadedChapterCount(String sourceKey, String comicId) =>
      _comics[_comicKey(sourceKey, comicId)]?.chapters.length ?? 0;

  DownloadedComic? findComic(String sourceKey, String comicId) =>
      _comics[_comicKey(sourceKey, comicId)];

  /// Builds an offline [ComicDetail] from downloaded manifest metadata so
  /// [ComicDetailPage] works seamlessly even with zero network connectivity.
  ComicDetail? buildOfflineDetail(String sourceKey, String comicId) {
    final dc = _comics[_comicKey(sourceKey, comicId)];
    if (dc == null || dc.chapters.isEmpty) return null;
    return ComicDetail(
      id: dc.comic.id,
      sourceKey: dc.comic.sourceKey,
      title: dc.comic.title,
      cover: dc.localCoverPath.isNotEmpty ? dc.localCoverPath : dc.comic.cover,
      subtitle: dc.comic.subtitle,
      description: dc.comic.description,
      tags: dc.comic.tags.isNotEmpty ? {'标签': dc.comic.tags} : const {},
      chapters: dc.chapters
          .map((c) => ComicChapter(id: c.id, title: c.title))
          .toList(),
      updateTime: '离线缓存 · ${dc.chapters.length} 话',
      isLocal: false,
    );
  }

  /// Losslessly packages all downloaded chapters of a comic into a standard `.cbz`
  /// file in a temporary directory and returns the file. Caller should delete it after export.
  Future<File> buildCbzArchive(String sourceKey, String comicId) async {
    final dc = _comics[_comicKey(sourceKey, comicId)];
    if (dc == null || dc.chapters.isEmpty) {
      throw Exception('没有已下载的章节可导出');
    }
    final tmp = await getTemporaryDirectory();
    final safeTitle = dc.comic.title
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    final outPath =
        '${tmp.path}/${safeTitle.isEmpty ? 'comic' : safeTitle}_${DateTime.now().millisecondsSinceEpoch}.cbz';
    final encoder = ZipFileEncoder()..create(outPath, level: 0);

    final multi = dc.chapters.length > 1;
    for (var ci = 0; ci < dc.chapters.length; ci++) {
      final ch = dc.chapters[ci];
      final pages = getLocalChapterPages(sourceKey, comicId, ch.id);
      if (pages == null || pages.isEmpty) continue;
      final safeCh = ch.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
      final prefix = multi
          ? '${(ci + 1).toString().padLeft(3, '0')}_${safeCh.isEmpty ? 'ep' : safeCh}/'
          : '';
      for (var pi = 0; pi < pages.length; pi++) {
        final f = File(pages[pi]);
        if (!f.existsSync()) continue;
        final name = '$prefix${(pi + 1).toString().padLeft(4, '0')}.jpg';
        await encoder.addFile(f, name);
      }
    }
    await encoder.close();
    return File(outPath);
  }

  /// Returns sorted local image file paths if the chapter is downloaded, or null.
  List<String>? getLocalChapterPages(
    String sourceKey,
    String comicId,
    String epId,
  ) {
    if (!_initialized) return null;
    final dc = _comics[_comicKey(sourceKey, comicId)];
    if (dc == null) return null;
    final ch = dc.chapters.where((c) => c.id == epId).firstOrNull;
    if (ch == null) return null;
    final dir = _chapterDir(
      sourceKey,
      comicId,
      epId,
      explicitDirName: ch.dirName,
    );
    if (!dir.existsSync()) return null;
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => f.path.endsWith('.img'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
    if (files.isEmpty) return null;
    return files.map((f) => f.path).toList();
  }

  Future<void> _saveManifestAtomic(DownloadedComic dc) async {
    final dir = _comicDir(dc.comic.sourceKey, dc.comic.id);
    await dir.create(recursive: true);
    final tmp = File('${dir.path}/manifest.json.tmp');
    final target = File('${dir.path}/manifest.json');
    await tmp.writeAsString(jsonEncode(dc.toJson()), flush: true);
    await tmp.rename(target.path);
  }

  Future<String> _cacheCoverIfNeeded(ComicSummary comic) async {
    final dir = _comicDir(comic.sourceKey, comic.id);
    await dir.create(recursive: true);
    final coverFile = File('${dir.path}/cover.img');
    if (coverFile.existsSync() && coverFile.lengthSync() > 0) {
      return coverFile.path;
    }
    if (comic.cover.isEmpty ||
        comic.cover.startsWith('demo://') ||
        debugImageDownloader != null) {
      return '';
    }
    try {
      await ComicJsEngine.instance.ensureInit();
      final req = await ComicSourceManager.instance.resolveImageRequest(
        comic.sourceKey,
        comic.cover,
        comicId: comic.id,
        isThumbnail: true,
      );
      final resp = await ComicJsEngine.instance.dio.get<List<int>>(
        req.url,
        options: Options(
          responseType: ResponseType.bytes,
          headers: {'User-Agent': kDefaultWebUA, ...req.headers},
        ),
      );
      if (resp.statusCode == 200 &&
          resp.data != null &&
          resp.data!.isNotEmpty) {
        await coverFile.writeAsBytes(resp.data!, flush: true);
        return coverFile.path;
      }
    } catch (_) {}
    return '';
  }

  Future<({int ok, List<String> failed})> downloadChapters({
    required ComicSummary comic,
    required List<ComicChapter> chapters,
  }) async {
    await init();

    final jobs = <_DownloadJob>[];
    for (final ch in chapters) {
      if (isChapterDownloaded(comic.sourceKey, comic.id, ch.id) ||
          isChapterDownloading(comic.sourceKey, comic.id, ch.id)) {
        continue;
      }
      _queuedChapterKeys.add(_chapterTaskKey(comic.sourceKey, comic.id, ch.id));
      final job = _DownloadJob(comic: comic, chapter: ch);
      _queue.add(job);
      jobs.add(job);
    }
    if (jobs.isEmpty) {
      return (ok: 0, failed: const <String>[]);
    }

    notifyListeners();
    if (!_workerRunning) {
      unawaited(_runWorker());
    }

    var ok = 0;
    final failed = <String>[];
    for (final job in jobs) {
      final success = await job.completer.future;
      if (success) {
        ok++;
      } else {
        failed.add(job.chapter.title);
      }
    }
    return (ok: ok, failed: failed);
  }

  Future<void> _runWorker() async {
    if (_workerRunning) return;
    _workerRunning = true;
    notifyListeners();

    try {
      while (_queue.isNotEmpty) {
        final job = _queue.removeFirst();
        final comic = job.comic;
        final ch = job.chapter;
        final taskKey = _chapterTaskKey(comic.sourceKey, comic.id, ch.id);
        final remainingAfterThis = _queue.length;
        _activeComicKey = comic.uniqueKey;
        _activeStatus = '正在获取目录：${ch.title}';
        _activeProgress = 0;
        notifyListeners();

        var success = false;
        try {
          final localCover = await _cacheCoverIfNeeded(comic);
          final urls = debugImagesFetcher != null
              ? await debugImagesFetcher!(comic.sourceKey, comic.id, ch.id)
              : await ComicSourceManager.instance
                  .loadChapterImages(comic.sourceKey, comic.id, ch.id);

          if (urls.isNotEmpty) {
            final dirName = _chapterDirName(ch.id);
            final epDir = _chapterDir(
              comic.sourceKey,
              comic.id,
              ch.id,
              explicitDirName: dirName,
            );
            if (epDir.existsSync()) {
              await epDir.delete(recursive: true);
            }
            await epDir.create(recursive: true);

            var savedPages = 0;
            for (var pi = 0; pi < urls.length; pi++) {
              final tail =
                  remainingAfterThis > 0 ? '（队列剩余 $remainingAfterThis 话）' : '';
              _activeStatus =
                  '正在下载 ${ch.title} (${pi + 1}/${urls.length})$tail';
              _activeProgress = (pi + 1) / urls.length;
              notifyListeners();

              Uint8List? bytes;
              if (debugImageDownloader != null) {
                bytes = await debugImageDownloader!(
                  comic.sourceKey,
                  comic.id,
                  ch.id,
                  urls[pi],
                );
              } else {
                await ComicJsEngine.instance.ensureInit();
                final req =
                    await ComicSourceManager.instance.resolveImageRequest(
                  comic.sourceKey,
                  urls[pi],
                  comicId: comic.id,
                  epId: ch.id,
                );
                final resp = await ComicJsEngine.instance.dio.get<List<int>>(
                  req.url,
                  options: Options(
                    responseType: ResponseType.bytes,
                    headers: {'User-Agent': kDefaultWebUA, ...req.headers},
                  ),
                );
                if (resp.statusCode == 200 &&
                    resp.data != null &&
                    resp.data!.isNotEmpty) {
                  bytes = Uint8List.fromList(resp.data!);
                }
              }

              if (bytes != null && bytes.isNotEmpty) {
                final idxStr = (pi + 1).toString().padLeft(4, '0');
                await File('${epDir.path}/$idxStr.img')
                    .writeAsBytes(bytes, flush: true);
                savedPages++;
              }
            }

            if (savedPages > 0) {
              // Merge into LIVE _comics state at commit time (never stale snapshot!)
              final live = _comics[comic.uniqueKey];
              final merged = <String, DownloadedChapterInfo>{
                if (live != null)
                  for (final c in live.chapters) c.id: c,
              };
              merged[ch.id] = DownloadedChapterInfo(
                id: ch.id,
                title: ch.title,
                pageCount: savedPages,
                downloadedAtMs: DateTime.now().millisecondsSinceEpoch,
                dirName: dirName,
              );
              final updated = DownloadedComic(
                comic: comic,
                localCoverPath:
                    localCover.isNotEmpty ? localCover : (live?.localCoverPath ?? ''),
                chapters: merged.values.toList(),
                updatedAtMs: DateTime.now().millisecondsSinceEpoch,
              );
              _comics[comic.uniqueKey] = updated;
              await _saveManifestAtomic(updated);
              success = true;
            }
          }
        } catch (_) {
          success = false;
        } finally {
          _queuedChapterKeys.remove(taskKey);
          if (!job.completer.isCompleted) {
            job.completer.complete(success);
          }
          notifyListeners();
        }
      }
    } finally {
      _workerRunning = false;
      _activeComicKey = null;
      _activeStatus = '';
      _activeProgress = 0;
      notifyListeners();
    }
  }

  Future<void> deleteChapter(
    String sourceKey,
    String comicId,
    String epId,
  ) async {
    final key = _comicKey(sourceKey, comicId);
    final dc = _comics[key];
    if (dc == null) return;
    final ch = dc.chapters.where((c) => c.id == epId).firstOrNull;
    final epDir = _chapterDir(
      sourceKey,
      comicId,
      epId,
      explicitDirName: ch?.dirName,
    );
    if (epDir.existsSync()) {
      await epDir.delete(recursive: true);
    }
    final remaining = dc.chapters.where((c) => c.id != epId).toList();
    if (remaining.isEmpty) {
      await deleteComic(sourceKey, comicId);
    } else {
      final updated = DownloadedComic(
        comic: dc.comic,
        localCoverPath: dc.localCoverPath,
        chapters: remaining,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      );
      _comics[key] = updated;
      await _saveManifestAtomic(updated);
      notifyListeners();
    }
  }

  Future<void> deleteComic(String sourceKey, String comicId) async {
    final key = _comicKey(sourceKey, comicId);
    _comics.remove(key);
    final dir = _comicDir(sourceKey, comicId);
    if (dir.existsSync()) {
      await dir.delete(recursive: true);
    }
    notifyListeners();
  }
}
