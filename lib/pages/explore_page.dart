import 'package:flutter/material.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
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

/// Pixel-faithful Wenku8 Discovery Home matching screenshots #1 & #2:
/// - Brand emblem + `文库漫画` / `WENKU / COMIC ARCHIVE` + white circle search button
/// - `COLLECTION / REGION ▪` -> `发现` + region toolbar (`[📁 源/分类 ⌄] N 本 [筛选] [布局]`)
/// - 3D Extracted-Spine Shelf (`ArchiveComicShelf`)
/// - `02 / ARCHIVE INDEX ▪` -> `更多书籍` + single-column editorial list (toggleable to grid)
class ExplorePage extends StatefulWidget {
  const ExplorePage({super.key, required this.store});

  final LibraryStore store;

  @override
  State<ExplorePage> createState() => ExplorePageState();
}

class ExplorePageState extends State<ExplorePage> {
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusNode _searchFocus = FocusNode();
  final ScrollController _scrollCtrl = ScrollController();
  final ValueNotifier<int> _sheetSync = ValueNotifier<int>(0);

  String? _selectedSourceKey;
  int _lastRestoredEpoch = 0;
  int _selectedTabIndex = 0;
  bool _searchOpen = false;
  bool _isSearchMode = false;
  bool _gridLayout = false;

  List<ComicSummary> _comics = [];
  List<ComicExplorePart> _parts = [];
  int _selectedPartIndex = -1; // -1 = 全部
  int _page = 1;
  int _maxPage = 1;
  String? _nextToken;
  bool _loading = false;
  bool _loadingMore = false;
  String? _error;

  // Source category browsing state
  final Map<String, ComicCategorySchema?> _categorySchemaCache = {};
  ComicCategoryItem? _activeCategory;
  List<ComicCategoryOptionGroup> _activeCategoryOptions = [];
  List<String> _selectedCategoryOptionValues = [];

  @override
  void initState() {
    super.initState();
    ComicSourceManager.instance.addListener(_onSourcesChanged);
    _scrollCtrl.addListener(_onScroll);
    _syncDefaultSource();
  }

  @override
  void dispose() {
    ComicSourceManager.instance.removeListener(_onSourcesChanged);
    _searchCtrl.dispose();
    _searchFocus.dispose();
    _scrollCtrl.dispose();
    _sheetSync.dispose();
    super.dispose();
  }

  void _onSourcesChanged() {
    if (!mounted) return;
    _syncDefaultSource();
  }

  void _syncDefaultSource() {
    final sources = ComicSourceManager.instance.sources;
    if (sources.isEmpty) {
      setState(() {
        _selectedSourceKey = null;
        _comics = [];
        _error = null;
      });
      return;
    }
    final epoch = ComicSourceManager.instance.restoredEpoch;
    final forceRestore = epoch != _lastRestoredEpoch;
    if (forceRestore) _lastRestoredEpoch = epoch;
    if (forceRestore ||
        _selectedSourceKey == null ||
        !sources.any((s) => s.key == _selectedSourceKey)) {
      final lastKey = ComicSourceManager.instance.lastUsedSourceKey;
      final restored = (lastKey != null && sources.any((s) => s.key == lastKey))
          ? lastKey
          : sources.first.key;
      _selectedSourceKey = restored;
      ComicSourceManager.instance.setLastUsedSourceKey(restored);
      _selectedTabIndex = 0;
      _activeCategory = null;
      _activeCategoryOptions = [];
      _selectedCategoryOptionValues = [];
      _loadFirstPage();
    } else {
      setState(() {});
    }
  }

  void _onScroll() {
    if (_loading || _loadingMore) return;
    final hasMore = _nextToken != null || _page < _maxPage;
    if (!hasMore) return;
    if (_scrollCtrl.position.pixels >=
        _scrollCtrl.position.maxScrollExtent - 420) {
      _loadNextPage();
    }
  }

  Future<ComicCategorySchema?> _ensureCategorySchema(String sourceKey) async {
    if (_categorySchemaCache.containsKey(sourceKey)) {
      return _categorySchemaCache[sourceKey];
    }
    try {
      final schema =
          await ComicSourceManager.instance.loadCategorySchema(sourceKey);
      _categorySchemaCache[sourceKey] = schema;
      return schema;
    } catch (_) {
      return null;
    }
  }

