import 'package:flutter/material.dart';

import '../engine/comic_source_manager.dart';
import '../engine/library_store.dart';
import '../engine/update_checker.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import 'my_subpages.dart';

/// Pixel-faithful Wenku8 "我的" page matching screenshot #5:
/// `我的` / `04 / PERSONAL ARCHIVE` -> Top Source Hub Card (raw icon, no gray box)
/// -> `统计` / `书签` / `设置` / `关于` clean bordered panels.
class MyPage extends StatelessWidget {
  const MyPage({super.key, required this.store});

  final LibraryStore store;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: Listenable.merge([store, ComicSourceManager.instance]),
      builder: (context, _) {
        final sources = ComicSourceManager.instance.sources;
        final historyCount = store.historyRecords.length;
        final bookmarkCount = store.bookmarks.length;

        return SafeArea(
          bottom: false,
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 116),
            children: [
              const ArchiveMasthead(
                title: '我的',
                code: 'PERSONAL ARCHIVE',
              ),
              const SizedBox(height: 18),
              // Top Hero Panel matching screenshot #5
              ContentPanel(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 22,
                ),
                onTap: () => Navigator.of(context).push(
                  archiveRoute(const ComicSourcesSubPage()),
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 44,
                      child: Center(
                        child: ArchiveIcon.symbol(
                          ArchiveSymbol.profile,
                          size: 34,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                    const SizedBox(width: 18),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '漫画源引擎',
                            style: ArchiveDesign.headingStyle(
                              context,
                              size: 20,
                              weight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            sources.isEmpty
                                ? '尚未安装漫画源\n点击导入社区 .js 漫画源脚本'
                                : '已加载 ${sources.length} 个漫画源\n点击管理源或从仓库订阅更新',
                            style: TextStyle(
                              fontSize: 12.5,
                              height: 1.55,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    ArchiveIcon.symbol(
                      ArchiveSymbol.forward,
                      size: 13,
                      color: scheme.onSurfaceVariant,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              FeatureEntry(
                title: '统计',
                subtitle: '阅读记录、藏书与书签',
                symbol: ArchiveSymbol.grid,
                onTap: () => Navigator.of(context).push(
                  archiveRoute(StatisticsSubPage(store: store)),
                ),
              ),
              const SizedBox(height: 14),
              FeatureEntry(
                title: '书签与记录',
                subtitle: (historyCount == 0 && bookmarkCount == 0)
                    ? '手动书签与全部阅读历史'
                    : '$bookmarkCount 个书签 · $historyCount 条阅读记录',
                symbol: ArchiveSymbol.bookmark,
                onTap: () => Navigator.of(context).push(
                  archiveRoute(BookmarksSubPage(store: store)),
                ),
              ),
              const SizedBox(height: 14),
              FeatureEntry(
                title: '设置',
                subtitle: '阅读、外观、性能与本地数据',
                symbol: ArchiveSymbol.settings,
                onTap: () => Navigator.of(context).push(
                  archiveRoute(SystemSettingsSubPage(store: store)),
                ),
              ),
              const SizedBox(height: 14),
              FeatureEntry(
                title: '关于',
                subtitle: '版本 $kAppVersion',
                symbol: ArchiveSymbol.info,
                onTap: () => Navigator.of(context).push(
                  archiveRoute(AboutSubPage(store: store)),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}
