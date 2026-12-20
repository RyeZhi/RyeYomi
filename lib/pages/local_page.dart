import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';

import '../engine/comic_models.dart';
import '../engine/download_manager.dart';
import '../engine/library_store.dart';
import '../engine/local_comic_manager.dart';
import '../engine/local_novel_manager.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import '../widgets/archive_comic_shelf.dart';
import '../widgets/comic_cover_card.dart';
import '../widgets/comic_image.dart';
import '../widgets/comic_list_row.dart';
import 'all_comics_page.dart';
import 'comic_detail_page.dart';
import 'comic_reader_page.dart';
import 'novel_reader_page.dart';

enum _LocalSort {
  recent('最近阅读'),
  title('按书名'),
  pages('按总页数'),
  custom('自定义排序');

  const _LocalSort(this.label);
  final String label;
}

enum _LocalFilter {
  all('全部书籍'),
  imported('本地漫画'),
  novels('本地小说'),
  downloaded('离线下载'),
  reading('正在阅读'),
  unread('尚未开始');

  const _LocalFilter(this.label);
  final String label;
}

class _LocalEntry {
  const _LocalEntry({
    required this.comic,
    required this.subtitle,
    required this.updatedAtMs,
    required this.totalPages,
    required this.lastPageIndex,
    this.importedRecord,
    this.downloadedComic,
  });

  final ComicSummary comic;
  final String subtitle;
  final int updatedAtMs;
  final int totalPages;
  final int lastPageIndex;
  final ShelfRecord? importedRecord;
  final DownloadedComic? downloadedComic;

  bool get isDownloaded => downloadedComic != null;
}

/// Pixel-faithful Wenku8 Local page matching screenshot #4:
/// - `本地` / `03 / LOCAL ARCHIVE` + 2 white circle buttons (导入 + 搜索)
/// - ALWAYS renders `COLLECTION / REGION ▪ 立体书架` + toolbar + 3D shelf/empty text
/// - ALWAYS renders `COLLECTION / REGION ▪ 本地书籍` + toolbar + editorial list/grid/empty text
class LocalPage extends StatefulWidget {
  const LocalPage({super.key, required this.store});

  final LibraryStore store;

  @override
  State<LocalPage> createState() => LocalPageState();
}

