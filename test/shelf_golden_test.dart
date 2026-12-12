import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:wenku_comic/engine/comic_models.dart';
import 'package:wenku_comic/engine/comic_source_manager.dart';
import 'package:wenku_comic/theme/archive_theme.dart';
import 'package:wenku_comic/widgets/archive_comic_shelf.dart';

void main() {
  test('SemVer comparison matches Venera rules', () {
    expect(ComicSourceManager.compareSemVer('1.2.3', '1.2.2'), isTrue);
    expect(ComicSourceManager.compareSemVer('1.7.2', '1.6.6'), isTrue);
    expect(ComicSourceManager.compareSemVer('1.2.2', '1.2.2'), isFalse);
    expect(ComicSourceManager.compareSemVer('1.2.1', '1.2.2'), isFalse);
    expect(ComicSourceManager.compareSemVer('2.0.0', '1.9.9'), isTrue);
    expect(ComicSourceManager.compareSemVer('1.0.0-hotfix', '1.0.0'), isTrue);
  });

  testWidgets('ArchiveComicShelf renders exact Wenku8 3D projection', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(780, 1200);
    tester.view.devicePixelRatio = 2.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final comics = List.generate(
      10,
      (i) => ComicSummary(
        id: 'demo_${i + 1}',
        sourceKey: 'demo',
        title: [
          '迷宫饭 · 地下城食谱录',
          '葬送的芙莉莲',
          '宝石之国',
          '魔女帽子工坊',
          '蓝色时期',
          '虫师 · 归档典藏版',
          '横滨购物纪行',
          '少女终末旅行',
          '来自深渊',
          '三月的狮子',
        ][i],
        cover: 'demo://${i + 1}',
        subtitle: '示例作者 · 连载中',
      ),
    );

    await tester.pumpWidget(
      MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: buildArchiveTheme(Brightness.light),
        home: Scaffold(
          body: ArchiveBlueprintBackground(
            child: SafeArea(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Padding(
                    padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                    child: ArchiveSectionHeader(
                      title: '发现',
                      code: 'COLLECTION / REGION',
                    ),
                  ),
                  ArchiveComicShelf(
                    comics: comics,
                    onOpen: (_) {},
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('01 / 10'), findsOneWidget);
    expect(find.text('迷宫饭 · 地下城食谱录'), findsOneWidget);

    await expectLater(
      find.byType(Scaffold),
      matchesGoldenFile('goldens/archive_comic_shelf.png'),
    );
  });
}
