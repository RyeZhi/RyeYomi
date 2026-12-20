import 'package:flutter/material.dart';

import '../engine/comic_models.dart';
import '../engine/library_store.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import '../widgets/archive_comic_shelf.dart';
import '../widgets/comic_cover_card.dart';
import '../widgets/comic_list_row.dart';
import 'all_comics_page.dart';
import 'comic_detail_page.dart';
import 'my_subpages.dart';

/// Pixel-faithful Wenku8 Shelf page matching screenshot #3:
/// - `书架` / `02 / PERSONAL ARCHIVE` + 2 white circle buttons (历史 + 搜索)
/// - ALWAYS renders `COLLECTION / REGION ▪ 立体书架` + region toolbar + 3D shelf/empty prompt
/// - ALWAYS renders `COLLECTION / REGION ▪ 图书列表` + region toolbar + list/grid/empty state
class ShelfPage extends StatefulWidget {
  const ShelfPage({
    super.key,
    required this.store,
    required this.onGoExplore,
    required this.onGoLocal,
  });

  final LibraryStore store;
  final VoidCallback onGoExplore;
  final VoidCallback onGoLocal;

  @override
  State<ShelfPage> createState() => ShelfPageState();
}

enum _ShelfSort {
  recent('最近阅读'),
  title('按书名'),
  source('按漫画源'),
  custom('自定义排序');

  const _ShelfSort(this.label);
  final String label;
}

enum _ShelfFilter {
  all('全部书籍'),
  reading('正在阅读'),
  unread('尚未开始');

  const _ShelfFilter(this.label);
  final String label;
}

class ShelfPageState extends State<ShelfPage> {
  bool _gridLayout = false;
  bool _searchOpen = false;
  _ShelfFilter _filter = _ShelfFilter.all;
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();

  _ShelfSort get _sort => _ShelfSort.values.firstWhere(
        (s) => s.name == widget.store.shelfSortMode,
        orElse: () => _ShelfSort.recent,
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
    widget.store.addListener(_onStoreChanged);
  }

