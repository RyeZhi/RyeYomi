import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:flutter/services.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'comic_models.dart';

class NovelBlock {
  const NovelBlock.text(this.text)
      : isImage = false,
        imagePath = '';

  const NovelBlock.image(this.imagePath)
      : isImage = true,
        text = '';

  final bool isImage;
  final String text;
  final String imagePath;

  Map<String, dynamic> toJson() => isImage
      ? {'t': 'i', 'p': imagePath}
      : {'t': 'p', 'x': text};

  factory NovelBlock.fromJson(Map<String, dynamic> json) {
    if (json['t'] == 'i') {
      return NovelBlock.image(json['p']?.toString() ?? '');
    }
    return NovelBlock.text(json['x']?.toString() ?? '');
  }
}

class NovelChapterMeta {
  const NovelChapterMeta({
    required this.id,
    required this.title,
    required this.fileName,
  });

  final String id;
  final String title;
  final String fileName;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'fileName': fileName,
      };

  factory NovelChapterMeta.fromJson(Map<String, dynamic> json) {
    return NovelChapterMeta(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      fileName: json['fileName']?.toString() ?? '',
    );
  }
}

class NovelManifest {
  const NovelManifest({
    required this.id,
    required this.title,
    required this.author,
    required this.format,
    required this.coverPath,
    required this.chapters,
    required this.charCount,
    required this.createdAtMs,
  });

  final String id;
  final String title;
  final String author;
  final String format; // epub / txt / md
  final String coverPath;
  final List<NovelChapterMeta> chapters;
  final int charCount;
  final int createdAtMs;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'author': author,
        'format': format,
        'coverPath': coverPath,
        'chapters': chapters.map((c) => c.toJson()).toList(),
        'charCount': charCount,
        'createdAtMs': createdAtMs,
      };

  factory NovelManifest.fromJson(Map<String, dynamic> json) {
    final rawCh = json['chapters'] is List ? json['chapters'] as List : const [];
    return NovelManifest(
      id: json['id']?.toString() ?? '',
      title: json['title']?.toString() ?? '未命名小说',
      author: json['author']?.toString() ?? '',
      format: json['format']?.toString() ?? 'txt',
      coverPath: json['coverPath']?.toString() ?? '',
      chapters: rawCh
          .whereType<Map>()
          .map((e) => NovelChapterMeta.fromJson(Map<String, dynamic>.from(e)))
          .toList(),
      charCount: (json['charCount'] as num?)?.toInt() ?? 0,
      createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
    );
  }
}

class NovelSearchHit {
  const NovelSearchHit({
    required this.chapterIndex,
    required this.chapterTitle,
    required this.blockIndex,
    required this.snippet,
  });

  final int chapterIndex;
  final int chapterTitle;
  final int blockIndex;
  final String snippet;
}

class NovelSearchResult {
  const NovelSearchResult({
    required this.chapterIndex,
    required this.chapterTitle,
    required this.blockIndex,
    required this.snippet,
  });

  final int chapterIndex;
  final String chapterTitle;
  final int blockIndex;
  final String snippet;
}

class LocalNovelManager {
  LocalNovelManager._();
  static final LocalNovelManager instance = LocalNovelManager._();

  static const String userFontFamily = 'NovelUserFont';
  static final Set<String> _loadedFonts = {};

