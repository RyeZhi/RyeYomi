import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';

import 'comic_models.dart';

/// Imports and serves local CBZ / ZIP comic archives.
class LocalComicManager {
  LocalComicManager._();
  static final LocalComicManager instance = LocalComicManager._();

  static const _imageExts = {'.jpg', '.jpeg', '.png', '.webp', '.gif', '.bmp'};

  Future<Directory> _localRoot() async {
    final dir = await getApplicationDocumentsDirectory();
    final root = Directory(p.join(dir.path, 'wenku_comic', 'local_comics'));
    await root.create(recursive: true);
    return root;
  }

  /// Imports a local `.cbz` or `.zip` archive into app storage.
  Future<ShelfRecord> importArchiveFile(String sourcePath, String displayName) async {
    final root = await _localRoot();
    final id = const Uuid().v4().substring(0, 12);
    final comicDir = Directory(p.join(root.path, id));
    await comicDir.create(recursive: true);

    final bytes = await File(sourcePath).readAsBytes();
    final archive = ZipDecoder().decodeBytes(bytes);

    final imageEntries = archive.files
        .where((f) => f.isFile && _isImagePath(f.name))
        .toList()
      ..sort((a, b) => naturalCompare(a.name, b.name));

    if (imageEntries.isEmpty) {
      await comicDir.delete(recursive: true);
      throw Exception('压缩包内未找到图片文件（支持 JPG/PNG/WebP）');
    }

    final pagesDir = Directory(p.join(comicDir.path, 'pages'));
    await pagesDir.create(recursive: true);

    String coverPath = '';
    for (var i = 0; i < imageEntries.length; i++) {
      final entry = imageEntries[i];
      final ext = p.extension(entry.name).toLowerCase();
      final outName = '${(i + 1).toString().padLeft(4, '0')}$ext';
      final outFile = File(p.join(pagesDir.path, outName));
      await outFile.writeAsBytes(entry.content as List<int>);
      if (i == 0) coverPath = outFile.path;
    }

    final title = p.basenameWithoutExtension(displayName);
    final summary = ComicSummary(
      id: id,
      sourceKey: 'local',
      title: title,
      cover: coverPath,
      subtitle: '本地漫画 · 共 ${imageEntries.length} 页',
      isLocal: true,
    );

    return ShelfRecord(
      comic: summary,
      lastChapterId: 'local_full',
      lastChapterTitle: '全一卷',
      totalPages: imageEntries.length,
      updatedAtMs: DateTime.now().millisecondsSinceEpoch,
      localArchivePath: pagesDir.path,
    );
  }

  Future<List<String>> getLocalPagePaths(String pagesDirPath) async {
    final dir = Directory(pagesDirPath);
    if (!await dir.exists()) return const [];
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => _isImagePath(f.path))
        .toList()
      ..sort((a, b) => naturalCompare(a.path, b.path));
    return files.map((f) => f.path).toList();
  }

  Future<void> deleteLocalComic(String id) async {
    final root = await _localRoot();
    final comicDir = Directory(p.join(root.path, id));
    if (await comicDir.exists()) {
      await comicDir.delete(recursive: true);
    }
  }

  /// Losslessly packages a local imported comic directory into a standard `.zip` file.
  Future<File> buildZipArchive(String pagesDirPath, String title) async {
    final dir = Directory(pagesDirPath);
    if (!await dir.exists()) {
      throw Exception('找不到本地漫画页面目录');
    }
    final files = dir
        .listSync()
        .whereType<File>()
        .where((f) => _isImagePath(f.path))
        .toList()
      ..sort((a, b) => naturalCompare(p.basename(a.path), p.basename(b.path)));
    if (files.isEmpty) {
      throw Exception('本地漫画目录内无图片文件');
    }
    final tmpDir = await getTemporaryDirectory();
    final safeName = title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final outPath = p.join(
      tmpDir.path,
      '${safeName.isEmpty ? 'comic' : safeName}_${DateTime.now().millisecondsSinceEpoch}.zip',
    );
    final encoder = ZipFileEncoder()..create(outPath, level: 0);
    try {
      for (final f in files) {
        await encoder.addFile(f, p.basename(f.path));
      }
    } finally {
      encoder.close();
    }
    return File(outPath);
  }

  bool _isImagePath(String filePath) {
    final name = p.basename(filePath);
    if (name.startsWith('._') || filePath.contains('__MACOSX')) return false;
    return _imageExts.contains(p.extension(name).toLowerCase());
  }

  static int naturalCompare(String a, String b) {
    final reg = RegExp(r'(\d+|\D+)');
    final ma = reg.allMatches(a.toLowerCase()).map((m) => m.group(0)!).toList();
    final mb = reg.allMatches(b.toLowerCase()).map((m) => m.group(0)!).toList();
    final len = ma.length < mb.length ? ma.length : mb.length;
    for (var i = 0; i < len; i++) {
      final na = int.tryParse(ma[i]);
      final nb = int.tryParse(mb[i]);
      if (na != null && nb != null) {
        if (na != nb) return na.compareTo(nb);
      } else {
        final cmp = ma[i].compareTo(mb[i]);
        if (cmp != 0) return cmp;
      }
    }
    return ma.length.compareTo(mb.length);
  }
}