  @override
  void dispose() {
    widget.store.removeListener(_onStoreChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _onStoreChanged() {
    if (mounted) setState(() {});
  }

  void _openComic(ComicSummary comic, {String heroPrefix = 'shelf'}) {
    Navigator.of(context).push(
      archiveRoute(
        ComicDetailPage(
          store: widget.store,
          summary: comic,
          heroPrefix: heroPrefix,
        ),
      ),
    );
  }

  void _confirmRemove(ComicSummary comic) {
    showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('移出书架'),
        content: Text('确定将「${comic.title}」移出书架吗？'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () {
              Navigator.pop(ctx);
              widget.store.toggleFavorite(comic);
            },
            child: const Text('移出'),
          ),
        ],
      ),
    );
  }

  void _openFilterSortSheet() {
    WenkuHaptics.tap();
    var draftFilter = _filter;
    var draftSort = _sort;
    var draftShowShelf3d = widget.store.showShelfShelf3d;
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
                          'SHELF / FILTER & SORT',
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
                            for (final f in _ShelfFilter.values)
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
                            for (final s in _ShelfSort.values)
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
                            widget.store.setShowShelfShelf3d(draftShowShelf3d);
                            widget.store.setShelfSortMode(draftSort.name);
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
    final onlineAll =
        widget.store.shelfRecords.where((r) => !r.comic.isLocal).toList();
    final records = onlineAll.where((r) {
      if (query.isNotEmpty && !r.comic.title.toLowerCase().contains(query)) {
        return false;
      }
      return switch (_filter) {
        _ShelfFilter.all => true,
        _ShelfFilter.reading => r.totalPages > 0 || r.lastChapterTitle.isNotEmpty,
        _ShelfFilter.unread => r.totalPages == 0 && r.lastChapterTitle.isEmpty,
      };
    }).toList();

    final customOrder = widget.store.shelfCustomOrder;
    final customIndex = <String, int>{
      for (var i = 0; i < customOrder.length; i++) customOrder[i]: i,
    };

    int compareRecords(ShelfRecord a, ShelfRecord b) {
      final pa = widget.store.isShelfPinned(a.comic.uniqueKey);
      final pb = widget.store.isShelfPinned(b.comic.uniqueKey);
      if (pa != pb) return pa ? -1 : 1;
      return switch (_sort) {
        _ShelfSort.recent => b.updatedAtMs.compareTo(a.updatedAtMs),
        _ShelfSort.title => a.comic.title.compareTo(b.comic.title),
        _ShelfSort.source => a.comic.sourceKey.compareTo(b.comic.sourceKey),
        _ShelfSort.custom => () {
            final ia = customIndex[a.comic.uniqueKey] ?? 1 << 20;
            final ib = customIndex[b.comic.uniqueKey] ?? 1 << 20;
            if (ia != ib) return ia.compareTo(ib);
            return b.updatedAtMs.compareTo(a.updatedAtMs);
          }(),
      };
    }

    List<ShelfRecord> buildSortedRecords() {
      final list = widget.store.shelfRecords
          .where((r) => !r.comic.isLocal)
          .where((r) {
            if (query.isNotEmpty &&
                !r.comic.title.toLowerCase().contains(query)) {
              return false;
            }
            return switch (_filter) {
              _ShelfFilter.all => true,
              _ShelfFilter.reading =>
                r.totalPages > 0 || r.lastChapterTitle.isNotEmpty,
              _ShelfFilter.unread =>
                r.totalPages == 0 && r.lastChapterTitle.isEmpty,
            };
          })
          .toList()
        ..sort(compareRecords);
      return list;
    }

    records.sort(compareRecords);

    List<AllComicEntry> buildAllEntries() {
      final latest = buildSortedRecords();
      return [
        for (final rec in latest)
          AllComicEntry(
            comic: rec.comic,
            subtitleOverride: rec.totalPages > 0
                ? '${rec.lastChapterTitle.isNotEmpty ? '${rec.lastChapterTitle} · ' : ''}第 ${rec.lastPageIndex + 1} / ${rec.totalPages} 页'
                : rec.comic.subtitle,
            progressText: rec.totalPages > 0
                ? '${rec.lastPageIndex + 1}/${rec.totalPages} 页'
                : null,
            onTap: () => _openComic(rec.comic, heroPrefix: 'shelf_all'),
            onLongPress: () => _confirmRemove(rec.comic),
          ),
      ];
    }

    final listCap = _gridLayout ? (4 * widget.store.gridColumns - 1) : 10;
    final visibleRecords = records.take(listCap).toList();
    void openAllShelfComics() {
      Navigator.of(context).push(
        archiveRoute(
          AllComicsSubPage(
            title: '全部书籍',
            code: 'SHELF / ALL VOLUMES',
            store: widget.store,
            initialEntries: buildAllEntries(),
            initialGridLayout: _gridLayout,
            showSource: true,
            heroPrefix: 'shelf_all',
            manageScope: AllComicsManageScope.shelf,
            entriesBuilder: buildAllEntries,
            onCustomSortApplied: () {
              widget.store.setShelfSortMode(_ShelfSort.custom.name);
            },
          ),
        ),
      );
    }

    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          CustomScrollView(
            slivers: [
          // Exact Screenshot #3 Masthead + 2 white circle buttons (History + Search)
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
            sliver: SliverToBoxAdapter(
              child: ArchiveMasthead(
                title: '书架',
                code: 'PERSONAL ARCHIVE',
                trailing: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    ArchiveCircleButton(
                      symbol: ArchiveSymbol.timer,
                      tooltip: '阅读记录',
                      onTap: () => Navigator.of(context).push(
                        archiveRoute(BookmarksSubPage(store: widget.store)),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ArchiveCircleButton(
                      symbol:
                          _searchOpen ? ArchiveSymbol.close : ArchiveSymbol.search,
                      tooltip: '搜索书架',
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
                      hintText: '搜索书架中的漫画...',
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
                countText: '${records.length} 本',
                dropdownSymbol: ArchiveSymbol.shelf,
                onDropdownTap: _openFilterSortSheet,
              ),
            ),
          ),
          // Section 1: 立体书架 (controlled by persisted showShelfShelf3d, capped at 20)
          if (widget.store.showShelfShelf3d) ...[
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
            sliver: const SliverToBoxAdapter(
              child: ArchiveSectionHeader(
                title: '立体书架',
                code: 'COLLECTION / SHELF',
              ),
            ),
          ),
          if (records.isEmpty)
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 24),
              sliver: SliverToBoxAdapter(
                child: Text(
                  '立体书架暂无符合条件的书籍',
                  style: TextStyle(
                    fontSize: 13.5,
                    color: scheme.onSurface.withValues(alpha: 0.78),
                  ),
                ),
              ),
            )
          else
            SliverToBoxAdapter(
              child: ArchiveComicShelf(
                comics: records.take(20).map((r) => r.comic).toList(),
                heroPrefix: 'shelf3d',
                showSourceLabel: true,
                onOpen: (c) => _openComic(c, heroPrefix: 'shelf3d'),
                onLongPress: _confirmRemove,
              ),
            ),
          ],
          // Section 2: 图书列表 + grid/list & column controls
          SliverPadding(
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 10),
            sliver: SliverToBoxAdapter(
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const Expanded(
                    child: ArchiveSectionHeader(
                      title: '图书列表',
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
          if (records.isEmpty)
            SliverFillRemaining(
              hasScrollBody: false,
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(32, 24, 32, 110),
                  child: GestureDetector(
                    onTap: () {
                      WenkuHaptics.tap();
                      widget.onGoExplore();
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ArchiveIcon.symbol(
                          ArchiveSymbol.shelf,
                          size: 40,
                          ambient: true,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '书架还空着',
                          style: ArchiveDesign.headingStyle(context, size: 17),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '在发现页收藏喜欢的书',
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
                    if (idx == visibleRecords.length) {
                      return ArchiveAllBooksGridCard(
                        count: records.length,
                        onTap: openAllShelfComics,
                      );
                    }
                    final rec = visibleRecords[idx];
                    final progress = rec.totalPages > 0
                        ? '${rec.lastPageIndex + 1}/${rec.totalPages} 页'
                        : null;
                    return ComicCoverCard(
                      comic: rec.comic,
                      heroPrefix: 'shelf_grid',
                      progressText: progress,
                      onTap: () =>
                          _openComic(rec.comic, heroPrefix: 'shelf_grid'),
                      onLongPress: () => _confirmRemove(rec.comic),
                    );
                  },
                  childCount: visibleRecords.length + 1,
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
                    if (idx == visibleRecords.length) {
                      return ArchiveAllBooksListRow(
                        count: records.length,
                        onTap: openAllShelfComics,
                      );
                    }
                    final rec = visibleRecords[idx];
                    final sub = rec.totalPages > 0
                        ? '${rec.lastChapterTitle.isNotEmpty ? '${rec.lastChapterTitle} · ' : ''}第 ${rec.lastPageIndex + 1} / ${rec.totalPages} 页'
                        : rec.comic.subtitle;
                    return ComicArchiveListRow(
                      comic: rec.comic,
                      heroPrefix: 'shelf_list',
                      subtitleOverride: sub,
                      showSource: true,
                      onTap: () =>
                          _openComic(rec.comic, heroPrefix: 'shelf_list'),
                      onLongPress: () => _confirmRemove(rec.comic),
                    );
                  },
                  childCount: visibleRecords.length + 1,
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