  Future<Directory> _novelsRootDir() async {
    final docDir = await getApplicationDocumentsDirectory();
    final root = Directory(p.join(docDir.path, 'local_novels'));
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  Future<Directory> _fontsRootDir() async {
    final docDir = await getApplicationDocumentsDirectory();
    final root = Directory(p.join(docDir.path, 'novel_fonts'));
    if (!await root.exists()) {
      await root.create(recursive: true);
    }
    return root;
  }

  static bool isSupportedNovelExtension(String filePath) {
    final ext = p.extension(filePath).toLowerCase();
    return ext == '.epub' || ext == '.txt' || ext == '.md';
  }

  /// Imports a `.ttf` / `.otf` file into app storage and loads it as [userFontFamily].
  Future<({String path, String name})> importCustomFont(String sourcePath) async {
    final src = File(sourcePath);
    if (!await src.exists()) {
      throw Exception('字体文件不存在');
    }
    final bytes = await src.readAsBytes();
    final fontsDir = await _fontsRootDir();
    final baseName = p.basename(sourcePath);
    final dest = File(
      p.join(fontsDir.path, '${DateTime.now().millisecondsSinceEpoch}_$baseName'),
    );
    await dest.writeAsBytes(bytes, flush: true);
    await ensureCustomFontLoaded(dest.path);
    return (path: dest.path, name: p.basenameWithoutExtension(sourcePath));
  }

  Future<bool> ensureCustomFontLoaded(String fontPath) async {
    if (fontPath.isEmpty) return false;
    if (_loadedFonts.contains(fontPath)) return true;
    final f = File(fontPath);
    if (!await f.exists()) return false;
    try {
      final bytes = await f.readAsBytes();
      final loader = FontLoader(userFontFamily);
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
      await loader.load();
      _loadedFonts.add(fontPath);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<ShelfRecord> importNovelFile(String sourceFilePath) async {
    final src = File(sourceFilePath);
    if (!await src.exists()) {
      throw Exception('找不到所选文件：$sourceFilePath');
    }
    final ext = p.extension(sourceFilePath).toLowerCase();
    final bytes = await src.readAsBytes();
    final id = 'novel_${DateTime.now().millisecondsSinceEpoch}';
    final root = await _novelsRootDir();
    final novelDir = Directory(p.join(root.path, id));
    final chaptersDir = Directory(p.join(novelDir.path, 'chapters'));
    await chaptersDir.create(recursive: true);

    try {
      final defaultTitle = p.basenameWithoutExtension(sourceFilePath).trim();
      NovelManifest manifest;
      if (ext == '.epub') {
        manifest = await _parseEpub(
          id: id,
          defaultTitle: defaultTitle.isEmpty ? '未命名小说' : defaultTitle,
          bytes: bytes,
          novelDir: novelDir,
          chaptersDir: chaptersDir,
        );
      } else if (ext == '.md') {
        manifest = await _parseMarkdown(
          id: id,
          defaultTitle: defaultTitle.isEmpty ? '未命名文档' : defaultTitle,
          bytes: bytes,
          chaptersDir: chaptersDir,
        );
      } else {
        manifest = await _parseTxt(
          id: id,
          defaultTitle: defaultTitle.isEmpty ? '未命名小说' : defaultTitle,
          bytes: bytes,
          chaptersDir: chaptersDir,
        );
      }

      if (manifest.chapters.isEmpty) {
        throw Exception('未能解析出可阅读的正文内容');
      }

      final manifestFile = File(p.join(novelDir.path, 'manifest.json'));
      await manifestFile.writeAsString(
        jsonEncode(manifest.toJson()),
        flush: true,
      );

      final coverToken = manifest.coverPath.isNotEmpty
          ? manifest.coverPath
          : 'novel_cover://${Uri.encodeComponent(manifest.format.toUpperCase())}/${Uri.encodeComponent(manifest.title)}/${Uri.encodeComponent(manifest.author)}';

      final summary = ComicSummary(
        id: id,
        sourceKey: 'local_novel',
        title: manifest.title,
        subtitle: manifest.author.isNotEmpty
            ? '${manifest.format.toUpperCase()} · ${manifest.author}'
            : '${manifest.format.toUpperCase()} · 共 ${manifest.chapters.length} 章',
        cover: coverToken,
        isLocal: true,
      );

      return ShelfRecord(
        comic: summary,
        lastChapterId: manifest.chapters.first.id,
        lastChapterTitle: manifest.chapters.first.title,
        lastChapterIndex: 0,
        lastPageIndex: 0,
        totalPages: manifest.chapters.length,
        updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        localArchivePath: novelDir.path,
      );
    } catch (e) {
      if (await novelDir.exists()) {
        await novelDir.delete(recursive: true);
      }
      rethrow;
    }
  }

  Future<NovelManifest?> loadManifest(String novelDirPath) async {
    final f = File(p.join(novelDirPath, 'manifest.json'));
    if (!await f.exists()) return null;
    try {
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is Map) {
        return NovelManifest.fromJson(Map<String, dynamic>.from(decoded));
      }
    } catch (_) {}
    return null;
  }

  Future<List<NovelBlock>> loadChapterBlocks(
    String novelDirPath,
    NovelChapterMeta chapter,
  ) async {
    final f = File(p.join(novelDirPath, 'chapters', chapter.fileName));
    if (!await f.exists()) return const [];
    try {
      final decoded = jsonDecode(await f.readAsString());
      if (decoded is List) {
        return decoded
            .whereType<Map>()
            .map((e) => NovelBlock.fromJson(Map<String, dynamic>.from(e)))
            .toList();
      }
    } catch (_) {}
    return const [];
  }

  Future<List<NovelSearchResult>> searchInNovel(
    String novelDirPath,
    NovelManifest manifest,
    String query, {
    int maxHits = 120,
  }) async {
    final q = query.trim().toLowerCase();
    if (q.isEmpty) return const [];
    final hits = <NovelSearchResult>[];

    for (var ci = 0; ci < manifest.chapters.length; ci++) {
      final ch = manifest.chapters[ci];
      final blocks = await loadChapterBlocks(novelDirPath, ch);
      for (var bi = 0; bi < blocks.length; bi++) {
        final b = blocks[bi];
        if (b.isImage) continue;
        final lower = b.text.toLowerCase();
        final pos = lower.indexOf(q);
        if (pos >= 0) {
          final start = (pos - 18).clamp(0, b.text.length);
          final end = (pos + q.length + 34).clamp(0, b.text.length);
          final prefix = start > 0 ? '…' : '';
          final suffix = end < b.text.length ? '…' : '';
          hits.add(NovelSearchResult(
            chapterIndex: ci,
            chapterTitle: ch.title,
            blockIndex: bi,
            snippet: '$prefix${b.text.substring(start, end)}$suffix',
          ));
          if (hits.length >= maxHits) return hits;
        }
      }
    }
    return hits;
  }

  Future<void> deleteNovel(String novelId) async {
    final root = await _novelsRootDir();
    final dir = Directory(p.join(root.path, novelId));
    if (await dir.exists()) {
      await dir.delete(recursive: true);
    }
  }

  static String _xmlEscape(String s) => s
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');

  static String _imageMimeType(String path) {
    final ext = p.extension(path).toLowerCase();
    return switch (ext) {
      '.png' => 'image/png',
      '.webp' => 'image/webp',
      '.gif' => 'image/gif',
      _ => 'image/jpeg',
    };
  }

  /// Packages any local novel (EPUB / TXT / MD) into a standard `.epub` e-book
  /// complete with metadata, cover image, inline illustrations, and NCX/NAV TOC.
  Future<File> exportNovelAsEpub(String novelDirPath) async {
    final manifest = await loadManifest(novelDirPath);
    if (manifest == null || manifest.chapters.isEmpty) {
      throw Exception('找不到小说元数据或章节内容');
    }

    final archive = Archive();
    void addBytes(String name, List<int> data, {bool compress = true}) {
      final f = compress
          ? ArchiveFile(name, data.length, data)
          : ArchiveFile.noCompress(name, data.length, data);
      archive.addFile(f);
    }

    void addText(String name, String text, {bool compress = true}) {
      addBytes(name, utf8.encode(text), compress: compress);
    }

    // 1. Uncompressed mimetype (EPUB spec requires first entry, stored)
    addText('mimetype', 'application/epub+zip', compress: false);

    // 2. META-INF/container.xml
    addText(
      'META-INF/container.xml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles>
    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
  </rootfiles>
</container>''',
    );

    // 3. Collect cover & inline images + generate chapter XHTMLs
    final imagePathToZipHref = <String, String>{};
    final imageManifestEntries = <String>[];
    String? coverManifestId;
    var imgIdx = 0;

    Future<String?> registerImage(String localPath, {bool isCover = false}) async {
      if (localPath.isEmpty) return null;
      final existing = imagePathToZipHref[localPath];
      if (existing != null) return existing;
      final f = File(localPath);
      if (!await f.exists()) return null;
      final ext = p.extension(localPath).isNotEmpty ? p.extension(localPath) : '.jpg';
      final fileName = isCover ? 'cover$ext' : 'img_${imgIdx++}$ext';
      final href = 'images/$fileName';
      final id = isCover ? 'cover-img' : 'img_$imgIdx';
      addBytes('OEBPS/$href', await f.readAsBytes(), compress: false);
      imagePathToZipHref[localPath] = href;
      final mime = _imageMimeType(localPath);
      final props = isCover ? ' properties="cover-image"' : '';
      imageManifestEntries
          .add('    <item id="$id" href="$href" media-type="$mime"$props/>');
      if (isCover) coverManifestId = id;
      return href;
    }

    if (manifest.coverPath.isNotEmpty) {
      await registerImage(manifest.coverPath, isCover: true);
    }

    final chapterManifest = <String>[];
    final spineRefs = <String>[];
    final navItems = <String>[];
    final ncxPoints = <String>[];

    for (var i = 0; i < manifest.chapters.length; i++) {
      final ch = manifest.chapters[i];
      final blocks = await loadChapterBlocks(novelDirPath, ch);
      final chId = 'ch_${i.toString().padLeft(4, '0')}';
      final chHref = 'text/$chId.xhtml';
      final escTitle = _xmlEscape(ch.title);

      final bodyBuf = StringBuffer();
      bodyBuf.writeln('  <h1>$escTitle</h1>');
      for (final b in blocks) {
        if (b.isImage) {
          final href = await registerImage(b.imagePath);
          if (href != null) {
            bodyBuf.writeln('  <p><img src="../$href" alt=""/></p>');
          }
        } else if (b.text.trim().isNotEmpty) {
          bodyBuf.writeln('  <p>${_xmlEscape(b.text)}</p>');
        }
      }

      addText(
        'OEBPS/$chHref',
        '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xml:lang="zh-CN">
<head>
  <meta charset="UTF-8"/>
  <title>$escTitle</title>
</head>
<body>
${bodyBuf.toString()}</body>
</html>''',
      );

      chapterManifest.add(
        '    <item id="$chId" href="$chHref" media-type="application/xhtml+xml"/>',
      );
      spineRefs.add('    <itemref idref="$chId"/>');
      navItems.add('      <li><a href="$chHref">$escTitle</a></li>');
      ncxPoints.add('''    <navPoint id="np_${i + 1}" playOrder="${i + 1}">
      <navLabel><text>$escTitle</text></navLabel>
      <content src="$chHref"/>
    </navPoint>''');
    }

    final escBookTitle = _xmlEscape(manifest.title);
    final escAuthor =
        _xmlEscape(manifest.author.isNotEmpty ? manifest.author : 'RyeYomi');
    final uid = 'urn:ryeyomi:${manifest.id}';

    // 4. OEBPS/nav.xhtml (EPUB 3 TOC)
    addText(
      'OEBPS/nav.xhtml',
      '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE html>
<html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops" xml:lang="zh-CN">
<head><meta charset="UTF-8"/><title>$escBookTitle</title></head>
<body>
  <nav epub:type="toc" id="toc">
    <h1>目录</h1>
    <ol>
${navItems.join('\n')}
    </ol>
  </nav>
</body>
</html>''',
    );

    // 5. OEBPS/toc.ncx (EPUB 2 compatibility)
    addText(
      'OEBPS/toc.ncx',
      '''<?xml version="1.0" encoding="UTF-8"?>
<ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
  <head>
    <meta name="dtb:uid" content="$uid"/>
  </head>
  <docTitle><text>$escBookTitle</text></docTitle>
  <navMap>
${ncxPoints.join('\n')}
  </navMap>
</ncx>''',
    );

    // 6. OEBPS/content.opf
    final coverMeta = coverManifestId != null
        ? '    <meta name="cover" content="$coverManifestId"/>\n'
        : '';
    addText(
      'OEBPS/content.opf',
      '''<?xml version="1.0" encoding="UTF-8"?>
<package xmlns="http://www.idpf.org/2007/opf" version="3.0" unique-identifier="BookId">
  <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">
    <dc:identifier id="BookId">$uid</dc:identifier>
    <dc:title>$escBookTitle</dc:title>
    <dc:creator>$escAuthor</dc:creator>
    <dc:language>zh-CN</dc:language>
    <meta property="dcterms:modified">${DateTime.now().toUtc().toIso8601String().split('.').first}Z</meta>
$coverMeta  </metadata>
  <manifest>
    <item id="nav" href="nav.xhtml" media-type="application/xhtml+xml" properties="nav"/>
    <item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>
${imageManifestEntries.join('\n')}
${chapterManifest.join('\n')}
  </manifest>
  <spine toc="ncx">
${spineRefs.join('\n')}
  </spine>
</package>''',
    );

    final encoded = ZipEncoder().encode(archive);
    final tmpDir = await getTemporaryDirectory();
    final safeName = manifest.title
        .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
        .trim();
    final outFile = File(
      p.join(
        tmpDir.path,
        '${safeName.isEmpty ? 'novel' : safeName}_${DateTime.now().millisecondsSinceEpoch}.epub',
      ),
    );
    await outFile.writeAsBytes(encoded, flush: true);
    return outFile;
  }

  /// Exports all chapters of a local novel into a temporary UTF-8 `.txt` file.
  Future<File> exportNovelAsTxt(String novelDirPath) async {
    final manifest = await loadManifest(novelDirPath);
    if (manifest == null || manifest.chapters.isEmpty) {
      throw Exception('找不到小说元数据或章节内容');
    }
    final buf = StringBuffer();
    buf.writeln(manifest.title);
    if (manifest.author.isNotEmpty) {
      buf.writeln('作者：${manifest.author}');
    }
    buf.writeln();
    for (final ch in manifest.chapters) {
      buf.writeln(ch.title);
      buf.writeln();
      final blocks = await loadChapterBlocks(novelDirPath, ch);
      for (final b in blocks) {
        if (!b.isImage && b.text.trim().isNotEmpty) {
          buf.writeln(b.text);
        }
      }
      buf.writeln();
    }
    final tmpDir = await getTemporaryDirectory();
    final safeName =
        manifest.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final outFile = File(
      p.join(
        tmpDir.path,
        '${safeName.isEmpty ? 'novel' : safeName}_${DateTime.now().millisecondsSinceEpoch}.txt',
      ),
    );
    await outFile.writeAsString(buf.toString(), flush: true);
    return outFile;
  }

  /// Exports all chapters of a local novel into a clean UTF-8 `.md` (Markdown) file.
  Future<File> exportNovelAsMarkdown(String novelDirPath) async {
    final manifest = await loadManifest(novelDirPath);
    if (manifest == null || manifest.chapters.isEmpty) {
      throw Exception('找不到小说元数据或章节内容');
    }
    final buf = StringBuffer();
    buf.writeln('# ${manifest.title}');
    if (manifest.author.isNotEmpty) {
      buf.writeln('\n> 作者：${manifest.author}');
    }
    buf.writeln();
    for (final ch in manifest.chapters) {
      buf.writeln('## ${ch.title}');
      buf.writeln();
      final blocks = await loadChapterBlocks(novelDirPath, ch);
      for (final b in blocks) {
        if (!b.isImage && b.text.trim().isNotEmpty) {
          buf.writeln(b.text);
          buf.writeln();
        }
      }
    }
    final tmpDir = await getTemporaryDirectory();
    final safeName =
        manifest.title.replaceAll(RegExp(r'[\\/:*?"<>|]'), '_').trim();
    final outFile = File(
      p.join(
        tmpDir.path,
        '${safeName.isEmpty ? 'novel' : safeName}_${DateTime.now().millisecondsSinceEpoch}.md',
      ),
    );
    await outFile.writeAsString(buf.toString(), flush: true);
    return outFile;
  }

  static String _decodeTextBytes(Uint8List bytes) {
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      return utf8.decode(bytes.sublist(3), allowMalformed: true);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add(bytes[i] | (bytes[i + 1] << 8));
      }
      return String.fromCharCodes(units);
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      final units = <int>[];
      for (var i = 2; i + 1 < bytes.length; i += 2) {
        units.add((bytes[i] << 8) | bytes[i + 1]);
      }
      return String.fromCharCodes(units);
    }
    try {
      return utf8.decode(bytes, allowMalformed: false);
    } on FormatException {
      return const GbkCodec(allowInvalid: true).decode(bytes);
    }
  }

  Future<NovelManifest> _parseTxt({
    required String id,
    required String defaultTitle,
    required Uint8List bytes,
    required Directory chaptersDir,
  }) async {
    final text = _decodeTextBytes(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = text.split('\n');
    final headingRe = RegExp(
      r'^\s*(第[零〇一二三四五六七八九十百千万两0-9]{1,8}[章卷回节部集话篇].*|Chapter\s+[0-9]+.*|Volume\s+[0-9]+.*|序章.*|楔子.*|引子.*|前言.*|尾声.*|终章.*|后记.*|番外.*|外传.*)$',
      caseSensitive: false,
    );

    final rawChapters = <(String title, List<NovelBlock> blocks)>[];
    var currentTitle = '正文';
    var currentBlocks = <NovelBlock>[];
    var totalChars = 0;

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.length <= 42 && headingRe.hasMatch(trimmed)) {
        if (currentBlocks.isNotEmpty) {
          rawChapters.add((currentTitle, currentBlocks));
        }
        currentTitle = trimmed;
        currentBlocks = [];
      } else {
        currentBlocks.add(NovelBlock.text(trimmed));
        totalChars += trimmed.length;
      }
    }
    if (currentBlocks.isNotEmpty) {
      rawChapters.add((currentTitle, currentBlocks));
    }

    // Fallback: if no headings matched and book is long, chunk into ~4500-char sections
    final finalChapters = <(String, List<NovelBlock>)>[];
    if (rawChapters.length == 1 && totalChars > 6000) {
      final allBlocks = rawChapters.first.$2;
      var buf = <NovelBlock>[];
      var chars = 0;
      var sec = 1;
      for (final b in allBlocks) {
        buf.add(b);
        chars += b.text.length;
        if (chars >= 4500) {
          finalChapters.add(('第 $sec 节', buf));
          buf = [];
          chars = 0;
          sec++;
        }
      }
      if (buf.isNotEmpty) {
        finalChapters.add(('第 $sec 节', buf));
      }
    } else {
      finalChapters.addAll(rawChapters);
    }

    final metas = await _writeChapters(finalChapters, chaptersDir);
    return NovelManifest(
      id: id,
      title: defaultTitle,
      author: '',
      format: 'txt',
      coverPath: '',
      chapters: metas,
      charCount: totalChars,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<NovelManifest> _parseMarkdown({
    required String id,
    required String defaultTitle,
    required Uint8List bytes,
    required Directory chaptersDir,
  }) async {
    final text = _decodeTextBytes(bytes).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = text.split('\n');
    final rawChapters = <(String, List<NovelBlock>)>[];
    var currentTitle = defaultTitle;
    var currentBlocks = <NovelBlock>[];
    var totalChars = 0;

    String cleanMd(String s) {
      return s
          .replaceAll(RegExp(r'!\[[^\]]*\]\([^)]*\)'), '')
          .replaceAllMapped(RegExp(r'\[([^\]]+)\]\([^)]*\)'), (m) => m.group(1)!)
          .replaceAll(RegExp(r'^[>\s\-*+]+\s+'), '')
          .replaceAll(RegExp(r'(\*\*|__|~~|`)'), '')
          .trim();
    }

    for (final line in lines) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || RegExp(r'^[-*_]{3,}$').hasMatch(trimmed)) continue;
      final hMatch = RegExp(r'^#{1,3}\s+(.+)$').firstMatch(trimmed);
      if (hMatch != null) {
        if (currentBlocks.isNotEmpty) {
          rawChapters.add((currentTitle, currentBlocks));
        }
        currentTitle = cleanMd(hMatch.group(1)!);
        currentBlocks = [];
      } else {
        final cleaned = cleanMd(trimmed);
        if (cleaned.isNotEmpty) {
          currentBlocks.add(NovelBlock.text(cleaned));
          totalChars += cleaned.length;
        }
      }
    }
    if (currentBlocks.isNotEmpty) {
      rawChapters.add((currentTitle, currentBlocks));
    }

    final metas = await _writeChapters(rawChapters, chaptersDir);
    return NovelManifest(
      id: id,
      title: defaultTitle,
      author: '',
      format: 'md',
      coverPath: '',
      chapters: metas,
      charCount: totalChars,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<NovelManifest> _parseEpub({
    required String id,
    required String defaultTitle,
    required Uint8List bytes,
    required Directory novelDir,
    required Directory chaptersDir,
  }) async {
    final archive = ZipDecoder().decodeBytes(bytes);
    final fileMap = <String, ArchiveFile>{};
    for (final f in archive) {
      if (f.isFile) {
        fileMap[f.name.replaceAll('\\', '/')] = f;
      }
    }

    // 1. Locate OPF path
    String? opfPath;
    final container = fileMap['META-INF/container.xml'];
    if (container != null) {
      final xml = utf8.decode(container.content as List<int>, allowMalformed: true);
      final m = RegExp(r'full-path="([^"]+)"').firstMatch(xml);
      if (m != null) opfPath = m.group(1);
    }
    opfPath ??= fileMap.keys.firstWhere(
      (k) => k.toLowerCase().endsWith('.opf'),
      orElse: () => '',
    );
    if (opfPath.isEmpty || !fileMap.containsKey(opfPath)) {
      throw Exception('EPUB 结构无效（缺少 OPF 文件）');
    }

    final opfDir = p.posix.dirname(opfPath);
    String resolveRel(String baseDir, String href) {
      final cleanHref = Uri.decodeFull(href.split('#').first);
      if (baseDir == '.' || baseDir.isEmpty) {
        return p.posix.normalize(cleanHref);
      }
      return p.posix.normalize(p.posix.join(baseDir, cleanHref));
    }

    final opfXml =
        utf8.decode(fileMap[opfPath]!.content as List<int>, allowMalformed: true);
    final opfDoc = html_parser.parse(opfXml);

    String title = opfDoc
            .querySelector('dc\\:title, title')
            ?.text
            .trim() ??
        '';
    if (title.isEmpty) title = defaultTitle;
    final author =
        opfDoc.querySelector('dc\\:creator, creator')?.text.trim() ?? '';

    // 2. Parse manifest
    final manifestItems = <String, ({String href, String mediaType, String props})>{};
    String? coverId;
    String? ncxHref;
    String? navHref;

    for (final meta in opfDoc.querySelectorAll('meta')) {
      if (meta.attributes['name'] == 'cover' &&
          (meta.attributes['content'] ?? '').isNotEmpty) {
        coverId = meta.attributes['content'];
      }
    }

    for (final item in opfDoc.querySelectorAll('manifest item')) {
      final itemId = item.attributes['id'] ?? '';
      final href = item.attributes['href'] ?? '';
      final mediaType = item.attributes['media-type'] ?? '';
      final props = item.attributes['properties'] ?? '';
      if (itemId.isEmpty || href.isEmpty) continue;
      manifestItems[itemId] = (href: href, mediaType: mediaType, props: props);
      if (props.contains('cover-image')) {
        coverId = itemId;
      }
      if (mediaType.contains('dtbncx') || href.toLowerCase().endsWith('.ncx')) {
        ncxHref = href;
      }
      if (props.contains('nav')) {
        navHref = href;
      }
    }

    // Fallback cover search
    coverId ??= manifestItems.entries
        .where((e) =>
            e.value.mediaType.startsWith('image/') &&
            (e.key.toLowerCase().contains('cover') ||
                e.value.href.toLowerCase().contains('cover')))
        .map((e) => e.key)
        .firstOrNull;

    // 3. Extract images & cover to disk
    final imagesDir = Directory(p.join(novelDir.path, 'images'));
    final extractedImages = <String, String>{};
    var imgCounter = 0;
    String coverLocalPath = '';

    for (final entry in manifestItems.entries) {
      if (!entry.value.mediaType.startsWith('image/')) continue;
      final zipPath = resolveRel(opfDir, entry.value.href);
      final af = fileMap[zipPath];
      if (af == null) continue;
      if (!await imagesDir.exists()) {
        await imagesDir.create(recursive: true);
      }
      final ext = p.extension(zipPath).isNotEmpty ? p.extension(zipPath) : '.jpg';
      final outPath = p.join(imagesDir.path, 'img_${imgCounter++}$ext');
      await File(outPath).writeAsBytes(af.content as List<int>, flush: true);
      extractedImages[zipPath] = outPath;
      if (entry.key == coverId) {
        coverLocalPath = outPath;
      }
    }

    // 4. Parse TOC titles (NCX / EPUB3 nav)
    final hrefTitles = <String, String>{};
    if (ncxHref != null) {
      final ncxPath = resolveRel(opfDir, ncxHref);
      final ncxAf = fileMap[ncxPath];
      if (ncxAf != null) {
        final ncxDir = p.posix.dirname(ncxPath);
        final ncxDoc = html_parser.parse(
          utf8.decode(ncxAf.content as List<int>, allowMalformed: true),
        );
        for (final np in ncxDoc.querySelectorAll('navpoint')) {
          final label = np.querySelector('navlabel text')?.text.trim() ?? '';
          final src = np.querySelector('content')?.attributes['src'] ?? '';
          if (label.isNotEmpty && src.isNotEmpty) {
            final resolved = resolveRel(ncxDir, src);
            hrefTitles.putIfAbsent(resolved, () => label);
          }
        }
      }
    }
    if (navHref != null) {
      final navPath = resolveRel(opfDir, navHref);
      final navAf = fileMap[navPath];
      if (navAf != null) {
        final navDir = p.posix.dirname(navPath);
        final navDoc = html_parser.parse(
          utf8.decode(navAf.content as List<int>, allowMalformed: true),
        );
        for (final a in navDoc.querySelectorAll('nav a[href]')) {
          final label = a.text.trim();
          final src = a.attributes['href'] ?? '';
          if (label.isNotEmpty && src.isNotEmpty) {
            final resolved = resolveRel(navDir, src);
            hrefTitles.putIfAbsent(resolved, () => label);
          }
        }
      }
    }

    // 5. Walk spine & extract paragraphs + inline images
    final rawChapters = <(String, List<NovelBlock>)>[];
    var totalChars = 0;
    var chapterSeq = 1;

    for (final itemRef in opfDoc.querySelectorAll('spine itemref')) {
      final idref = itemRef.attributes['idref'] ?? '';
      final item = manifestItems[idref];
      if (item == null) continue;
      final zipPath = resolveRel(opfDir, item.href);
      final af = fileMap[zipPath];
      if (af == null) continue;

      final chapterDir = p.posix.dirname(zipPath);
      final htmlText =
          utf8.decode(af.content as List<int>, allowMalformed: true);
      final doc = html_parser.parse(htmlText);

      final blocks = <NovelBlock>[];
      void walk(dom.Node node) {
        if (node is dom.Element) {
          final tag = node.localName?.toLowerCase() ?? '';
          if (tag == 'script' || tag == 'style' || tag == 'head') return;
          if (tag == 'img' || tag == 'image') {
            final src = node.attributes['src'] ??
                node.attributes['xlink:href'] ??
                node.attributes['href'] ??
                '';
            if (src.isNotEmpty) {
              final imgZip = resolveRel(chapterDir, src);
              final localImg = extractedImages[imgZip];
              if (localImg != null && localImg.isNotEmpty) {
                blocks.add(NovelBlock.image(localImg));
              }
            }
            return;
          }
          if (tag == 'p' ||
              tag == 'h1' ||
              tag == 'h2' ||
              tag == 'h3' ||
              tag == 'h4' ||
              tag == 'li' ||
              tag == 'blockquote') {
            // Check for embedded images inside this block first
            final imgs = node.querySelectorAll('img, image');
            for (final img in imgs) {
              walk(img);
            }
            final t = node.text.replaceAll(RegExp(r'\s+'), ' ').trim();
            if (t.isNotEmpty) {
              blocks.add(NovelBlock.text(t));
              totalChars += t.length;
            }
            return;
          }
          for (final child in node.nodes) {
            walk(child);
          }
        }
      }

      final body = doc.body ?? doc.documentElement;
      if (body != null) {
        walk(body);
      }

      if (blocks.isEmpty) continue;
      var chTitle = hrefTitles[zipPath] ??
          doc.querySelector('h1, h2, h3, title')?.text.trim() ??
          '';
      if (chTitle.isEmpty || chTitle.length > 48) {
        chTitle = '第 $chapterSeq 章';
      }
      chapterSeq++;
      rawChapters.add((chTitle, blocks));
    }

    final metas = await _writeChapters(rawChapters, chaptersDir);
    return NovelManifest(
      id: id,
      title: title,
      author: author,
      format: 'epub',
      coverPath: coverLocalPath,
      chapters: metas,
      charCount: totalChars,
      createdAtMs: DateTime.now().millisecondsSinceEpoch,
    );
  }

  Future<List<NovelChapterMeta>> _writeChapters(
    List<(String, List<NovelBlock>)> chapters,
    Directory chaptersDir,
  ) async {
    final metas = <NovelChapterMeta>[];
    for (var i = 0; i < chapters.length; i++) {
      final fileName = 'ch_${i.toString().padLeft(4, '0')}.json';
      final f = File(p.join(chaptersDir.path, fileName));
      await f.writeAsString(
        jsonEncode(chapters[i].$2.map((b) => b.toJson()).toList()),
        flush: true,
      );
      metas.add(NovelChapterMeta(
        id: 'ch_$i',
        title: chapters[i].$1,
        fileName: fileName,
      ));
    }
    return metas;
  }
}