  Future<void> _loadFirstPage() async {
    final key = _selectedSourceKey;
    if (key == null) return;
    setState(() {
      _loading = true;
      _error = null;
      _page = 1;
      _maxPage = 1;
      _nextToken = null;
      _comics = [];
      _parts = [];
      _selectedPartIndex = -1;
    });
    _sheetSync.value++;
    try {
      final ComicExplorePageData res;
      if (_isSearchMode && _searchCtrl.text.trim().isNotEmpty) {
        res = await ComicSourceManager.instance
            .search(key, _searchCtrl.text.trim(), 1);
      } else if (_activeCategory != null) {
        final cat = _activeCategory!;
        if (cat.action == 'search') {
          res = await ComicSourceManager.instance.search(key, cat.keyword, 1);
        } else {
          res = await ComicSourceManager.instance.loadCategoryComics(
            key,
            cat.category,
            cat.param,
            _selectedCategoryOptionValues,
            1,
          );
        }
      } else {
        res = await ComicSourceManager.instance
            .loadExplore(key, _selectedTabIndex, 1);
      }
      if (!mounted) return;
      setState(() {
        _comics = res.comics;
        _parts = res.parts;
        _maxPage = res.maxPage;
        _nextToken = res.nextToken;
        _loading = false;
      });
      _sheetSync.value++;
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loading = false;
        _error = e.toString();
      });
      _sheetSync.value++;
    }
  }

  Future<void> _loadNextPage() async {
    final key = _selectedSourceKey;
    final hasMore = _nextToken != null || _page < _maxPage;
    if (key == null || _loadingMore || !hasMore) return;
    setState(() => _loadingMore = true);
    try {
      final nextPage = _page + 1;
      final ComicExplorePageData res;
      if (_isSearchMode && _searchCtrl.text.trim().isNotEmpty) {
        res = await ComicSourceManager.instance
            .search(key, _searchCtrl.text.trim(), nextPage);
      } else if (_activeCategory != null) {
        final cat = _activeCategory!;
        if (cat.action == 'search') {
          res = await ComicSourceManager.instance
              .search(key, cat.keyword, nextPage);
        } else {
          res = await ComicSourceManager.instance.loadCategoryComics(
            key,
            cat.category,
            cat.param,
            _selectedCategoryOptionValues,
            nextPage,
          );
        }
      } else {
        res = await ComicSourceManager.instance.loadExplore(
          key,
          _selectedTabIndex,
          nextPage,
          nextToken: _nextToken,
        );
      }
      if (!mounted) return;
      setState(() {
        _page = nextPage;
        _maxPage = res.maxPage;
        _nextToken = res.nextToken;
        _comics = [..._comics, ...res.comics];
        _loadingMore = false;
      });
    } catch (_) {
      if (mounted) setState(() => _loadingMore = false);
    }
  }

  bool handleBackPress() {
    if (!_searchOpen && !_isSearchMode) return false;
    exitSearchIfActive();
    return true;
  }

  void exitSearchIfActive({bool reload = true}) {
    if (!_searchOpen && !_isSearchMode) return;
    _searchFocus.unfocus();
    _searchCtrl.clear();
    final wasSearching = _isSearchMode;
    setState(() {
      _searchOpen = false;
      _isSearchMode = false;
    });
    if (reload && wasSearching) {
      _loadFirstPage();
    }
  }

  void _openComic(ComicSummary comic, {String heroPrefix = 'explore'}) {
    if (_searchOpen && !_isSearchMode) {
      exitSearchIfActive(reload: false);
    } else {
      _searchFocus.unfocus();
    }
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

  void _openFilterSortSheet() {
    WenkuHaptics.tap();
    if (_searchOpen || _isSearchMode) {
      exitSearchIfActive();
      return;
    }
    final sourceKey = _selectedSourceKey;
    ComicCategorySchema? schema =
        sourceKey != null ? _categorySchemaCache[sourceKey] : null;
    var schemaLoading =
        sourceKey != null && !_categorySchemaCache.containsKey(sourceKey);

    // Local draft state — only committed when user taps "确定"
    var draftSegment = _activeCategory != null ? 1 : 0; // 0: 推荐, 1: 分类
    var draftTabIndex = _selectedTabIndex;
    var draftPartIndex = _selectedPartIndex;
    ComicCategoryItem? draftCategory = _activeCategory;
    var draftCatOptions =
        List<ComicCategoryOptionGroup>.from(_activeCategoryOptions);
    var draftCatOptionValues =
        List<String>.from(_selectedCategoryOptionValues);
    var loadingCatOptions = false;
    var draftShowShelf3d = widget.store.showExploreShelf3d;
    final expandedParts = <String>{};

    showArchiveSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          if (schemaLoading && sourceKey != null) {
            schemaLoading = false;
            _ensureCategorySchema(sourceKey).then((loaded) {
              if (!ctx.mounted) return;
              setSheetState(() => schema = loaded);
            });
          }

          Future<void> pickDraftCategory(ComicCategoryItem item) async {
            setSheetState(() {
              draftCategory = item;
              draftCatOptions = const [];
              draftCatOptionValues = const [];
              loadingCatOptions = item.action == 'category';
            });
            if (item.action == 'category' &&
                sourceKey != null &&
                schema != null) {
              final groups = await ComicSourceManager.instance
                  .loadCategoryOptions(
                sourceKey,
                item.category,
                item.param,
                schema!,
              );
              if (!ctx.mounted) return;
              setSheetState(() {
                draftCatOptions = groups;
                draftCatOptionValues = groups
                    .map((g) => g.options.isNotEmpty ? g.options.first.value : '')
                    .toList();
                loadingCatOptions = false;
              });
            }
          }

          void commitAndClose() {
            WenkuHaptics.tap();
            Navigator.pop(ctx);
            widget.store.setShowExploreShelf3d(draftShowShelf3d);
            if (draftSegment == 0) {
              final needReload = _activeCategory != null ||
                  _isSearchMode ||
                  draftTabIndex != _selectedTabIndex;
              setState(() {
                _isSearchMode = false;
                _activeCategory = null;
                _activeCategoryOptions = [];
                _selectedCategoryOptionValues = [];
                _selectedTabIndex = draftTabIndex;
                _selectedPartIndex =
                    draftTabIndex == _selectedTabIndex ? draftPartIndex : -1;
              });
              if (needReload) {
                _loadFirstPage();
              }
            } else {
              if (draftCategory == null) {
                setState(() {});
                return;
              }
              setState(() {
                _isSearchMode = false;
                _activeCategory = draftCategory;
                _activeCategoryOptions = draftCatOptions;
                _selectedCategoryOptionValues = draftCatOptionValues;
              });
              _loadFirstPage();
            }
          }

          return ValueListenableBuilder<int>(
            valueListenable: _sheetSync,
            builder: (ctx, _, _) {
              final scheme = Theme.of(ctx).colorScheme;
              final hairline = ArchiveDesign.hairlineOf(ctx);
              final currentSource = sourceKey != null
                  ? ComicSourceManager.instance.find(sourceKey)
                  : null;
              final exploreTitles =
                  currentSource?.exploreTitles ?? const <String>[];

              Widget buildSegmentPill(int idx, String label) {
                final selected = draftSegment == idx;
                return Expanded(
                  child: GestureDetector(
                    onTap: () {
                      WenkuHaptics.tap();
                      setSheetState(() => draftSegment = idx);
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 160),
                      curve: Curves.easeOutCubic,
                      padding: const EdgeInsets.symmetric(vertical: 7),
                      decoration: BoxDecoration(
                        color: selected ? scheme.surface : Colors.transparent,
                        borderRadius: BorderRadius.circular(9),
                        boxShadow: selected
                            ? [
                                BoxShadow(
                                  color: Colors.black.withValues(alpha: 0.05),
                                  blurRadius: 4,
                                  offset: const Offset(0, 1),
                                ),
                              ]
                            : null,
                      ),
                      alignment: Alignment.center,
                      child: Text(
                        label,
                        style: TextStyle(
                          fontSize: 13,
                          letterSpacing: 0.2,
                          fontWeight:
                              selected ? FontWeight.w700 : FontWeight.w500,
                          color: selected
                              ? scheme.onSurface
                              : scheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ),
                );
              }

              return SafeArea(
                top: false,
                child: Container(
                  decoration: BoxDecoration(
                    color: scheme.surface,
                    borderRadius:
                        const BorderRadius.vertical(top: Radius.circular(18)),
                  ),
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(ctx).height * 0.78,
                    ),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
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
                                'DISCOVER / FILTER',
                                style: ArchiveDesign.codeStyle(ctx),
                              ),
                              const SizedBox(height: 5),
                              Text(
                                '筛选',
                                style:
                                    ArchiveDesign.headingStyle(ctx, size: 19),
                              ),
                              const SizedBox(height: 16),
                              Container(
                                padding: const EdgeInsets.all(2.5),
                                decoration: BoxDecoration(
                                  color: scheme.onSurface
                                      .withValues(alpha: 0.045),
                                  borderRadius: BorderRadius.circular(11),
                                  border: Border.all(
                                    color: hairline,
                                    width: 0.75,
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    buildSegmentPill(0, '推荐'),
                                    buildSegmentPill(1, '分类'),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                        Flexible(
                          child: SingleChildScrollView(
                            padding: const EdgeInsets.fromLTRB(20, 0, 20, 14),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                if (draftSegment == 0) ...[
                                  if (exploreTitles.length > 1) ...[
                                    Text(
                                      '推荐频道',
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
                                        for (var i = 0;
                                            i < exploreTitles.length;
                                            i++)
                                          ArchiveFilterChip(
                                            label: exploreTitles[i],
                                            selected: draftTabIndex == i,
                                            onTap: () => setSheetState(() {
                                              draftTabIndex = i;
                                              if (i != _selectedTabIndex) {
                                                draftPartIndex = -1;
                                              }
                                            }),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 14),
                                  ],
                                  if (_loading &&
                                      _activeCategory == null &&
                                      draftTabIndex == _selectedTabIndex)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.8,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '正在加载推荐分区...',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else if (_activeCategory == null &&
                                      draftTabIndex == _selectedTabIndex &&
                                      _parts.length > 1) ...[
                                    Text(
                                      '推荐分区',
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
                                        ArchiveFilterChip(
                                          label: '全部',
                                          selected: draftPartIndex == -1,
                                          onTap: () => setSheetState(
                                            () => draftPartIndex = -1,
                                          ),
                                        ),
                                        for (var i = 0; i < _parts.length; i++)
                                          ArchiveFilterChip(
                                            label: _parts[i].title,
                                            selected: draftPartIndex == i,
                                            onTap: () => setSheetState(
                                              () => draftPartIndex = i,
                                            ),
                                          ),
                                      ],
                                    ),
                                  ] else if (exploreTitles.length <= 1)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 8,
                                      ),
                                      child: Text(
                                        '当前源使用默认推荐流，点击「确定」即可浏览。',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ),
                                ] else ...[
                                  // Tab 1: 分类（先选分类，二级条件原地展开，点「确定」统一生效）
                                  if (sourceKey != null &&
                                      !_categorySchemaCache
                                          .containsKey(sourceKey))
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 14,
                                      ),
                                      child: Row(
                                        children: [
                                          const SizedBox(
                                            width: 14,
                                            height: 14,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 1.8,
                                            ),
                                          ),
                                          const SizedBox(width: 8),
                                          Text(
                                            '正在读取分类目录...',
                                            style: TextStyle(
                                              fontSize: 12.5,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    )
                                  else if (schema == null ||
                                      schema!.parts.isEmpty)
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      child: Text(
                                        '当前漫画源未提供分类目录。',
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    )
                                  else ...[
                                    for (final part in schema!.parts) ...[
                                      Row(
                                        children: [
                                          Text(
                                            part.name,
                                            style: TextStyle(
                                              fontSize: 12,
                                              fontWeight: FontWeight.w600,
                                              letterSpacing: 0.4,
                                              color: scheme.onSurfaceVariant,
                                            ),
                                          ),
                                          const Spacer(),
                                          if (part.items.length > 12)
                                            GestureDetector(
                                              onTap: () {
                                                WenkuHaptics.tap();
                                                setSheetState(() {
                                                  if (expandedParts
                                                      .contains(part.name)) {
                                                    expandedParts
                                                        .remove(part.name);
                                                  } else {
                                                    expandedParts
                                                        .add(part.name);
                                                  }
                                                });
                                              },
                                              child: Padding(
                                                padding:
                                                    const EdgeInsets.symmetric(
                                                  vertical: 2,
                                                ),
                                                child: Text(
                                                  expandedParts
                                                          .contains(part.name)
                                                      ? '收起'
                                                      : '全部 (${part.items.length})',
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color: scheme.primary,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 8),
                                      Wrap(
                                        spacing: 8,
                                        runSpacing: 8,
                                        children: [
                                          for (final item in (expandedParts
                                                      .contains(part.name)
                                                  ? part.items
                                                  : part.items.take(12)))
                                            ArchiveFilterChip(
                                              label: item.label,
                                              selected: draftCategory != null &&
                                                  draftCategory!.label ==
                                                      item.label &&
                                                  draftCategory!.category ==
                                                      item.category &&
                                                  draftCategory!.param ==
                                                      item.param,
                                              onTap: () =>
                                                  pickDraftCategory(item),
                                            ),
                                        ],
                                      ),
                                      const SizedBox(height: 12),
                                    ],
                                    // Secondary category options appear in-place right below
                                    if (loadingCatOptions)
                                      Padding(
                                        padding: const EdgeInsets.only(top: 4),
                                        child: Row(
                                          children: [
                                            const SizedBox(
                                              width: 13,
                                              height: 13,
                                              child: CircularProgressIndicator(
                                                strokeWidth: 1.8,
                                              ),
                                            ),
                                            const SizedBox(width: 8),
                                            Text(
                                              '正在加载细项筛选...',
                                              style: TextStyle(
                                                fontSize: 12,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ],
                                        ),
                                      )
                                    else if (draftCategory != null &&
                                        draftCatOptions.isNotEmpty) ...[
                                      Divider(height: 16, color: hairline),
                                      for (var gi = 0;
                                          gi < draftCatOptions.length;
                                          gi++) ...[
                                        Text(
                                          draftCatOptions[gi].label.isNotEmpty
                                              ? draftCatOptions[gi].label
                                              : '细项筛选 ${gi + 1}',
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
                                            for (final opt
                                                in draftCatOptions[gi].options)
                                              ArchiveFilterChip(
                                                label: opt.label,
                                                selected: gi <
                                                        draftCatOptionValues
                                                            .length &&
                                                    draftCatOptionValues[gi] ==
                                                        opt.value,
                                                onTap: () => setSheetState(() {
                                                  if (gi <
                                                      draftCatOptionValues
                                                          .length) {
                                                    draftCatOptionValues[gi] =
                                                        opt.value;
                                                  }
                                                }),
                                              ),
                                          ],
                                        ),
                                        const SizedBox(height: 10),
                                      ],
                                    ],
                                  ],
                                ],
                              ],
                            ),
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
                                child: const Text(
                                  '取消',
                                  style: TextStyle(fontSize: 13),
                                ),
                              ),
                              const SizedBox(width: 6),
                              FilledButton(
                                onPressed: commitAndClose,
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
                ),
              );
            },
          );
        },
      ),
    );
  }

  void _openSourcePickerSheet() {
    if (_searchOpen || _isSearchMode) {
      exitSearchIfActive();
      return;
    }
    final sources = ComicSourceManager.instance.sources;
    if (sources.isEmpty) {
      Navigator.of(context).push(archiveRoute(const ComicSourcesSubPage()));
      return;
    }
    showArchiveSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final scheme = Theme.of(ctx).colorScheme;
          final currentSources = ComicSourceManager.instance.sources;
          return Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxHeight: MediaQuery.sizeOf(ctx).height * 0.72,
              ),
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
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'SOURCE / SWITCHER',
                            style: ArchiveDesign.codeStyle(ctx),
                          ),
                          const SizedBox(height: 5),
                          Text(
                            '切换漫画源',
                            style: ArchiveDesign.headingStyle(ctx, size: 19),
                          ),
                        ],
                      ),
                      const Spacer(),
                      TextButton(
                        onPressed: () {
                          Navigator.pop(ctx);
                          Navigator.of(context)
                              .push(archiveRoute(const ComicSourcesSubPage()));
                        },
                        child: const Text('管理源'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  Flexible(
                    child: ReorderableListView.builder(
                      shrinkWrap: true,
                      buildDefaultDragHandles: false,
                      itemCount: currentSources.length,
                      onReorder: (oldIndex, newIndex) async {
                        WenkuHaptics.medium();
                        await ComicSourceManager.instance
                            .reorderSources(oldIndex, newIndex);
                        if (ctx.mounted) setSheetState(() {});
                      },
                      itemBuilder: (_, i) {
                        final s = currentSources[i];
                        final selected = s.key == _selectedSourceKey;
                        return Container(
                          key: ValueKey(s.key),
                          decoration: BoxDecoration(
                            border: Border(
                              bottom: i < currentSources.length - 1
                                  ? BorderSide(
                                      color: ArchiveDesign.hairlineOf(ctx),
                                      width: 0.75,
                                    )
                                  : BorderSide.none,
                            ),
                          ),
                          child: ListTile(
                            contentPadding: const EdgeInsets.only(
                              left: 4,
                              right: 0,
                              top: 2,
                              bottom: 2,
                            ),
                            title: Text(
                              s.name,
                              style: TextStyle(
                                fontSize: 15,
                                fontWeight: selected
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: selected
                                    ? scheme.primary
                                    : scheme.onSurface,
                              ),
                            ),
                            subtitle: Text(
                              'v${s.version}',
                              style: ArchiveDesign.codeStyle(ctx),
                            ),
                            trailing: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (selected)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 6),
                                    child: Icon(
                                      Icons.check_rounded,
                                      size: 19,
                                      color: scheme.primary,
                                    ),
                                  ),
                                ReorderableDelayedDragStartListener(
                                  index: i,
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    child: Icon(
                                      Icons.drag_handle_rounded,
                                      size: 20,
                                      color: scheme.onSurfaceVariant
                                          .withValues(alpha: 0.7),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            onTap: () {
                              WenkuHaptics.tap();
                              Navigator.pop(ctx);
                              ComicSourceManager.instance
                                  .setLastUsedSourceKey(s.key);
                              setState(() {
                                _selectedSourceKey = s.key;
                                _selectedTabIndex = 0;
                                _isSearchMode = false;
                                _activeCategory = null;
                                _activeCategoryOptions = [];
                                _selectedCategoryOptionValues = [];
                              });
                              _loadFirstPage();
                            },
                          ),
                        );
                      },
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
    final sources = ComicSourceManager.instance.sources;
    final currentSource = _selectedSourceKey != null
        ? ComicSourceManager.instance.find(_selectedSourceKey!)
        : null;
    final dropdownLabel = currentSource == null
        ? '未安装漫画源'
        : _activeCategory != null
            ? '${currentSource.name} · ${_activeCategory!.label}'
            : (_selectedPartIndex >= 0 && _selectedPartIndex < _parts.length)
                ? '${currentSource.name} · ${_parts[_selectedPartIndex].title}'
                : (currentSource.exploreTitles.length > 1 &&
                        _selectedTabIndex < currentSource.exploreTitles.length)
                    ? '${currentSource.name} · ${currentSource.exploreTitles[_selectedTabIndex]}'
                    : currentSource.name;
    final displayComics = sources.isEmpty
        ? const <ComicSummary>[]
        : (_selectedPartIndex >= 0 && _selectedPartIndex < _parts.length)
            ? _parts[_selectedPartIndex].comics
            : _comics;

    final moreCap = _gridLayout ? (4 * widget.store.gridColumns - 1) : 10;
    final visibleMoreComics = _isSearchMode
        ? displayComics
        : displayComics.take(moreCap).toList();
    final showAllEntry = !_isSearchMode && displayComics.isNotEmpty;
    void openAllExploreComics() {
      final entries = [
        for (final c in displayComics)
          AllComicEntry(
            comic: c,
            onTap: () => _openComic(c, heroPrefix: 'explore_all'),
          ),
      ];
      final canPage = _selectedPartIndex < 0 &&
          (_nextToken != null || _page < _maxPage);
      Navigator.of(context).push(
        archiveRoute(
          AllComicsSubPage(
            title: dropdownLabel,
            code: 'DISCOVER / ALL VOLUMES',
            store: widget.store,
            initialEntries: entries,
            initialGridLayout: _gridLayout,
            heroPrefix: 'explore_all',
            onLoadMore: canPage
                ? () async {
                    final prevLen = _comics.length;
                    await _loadNextPage();
                    if (_comics.length <= prevLen) {
                      return const <AllComicEntry>[];
                    }
                    return [
                      for (final c in _comics.sublist(prevLen))
                        AllComicEntry(
                          comic: c,
                          onTap: () =>
                              _openComic(c, heroPrefix: 'explore_all'),
                        ),
                    ];
                  }
                : null,
          ),
        ),
      );
    }
    return SafeArea(
      bottom: false,
      child: Stack(
        children: [
          RefreshIndicator(
        onRefresh: _loadFirstPage,
        child: CustomScrollView(
          controller: _scrollCtrl,
          slivers: [
            // Exact Screenshot #1 Masthead + 44px white circle search button
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
              sliver: SliverToBoxAdapter(
                child: SizedBox(
                  height: 52,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      AnimatedOpacity(
                        opacity: _searchOpen ? 0.0 : 1.0,
                        duration: const Duration(milliseconds: 220),
                        child: IgnorePointer(
                          ignoring: _searchOpen,
                          child: ArchiveMasthead(
                            title: 'RyeYomi',
                            code: 'RYEYOMI / COMIC ARCHIVE',
                            showBrand: true,
                            trailing: ArchiveCircleButton(
                              symbol: ArchiveSymbol.search,
                              tooltip: '搜索漫画',
                              onTap: () {
                                if (sources.isEmpty) {
                                  Navigator.of(context).push(
                                    archiveRoute(const ComicSourcesSubPage()),
                                  );
                                  return;
                                }
                                setState(() => _searchOpen = true);
                                Future.delayed(
                                  const Duration(milliseconds: 120),
                                  () {
                                    if (mounted) _searchFocus.requestFocus();
                                  },
                                );
                              },
                            ),
                          ),
                        ),
                      ),
                      Align(
                        alignment: Alignment.centerRight,
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 300),
                          curve: NovelMotion.ease,
                          width: _searchOpen
                              ? MediaQuery.sizeOf(context).width - 40
                              : 0,
                          height: 46,
                          child: _searchOpen
                              ? WenkuGlassSurface(
                                  borderRadius: BorderRadius.circular(23),
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                  ),
                                  child: Row(
                                    children: [
                                      ArchiveIcon.symbol(
                                        ArchiveSymbol.search,
                                        size: 18,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                      const SizedBox(width: 8),
                                      Expanded(
                                        child: TextField(
                                          controller: _searchCtrl,
                                          focusNode: _searchFocus,
                                          textInputAction:
                                              TextInputAction.search,
                                          style: const TextStyle(fontSize: 14),
                                          decoration: InputDecoration(
                                            hintText:
                                                '在 ${currentSource?.name ?? "当前源"} 中搜索...',
                                            border: InputBorder.none,
                                            isDense: true,
                                          ),
                                          onSubmitted: (val) {
                                            WenkuHaptics.tap();
                                            setState(() => _isSearchMode =
                                                val.trim().isNotEmpty);
                                            _loadFirstPage();
                                          },
                                        ),
                                      ),
                                      IconButton(
                                        padding: EdgeInsets.zero,
                                        constraints: const BoxConstraints(),
                                        icon: ArchiveIcon.symbol(
                                          ArchiveSymbol.close,
                                          size: 18,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                        onPressed: () {
                                          WenkuHaptics.tap();
                                          _searchFocus.unfocus();
                                          _searchCtrl.clear();
                                          final wasSearching = _isSearchMode;
                                          setState(() {
                                            _searchOpen = false;
                                            _isSearchMode = false;
                                          });
                                          if (wasSearching) _loadFirstPage();
                                        },
                                      ),
                                    ],
                                  ),
                                )
                              : const SizedBox.shrink(),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
            // Exact Screenshot #1 Region Header + Toolbar
            SliverPadding(
              padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    ArchiveSectionHeader(
                      title: _isSearchMode ? '搜索结果' : '发现',
                      code: 'COLLECTION / REGION',
                    ),
                    const SizedBox(height: 14),
                    ArchiveRegionToolbar(
                      dropdownLabel: dropdownLabel,
                      countText: '',
                      dropdownSymbol: ArchiveSymbol.discover,
                      onDropdownTap: _openSourcePickerSheet,
                      onFilterTap: _openFilterSortSheet,
                    ),
                  ],
                ),
              ),
            ),
            if (sources.isNotEmpty && _loading)
              const SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: CircularProgressIndicator(strokeWidth: 2),
                ),
              )
            else if (sources.isNotEmpty && _error != null)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          _error!,
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 13, color: scheme.error),
                        ),
                        const SizedBox(height: 14),
                        Wrap(
                          spacing: 10,
                          children: [
                            FilledButton(
                              onPressed: _loadFirstPage,
                              child: const Text('重试'),
                            ),
                            OutlinedButton(
                              onPressed: _openSourcePickerSheet,
                              child: const Text('切换漫画源'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (sources.isEmpty)
              SliverFillRemaining(
                hasScrollBody: false,
                child: Center(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(32, 24, 32, 110),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        ArchiveIcon.symbol(
                          ArchiveSymbol.discover,
                          size: 40,
                          ambient: true,
                          color: scheme.onSurfaceVariant.withValues(alpha: 0.75),
                        ),
                        const SizedBox(height: 14),
                        Text(
                          '还没有漫画源',
                          style: ArchiveDesign.headingStyle(context, size: 17),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          '导入 Venera .js 漫画源即可浏览',
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 16),
                        FilledButton(
                          onPressed: () => Navigator.of(context).push(
                            archiveRoute(const ComicSourcesSubPage()),
                          ),
                          child: const Text('去导入漫画源'),
                        ),
                      ],
                    ),
                  ),
                ),
              )
            else if (displayComics.isEmpty)
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 20, 20, 120),
                sliver: SliverToBoxAdapter(
                  child: Text(
                    '暂无符合条件的漫画',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else ...[
              // Exact Screenshot #1 3D Extracted-Spine Shelf!
              if (!_isSearchMode && widget.store.showExploreShelf3d)
                SliverToBoxAdapter(
                  child: ArchiveComicShelf(
                    comics: displayComics.take(20).toList(),
                    heroPrefix: 'explore3d',
                    onOpen: (c) => _openComic(c, heroPrefix: 'explore3d'),
                  ),
                ),
              // `ARCHIVE INDEX ▪ 更多书籍` + layout toggle
              SliverPadding(
                padding: const EdgeInsets.fromLTRB(20, 24, 20, 8),
                sliver: SliverToBoxAdapter(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Expanded(
                        child: ArchiveSectionHeader(
                          title: _isSearchMode ? '匹配条目' : '更多书籍',
                          code: 'ARCHIVE INDEX',
                          start: 0.20,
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
              if (_gridLayout)
                SliverPadding(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 116),
                  sliver: SliverGrid(
                    delegate: SliverChildBuilderDelegate(
                      (context, idx) {
                        if (showAllEntry && idx == visibleMoreComics.length) {
                          return ArchiveAllBooksGridCard(
                            onTap: openAllExploreComics,
                          );
                        }
                        if (idx >= visibleMoreComics.length) {
                          return const Center(
                            child: SizedBox(
                              width: 20,
                              height: 20,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            ),
                          );
                        }
                        final comic = visibleMoreComics[idx];
                        return ComicCoverCard(
                          comic: comic,
                          heroPrefix: 'explore_grid',
                          onTap: () =>
                              _openComic(comic, heroPrefix: 'explore_grid'),
                        );
                      },
                      childCount: visibleMoreComics.length +
                          (showAllEntry ? 1 : 0) +
                          (_isSearchMode && _loadingMore ? 1 : 0),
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
                        if (showAllEntry && idx == visibleMoreComics.length) {
                          return ArchiveAllBooksListRow(
                            onTap: openAllExploreComics,
                          );
                        }
                        if (idx >= visibleMoreComics.length) {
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
                        final comic = visibleMoreComics[idx];
                        return ComicArchiveListRow(
                          comic: comic,
                          heroPrefix: 'explore_list',
                          onTap: () =>
                              _openComic(comic, heroPrefix: 'explore_list'),
                        );
                      },
                      childCount: visibleMoreComics.length +
                          (showAllEntry ? 1 : 0) +
                          (_isSearchMode && _loadingMore ? 1 : 0),
                    ),
                  ),
                ),
            ],
          ],
        ),
      ),
          if (_searchOpen && !_isSearchMode)
            Positioned.fill(
              top: 76,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => exitSearchIfActive(reload: false),
                child: const SizedBox.expand(),
              ),
            ),
        ],
      ),
    );
  }
}
