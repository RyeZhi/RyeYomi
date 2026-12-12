import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:wenku_comic/engine/comic_models.dart';
import 'package:wenku_comic/engine/download_manager.dart';

void main() {
  test('4 Chinese-ID chapters concurrent download, delete, and restart reload',
      () async {
    final tmpDir = await Directory.systemTemp.createTemp('ryeyomi_dl_test_');
    addTearDown(() async {
      DownloadManager.instance.resetForTest();
      DownloadManager.instance.debugImagesFetcher = null;
      DownloadManager.instance.debugImageDownloader = null;
      if (tmpDir.existsSync()) {
        await tmpDir.delete(recursive: true);
      }
    });

    final dm = DownloadManager.instance;
    dm.resetForTest();
    await dm.init(overrideRootDir: tmpDir.path);

    dm.debugImagesFetcher = (sourceKey, comicId, epId) async {
      await Future<void>.delayed(const Duration(milliseconds: 15));
      return ['img://$epId/1', 'img://$epId/2', 'img://$epId/3'];
    };
    dm.debugImageDownloader = (sourceKey, comicId, epId, url) async {
      await Future<void>.delayed(const Duration(milliseconds: 10));
      return Uint8List.fromList(utf8.encode(url));
    };

    const comic = ComicSummary(
      id: 'comic_中文测试',
      sourceKey: 'demo_source',
      title: '测试漫画',
      cover: '',
    );
    const chapters = [
      ComicChapter(id: '第一话', title: '第一话'),
      ComicChapter(id: '第二话', title: '第二话'),
      ComicChapter(id: '第三话', title: '第三话'),
      ComicChapter(id: '第四话', title: '第四话'),
    ];

    // Simulate overlapping concurrent download triggers (exact user repro!)
    final f1 = dm.downloadChapters(comic: comic, chapters: chapters.sublist(0, 2));
    await Future<void>.delayed(const Duration(milliseconds: 12));
    final f2 = dm.downloadChapters(comic: comic, chapters: chapters);

    final r1 = await f1;
    final r2 = await f2;
    expect(r1.failed, isEmpty);
    expect(r2.failed, isEmpty);
    expect(r1.ok + r2.ok, 4);
    expect(dm.downloadedChapterCount(comic.sourceKey, comic.id), 4);

    // Every single chapter must have its own intact 3 pages on disk
    for (final ch in chapters) {
      expect(dm.isChapterDownloaded(comic.sourceKey, comic.id, ch.id), isTrue);
      final pages = dm.getLocalChapterPages(comic.sourceKey, comic.id, ch.id);
      expect(pages, isNotNull);
      expect(pages!.length, 3);
      final firstBytes = await File(pages.first).readAsBytes();
      expect(utf8.decode(firstBytes), 'img://${ch.id}/1');
    }

    // Simulate app restart and reload from disk
    dm.resetForTest();
    await dm.init(overrideRootDir: tmpDir.path);
    expect(dm.downloadedChapterCount(comic.sourceKey, comic.id), 4);
    for (final ch in chapters) {
      final pages = dm.getLocalChapterPages(comic.sourceKey, comic.id, ch.id);
      expect(pages?.length, 3);
    }

    // Delete 1 chapter and verify count == 3 both now and after another restart
    await dm.deleteChapter(comic.sourceKey, comic.id, '第二话');
    expect(dm.downloadedChapterCount(comic.sourceKey, comic.id), 3);
    expect(dm.isChapterDownloaded(comic.sourceKey, comic.id, '第二话'), isFalse);

    dm.resetForTest();
    await dm.init(overrideRootDir: tmpDir.path);
    expect(dm.downloadedChapterCount(comic.sourceKey, comic.id), 3);
    expect(dm.isChapterDownloaded(comic.sourceKey, comic.id, '第一话'), isTrue);
    expect(dm.isChapterDownloaded(comic.sourceKey, comic.id, '第二话'), isFalse);
    expect(dm.isChapterDownloaded(comic.sourceKey, comic.id, '第三话'), isTrue);
    expect(dm.isChapterDownloaded(comic.sourceKey, comic.id, '第四话'), isTrue);
  });
}