class LocalPageState extends State<LocalPage> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  _LocalFilter _filter = _LocalFilter.all;
  bool _gridLayout = false;
  bool _searchOpen = false;
  bool _importing = false;
  String _importStatus = '';

  _LocalSort get _sort => _LocalSort.values.firstWhere(
        (s) => s.name == widget.store.localSortMode,
        orElse: () => _LocalSort.recent,
      );

  bool handleBackPress() {
    if (!_searchOpen) return false;
    exitSearchIfActive();
    return true;
  }

  void exitSearchIfActive() {
    if (!_searchOpen) return;
    _searchFocus.unfocus();
    _searchCtrl.clear();
    setState(() => _searchOpen = false);
  }

  @override
  void initState() {
    super.initState();
    widget.store.addListener(_onDownloadsChanged);
    DownloadManager.instance.addListener(_onDownloadsChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onDownloadsChanged);
    DownloadManager.instance.removeListener(_onDownloadsChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onDownloadsChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _importFiles({bool multiple = true}) async {
    WenkuHaptics.tap();
    const group = XTypeGroup(
      label: '漫画与小说 (CBZ / ZIP / EPUB / TXT / MD)',
      extensions: ['cbz', 'zip', 'epub', 'txt', 'md'],
    );
    final List<XFile> picked = multiple
        ? await openFiles(acceptedTypeGroups: const [group])
        : [?await openFile(acceptedTypeGroups: const [group])];
    if (picked.isEmpty) return;

    setState(() {
      _importing = true;
      _importStatus = '正在解析 0 / ${picked.length}';
    });

    int okCount = 0;
    String? lastError;
    for (var i = 0; i < picked.length; i++) {
      final file = picked[i];
      if (mounted) {
        setState(() => _importStatus = '正在解析 ${i + 1} / ${picked.length}');
      }
      try {
        final ShelfRecord rec =
            LocalNovelManager.isSupportedNovelExtension(file.name) ||
                    LocalNovelManager.isSupportedNovelExtension(file.path)
                ? await LocalNovelManager.instance.importNovelFile(file.path)
                : await LocalComicManager.instance
                    .importArchiveFile(file.path, file.name);
        await widget.store.addOrUpdateShelf(rec);
        okCount++;
      } catch (e) {
        lastError = e.toString();
      }
    }

    if (!mounted) return;
    setState(() {
      _importing = false;
      _importStatus = '';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          okCount > 0
              ? '已成功导入 $okCount 本本地书籍'
              : '导入失败：${lastError ?? "未知错误"}',
        ),
      ),
    );
  }

  void _openEntry(_LocalEntry entry) {
    if (entry.downloadedComic != null) {
      final dc = entry.downloadedComic!;
      Navigator.of(context).push(
        archiveRoute(
          ComicDetailPage(
            store: widget.store,
            summary: dc.toOfflineSummary(),
            heroPrefix: 'local_dl',
          ),
        ),
      );
      return;
    }
    if (entry.importedRecord != null) {
      final rec = entry.importedRecord!;
      if (rec.comic.isNovel) {
        Navigator.of(context).push(
          bookOpenRoute(
            paperColor: Theme.of(context).scaffoldBackgroundColor,
            cover: ComicImage(
              sourceKey: rec.comic.sourceKey,
              urlOrPath: rec.comic.cover,
              comicId: rec.comic.id,
              isLocal: rec.comic.cover.startsWith('/'),
              isThumbnail: true,
            ),
            page: NovelReaderPage(
              store: widget.store,
              summary: rec.comic,
              novelDirPath: rec.localArchivePath,
              initialChapterIndex: rec.lastChapterIndex,
              initialBlockIndex: rec.lastPageIndex,
            ),
          ),
        );
      } else {
        _openLocalComic(rec);
      }
    }
  }

  void _confirmDeleteEntry(_LocalEntry entry) {
    if (entry.downloadedComic != null) {
      final dc = entry.downloadedComic!;
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          scrollable: true,
          title: const Text('删除离线下载'),
          content: Text(
            '确定删除「${dc.comic.title}」的 ${dc.chapters.length} 话离线缓存吗？',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('取消'),
            ),
            FilledButton(
              onPressed: () {
                Navigator.pop(ctx);
                DownloadManager.instance
                    .deleteComic(dc.comic.sourceKey, dc.comic.id);
              },
              child: const Text('删除'),
            ),
          ],
        ),
      );
      return;
    }
    if (entry.importedRecord != null) {
      _confirmDelete(entry.importedRecord!);
    }
  }
  void _openLocalComic(ShelfRecord rec) {
    Navigator.of(context).push(
      bookOpenRoute(
        paperColor: Theme.of(context).scaffoldBackgroundColor,
        cover: ComicImage(
          sourceKey: rec.comic.sourceKey,
          urlOrPath: rec.comic.cover,
          comicId: rec.comic.id,
          isLocal: true,
          isThumbnail: true,
        ),
        page: ComicReaderPage(
          store: widget.store,
          comic: rec.comic,
          chapters: const [ComicChapter(id: 'local_full', title: '全一卷')],
          initialChapterIndex: 0,
          initialPageIndex: rec.lastPageIndex,
          localPagesDir: rec.localArchivePath,
        ),
      ),
    );
  }

  void _confirmDelete(ShelfRecord rec) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('删除本地漫画'),
        content: Text('确定删除「${rec.comic.title}」吗？已解压的图片缓存也会一并清理。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.store.toggleFavorite(rec.comic);
            },
            child: const Text('删除'),
          ),
        ],
      ),
    );
  }

  void _openFilterSortSheet() {
    WenkuHaptics.tap();
    var draftFilter = _filter;
    var draftSort = _sort;
    var draftShowShelf3d = widget.store.showLocalShelf3d;
    showArchiveSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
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
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 16),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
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
                        const SizedBox(height: 14),
                        Text(
                          'LOCAL / FILTER & SORT',
                          style: ArchiveDesign.codeStyle(ctx),
                        ),
                        const SizedBox(height: 5),
                        Text(
                          '筛选与排序',
                          style: ArchiveDesign.headingStyle(ctx, size: 19),
                        ),
                        const SizedBox(height: 18),
                        Text(
                          '筛选范围',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final f in _LocalFilter.values)
                              ArchiveFilterChip(
                                label: f.label,
                                selected: draftFilter == f,
                                onTap: () =>
                                    setSheetState(() => draftFilter = f),
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        Text(
                          '排序方式',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w600,
                            letterSpacing: 0.4,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final s in _LocalSort.values)
                              ArchiveFilterChip(
                                label: s.label,
                                selected: draftSort == s,
                                onTap: () => setSheetState(() => draftSort = s),
                              ),
                          ],
                        ),
                      ],
                    ),
                  ),
                  Divider(height: 1, color: hairline),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                    child: Row(
                      children: [
                        GestureDetector(
                          onTap: () {
                            WenkuHaptics.tap();
                            setSheetState(
                              () => draftShowShelf3d = !draftShowShelf3d,
                            );
                          },
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                height: 24,
                                width: 38,
                                child: FittedBox(
                                  fit: BoxFit.contain,
                                  child: Switch.adaptive(
                                    value: draftShowShelf3d,
                                    onChanged: (v) {
                                      WenkuHaptics.tap();
                                      setSheetState(
                                        () => draftShowShelf3d = v,
                                      );
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                '立体书架',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ],
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          style: TextButton.styleFrom(
                            foregroundColor: scheme.onSurfaceVariant,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                          ),
                          child: const Text('取消', style: TextStyle(fontSize: 13)),
                        ),
                        const SizedBox(width: 6),
                        FilledButton(
                          onPressed: () {
                            WenkuHaptics.tap();
                            Navigator.pop(ctx);
                            widget.store.setShowLocalShelf3d(draftShowShelf3d);
                            widget.store.setLocalSortMode(draftSort.name);
                            setState(() {
                              _filter = draftFilter;
                            });
                          },
                          style: FilledButton.styleFrom(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 20,
                              vertical: 8,
                            ),
                            minimumSize: const Size(0, 36),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(18),
                            ),
                          ),
                          child: const Text(
                            '确定',
                            style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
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

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final query = _searchCtrl.text.trim().toLowerCase();
    final importedAll =
        widget.store.shelfRecords.where((r) => r.comic.isLocal).toList();
    final downloadedAll = DownloadManager.instance.downloadedComics;

    final allEntries = <_LocalEntry>[
      for (final rec in importedAll)
        _LocalEntry(
          comic: rec.comic,
          subtitle: rec.comic.isNovel
              ? (rec.lastChapterTitle.isNotEmpty
                  ? '本地小说 · ${rec.lastChapterTitle}'
                  : rec.comic.subtitle)
              : (rec.totalPages > 0
                  ? '本地漫画 · 第 ${rec.lastPageIndex + 1} / ${rec.totalPages} 页'
                  : '本地漫画'),
          updatedAtMs: rec.updatedAtMs,
          totalPages: rec.totalPages,
          lastPageIndex: rec.lastPageIndex,
          importedRecord: rec,
        ),
      for (final dc in downloadedAll)
        () {
          final hist = widget.store.historyFor(dc.comic.uniqueKey);
          return _LocalEntry(
            comic: dc.toOfflineSummary(),
            subtitle: '离线下载 · 共 ${dc.chapters.length} 话 (${dc.totalPages} 页)',
            updatedAtMs: hist?.updatedAtMs ?? dc.updatedAtMs,
            totalPages: dc.totalPages,
            lastPageIndex: hist?.lastPageIndex ?? 0,
            downloadedComic: dc,
          );
        }(),
    ];

    final filtered = allEntries.where((e) {
      if (query.isNotEmpty && !e.comic.title.toLowerCase().contains(query)) {
        return false;
      }
      return switch (_filter) {
        _LocalFilter.all => true,
        _LocalFilter.imported => !e.isDownloaded && !e.comic.isNovel,
        _LocalFilter.novels => e.comic.isNovel,
        _LocalFilter.downloaded => e.isDownloaded,
        _LocalFilter.reading =>
          e.lastPageIndex > 0 || (e.importedRecord?.lastChapterIndex ?? 0) > 0,
        _LocalFilter.unread =>
          e.lastPageIndex == 0 && (e.importedRecord?.lastChapterIndex ?? 0) == 0,
      };
    }).toList();

    int compareEntries(_LocalEntry a, _LocalEntry b) {
      final pa = widget.store.isLocalPinned(a.comic.uniqueKey);
      final pb = widget.store.isLocalPinned(b.comic.uniqueKey);
      if (pa != pb) return pa ? -1 : 1;
      return switch (_sort) {
        _LocalSort.recent => b.updatedAtMs.compareTo(a.updatedAtMs),
        _LocalSort.title => a.comic.title.compareTo(b.comic.title),
        _LocalSort.pages => b.totalPages.compareTo(a.totalPages),
        _LocalSort.custom => () {
            final customOrder = widget.store.localCustomOrder;
            final ia = customOrder.indexOf(a.comic.uniqueKey);
            final ib = customOrder.indexOf(b.comic.uniqueKey);
            final ra = ia < 0 ? 1 << 20 : ia;
            final rb = ib < 0 ? 1 << 20 : ib;
            if (ra != rb) return ra.compareTo(rb);
            return b.updatedAtMs.compareTo(a.updatedAtMs);
          }(),
      };
    }

    filtered.sort(compareEntries);

    List<AllComicEntry> buildAllLocalEntries() {
      final latestImported =
          widget.store.shelfRecords.where((r) => r.comic.isLocal).toList();
      final latestDownloaded = DownloadManager.instance.downloadedComics;
      final latestAll = <_LocalEntry>[
        for (final rec in latestImported)
          _LocalEntry(
            comic: rec.comic,
            subtitle: rec.totalPages > 0
                ? '本地漫画 · 第 ${rec.lastPageIndex + 1} / ${rec.totalPages} 页'
                : '本地漫画',
            updatedAtMs: rec.updatedAtMs,
            totalPages: rec.totalPages,
            lastPageIndex: rec.lastPageIndex,
            importedRecord: rec,
          ),
        for (final dc in latestDownloaded)
          () {
            final hist = widget.store.historyFor(dc.comic.uniqueKey);
            return _LocalEntry(
              comic: dc.toOfflineSummary(),
              subtitle:
                  '离线下载 · 共 ${dc.chapters.length} 话 (${dc.totalPages} 页)',
              updatedAtMs: hist?.updatedAtMs ?? dc.updatedAtMs,
              totalPages: dc.totalPages,
              lastPageIndex: hist?.lastPageIndex ?? 0,
              downloadedComic: dc,
            );
          }(),
      ];
      final latestFiltered = latestAll.where((e) {
        if (query.isNotEmpty &&
            !e.comic.title.toLowerCase().contains(query)) {
          return false;
        }
        return switch (_filter) {
          _LocalFilter.all => true,
          _LocalFilter.imported => !e.isDownloaded && !e.comic.isNovel,
          _LocalFilter.novels => e.comic.isNovel,
          _LocalFilter.downloaded => e.isDownloaded,
          _LocalFilter.reading =>
            e.lastPageIndex > 0 || (e.importedRecord?.lastChapterIndex ?? 0) > 0,
          _LocalFilter.unread =>
            e.lastPageIndex == 0 && (e.importedRecord?.lastChapterIndex ?? 0) == 0,
        };
      }).toList()
        ..sort(compareEntries);
      return [
        for (final entry in latestFiltered)
          AllComicEntry(
            comic: entry.comic,
            subtitleOverride: entry.subtitle,
            progressText: entry.isDownloaded
                ? '${entry.downloadedComic!.chapters.length} 话离线'
                : (entry.totalPages > 0
                    ? '${entry.lastPageIndex + 1}/${entry.totalPages} 页'
                    : null),
            isDownloadedLocal: entry.isDownloaded,
            onTap: () => _openEntry(entry),
            onLongPress: () => _confirmDeleteEntry(entry),
          ),
      ];
    }

    final listCap = _gridLayout ? (4 * widget.store.gridColumns - 1) : 10;
    final visibleFiltered = filtered.take(listCap).toList();
    void openAllLocalComics() {
      Navigator.of(context).push(
        archiveRoute(
          AllComicsSubPage(
            title: '全部书籍',
            code: 'LOCAL / ALL VOLUMES',
            store: widget.store,
            initialEntries: buildAllLocalEntries(),
            initialGridLayout: _gridLayout,
            showSource: true,
            heroPrefix: 'local_all',
            manageScope: AllComicsManageScope.local,
            entriesBuilder: buildAllLocalEntries,
            onCustomSortApplied: () {
              widget.store.setLocalSortMode(_LocalSort.custom.name);
            },
          ),
        ),
      );
    }
    final localAll = allEntries;

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          CustomScrollView(
            slivers: [
          // Exact Screenshot #4 Masthead + 2 white circle buttons (Import + Search)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            sliver: SliverToBoxAdapter(
              child: ArchiveMasthead(
                title: '本地',
                code: 'LOCAL ARCHIVE',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ArchiveCircleButton(
                      symbol: ArchiveSymbol.importFile,
                      tooltip: '导入本地 CBZ / ZIP',
                      onTap: _importing ? null : () => _importFiles(),
                    ),
                    const SizedBox(width: 10),
                    ArchiveCircleButton(
                      symbol:
                          _searchOpen ? ArchiveSymbol.close : ArchiveSymbol.search,
                      tooltip: '搜索本地漫画',
                      onTap: () {
                        if (_searchOpen) {
                          exitSearchIfActive();
                        } else {
                          setState(() => _searchOpen = true);
                        }
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_importing)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
              sliver: SliverToBoxAdapter(
                child: ContentPanel(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  child: Row(
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(width: 12),
                      Text(_importStatus, style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              ),
            ),
          if (_searchOpen)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
              sliver: SliverToBoxAdapter(
                child: WenkuGlassSurface(
                  borderRadius: BorderRadius.circular(22),
                  padding: const EdgeInsets.symmetric(horizontal: 14),
                  child: TextField(
                    controller: _searchCtrl,
                    focusNode: _searchFocus,
                    autofocus: true,
                    onChanged: (_) => setState(() {}),
                    decoration: const InputDecoration(
                      hintText: '搜索本地漫画...',
                      border: InputBorder.none,
                    ),
                  ),
                ),
              ),
            ),
          // Single Filter & Sort toolbar directly below masthead (above 3D shelf)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 2, 20, 14),
            sliver: SliverToBoxAdapter(
              child: ArchiveRegionToolbar(
                dropdownLabel: _filter.label,
                countText: '${filtered.length} 本',
                onDropdownTap: _openFilterSortSheet,
              ),
            ),
          ),
          // Section 1: 立体书架 (controlled by persisted showLocalShelf3d, capped at 20)
          if (widget.store.showLocalShelf3d) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            sliver: const SliverToBoxAdapter(
              child: ArchiveSectionHeader(
                title: '立体书架',
                code: 'COLLECTION / SHELF',
              ),
            ),
          ),
          if (filtered.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (localAll.isEmpty) ...[
                      Text(
                        '还没有本地书籍，点击右上角导入按钮添加。',
                        style: TextStyle(
                          fontSize: 13.5,
                          color: scheme.onSurface.withValues(alpha: 0.82),
                        ),
                      ),
                      const SizedBox(height: 12),
                    ],
                    Text(
                      '立体书架暂无符合条件的书籍',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: scheme.onSurface.withValues(alpha: 0.78),
                      ),
                    ),
                  ],
                ),
              ),
            )
          else
            SliverToBoxAdapter(
              child: ArchiveComicShelf(
                comics: filtered.take(20).map((e) => e.comic).toList(),
                heroPrefix: 'local3d',
                showSourceLabel: true,
                onOpen: (c) {
                  final entry = filtered
                      .where((e) => e.comic.uniqueKey == c.uniqueKey)
                      .firstOrNull;
                  if (entry != null) _openEntry(entry);
                },
                onLongPress: (c) {
                  final entry = filtered
                      .where((e) => e.comic.uniqueKey == c.uniqueKey)
                      .firstOrNull;
                  if (entry != null) _confirmDeleteEntry(entry);
                },
              ),
            ),
          ],
          // Section 2: 本地书籍 + grid/list & column controls
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
            sliver: SliverToBoxAdapter(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(
                    child: ArchiveSectionHeader(
                      title: '本地书籍',
                      code: 'ARCHIVE INDEX',
                      start: 0.18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  ArchiveGridControl(
                    isGrid: _gridLayout,
                    columns: widget.store.gridColumns,
                    onToggleLayout: () =>
                        setState(() => _gridLayout = !_gridLayout),
                    onColumnsChanged: (col) {
                      widget.store.setGridColumns(col);
                      setState(() {});
                    },
                  ),
                ],
              ),
            ),
          ),
          if (filtered.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 24, 32, 110),
                  child: GestureDetector(
                    onTap: _importing ? null : () => _importFiles(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ArchiveIcon.symbol(
                          ArchiveSymbol.folder,
                          size: 40,
                          ambient: true,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          localAll.isEmpty ? '本地书架还空着' : '暂无符合条件的本地漫画',
                          style: ArchiveDesign.headingStyle(context, size: 17),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          localAll.isEmpty
                              ? '点击此处或右上角导入 CBZ / ZIP 漫画'
                              : '换个筛选条件或关键词试试',
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            )
          else if (_gridLayout)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 116),
              sliver: SliverGrid(
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    if (idx == visibleFiltered.length) {
                      return ArchiveAllBooksGridCard(
                        count: filtered.length,
                        onTap: openAllLocalComics,
                      );
                    }
                    final entry = visibleFiltered[idx];
                    final progress = entry.isDownloaded
                        ? '${entry.downloadedComic!.chapters.length} 话离线'
                        : (entry.totalPages > 0
                            ? '${entry.lastPageIndex + 1}/${entry.totalPages} 页'
                            : null);
                    return ComicCoverCard(
                      comic: entry.comic,
                      heroPrefix: 'local_grid',
                      progressText: progress,
                      onTap: () => _openEntry(entry),
                      onLongPress: () => _confirmDeleteEntry(entry),
                    );
                  },
                  childCount: visibleFiltered.length + 1,
                ),
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: widget.store.gridColumns,
                  mainAxisSpacing: 16,
                  crossAxisSpacing: 12,
                  childAspectRatio: 0.56,
                ),
              ),
            )
          else
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 116),
              sliver: SliverList(
                delegate: SliverChildBuilderDelegate(
                  (context, idx) {
                    if (idx == visibleFiltered.length) {
                      return ArchiveAllBooksListRow(
                        count: filtered.length,
                        onTap: openAllLocalComics,
                      );
                    }
                    final entry = visibleFiltered[idx];
                    return ComicArchiveListRow(
                      comic: entry.comic,
                      heroPrefix: 'local_list',
                      subtitleOverride: entry.subtitle,
                      showSource: true,
                      onTap: () => _openEntry(entry),
                      onLongPress: () => _confirmDeleteEntry(entry),
                    );
                  },
                  childCount: visibleFiltered.length + 1,
                ),
              ),
            ),
        ],
      ),
          if (_searchOpen && query.isEmpty)
            Positioned.fill(
              top: 136,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: exitSearchIfActive,
                child: const SizedBox.expand(),
              ),
            ),
        ],
      ),
    );
  }
}
