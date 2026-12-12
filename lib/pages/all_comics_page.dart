import 'package:flutter/material.dart';

import '../engine/comic_models.dart';
import '../engine/library_store.dart';
import '../theme/archive_theme.dart';
import '../widgets/comic_cover_card.dart';
import '../widgets/comic_list_row.dart';

class AllComicEntry {
  const AllComicEntry({
    required this.comic,
    required this.onTap,
    this.onLongPress,
    this.subtitleOverride,
    this.progressText,
  });

  final ComicSummary comic;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? subtitleOverride;
  final String? progressText;
}

/// Secondary page showing all comics for Discover, Shelf, or Local
/// with unified list/grid & 2/3/4-column switching and optional infinite paging.
class AllComicsSubPage extends StatefulWidget {
  const AllComicsSubPage({
    super.key,
    required this.title,
    required this.code,
    required this.store,
    required this.initialEntries,
    this.initialGridLayout = false,
    this.showSource = false,
    this.heroPrefix = 'all',
    this.onLoadMore,
  });

  final String title;
  final String code;
  final LibraryStore store;
  final List<AllComicEntry> initialEntries;
  final bool initialGridLayout;
  final bool showSource;
  final String heroPrefix;
  final Future<List<AllComicEntry>?> Function()? onLoadMore;

  @override
  State<AllComicsSubPage> createState() => _AllComicsSubPageState();
}

class _AllComicsSubPageState extends State<AllComicsSubPage> {
  final ScrollController _scrollCtrl = ScrollController();
  late List<AllComicEntry> _entries;
  late bool _gridLayout;
  bool _loadingMore = false;
  bool _hasMore = true;

  @override
  void initState() {
    super.initState();
    _entries = List<AllComicEntry>.from(widget.initialEntries);
    _gridLayout = widget.initialGridLayout;
    _hasMore = widget.onLoadMore != null;
    _scrollCtrl.addListener(_onScroll);
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_hasMore || _loadingMore || widget.onLoadMore == null) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 360) {
      _loadMore();
    }
  }

  Future<void> _loadMore() async {
    final loader = widget.onLoadMore;
    if (loader == null || _loadingMore || !_hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final next = await loader();
      if (!mounted) return;
      if (next == null || next.isEmpty) {
        setState(() {
          _hasMore = false;
          _loadingMore = false;
        });
      } else {
        setState(() {
          _entries = [..._entries, ...next];
          _loadingMore = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Scaffold(
      body: ArchiveBlueprintBackground(
        child: SafeArea(
          bottom: false,
          child: CustomScrollView(
            controller: _scrollCtrl,
            slivers: [
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(12, 10, 20, 12),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    children: [
                      IconButton(
                        icon: const Icon(Icons.arrow_back_ios_new_rounded,
                            size: 18),
                        onPressed: () => Navigator.of(context).pop(),
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              widget.code,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ArchiveDesign.codeStyle(context),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              '${widget.title} (${_entries.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style:
                                  ArchiveDesign.headingStyle(context, size: 18),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 10),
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
              if (_entries.isEmpty)
                SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(
                    child: Text(
                      '暂无书籍',
                      style: TextStyle(
                        fontSize: 13.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ),
                )
              else if (_gridLayout)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) {
                        if (idx >= _entries.length) {
                          return const Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        }
                        final e = _entries[idx];
                        return ComicCoverCard(
                          comic: e.comic,
                          heroPrefix: '${widget.heroPrefix}_grid',
                          progressText: e.progressText,
                          onTap: e.onTap,
                          onLongPress: e.onLongPress,
                        );
                      },
                      childCount: _entries.length + (_loadingMore ? 1 : 0),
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
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 40),
                  sliver: SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) {
                        if (idx >= _entries.length) {
                          return const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: SizedBox(
                                width: 20,
                                height: 20,
                                child:
                                    CircularProgressIndicator(strokeWidth: 2),
                              ),
                            ),
                          );
                        }
                        final e = _entries[idx];
                        return ComicArchiveListRow(
                          comic: e.comic,
                          heroPrefix: '${widget.heroPrefix}_list',
                          subtitleOverride: e.subtitleOverride,
                          showSource: widget.showSource,
                          onTap: e.onTap,
                          onLongPress: e.onLongPress,
                        );
                      },
                      childCount: _entries.length + (_loadingMore ? 1 : 0),
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
