import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../engine/download_manager.dart';
import '../engine/library_store.dart';
import '../engine/local_comic_manager.dart';
import '../engine/local_novel_manager.dart';
import '../engine/source_migrator.dart';
import '../theme/archive_theme.dart';
import '../widgets/comic_cover_card.dart';
import '../widgets/comic_list_row.dart';

enum AllComicsManageScope { none, shelf, local }

class AllComicEntry {
  const AllComicEntry({
    required this.comic,
    required this.onTap,
    this.onLongPress,
    this.subtitleOverride,
    this.progressText,
    this.isDownloadedLocal = false,
  });

  final ComicSummary comic;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? subtitleOverride;
  final String? progressText;
  final bool isDownloadedLocal;
}

/// Secondary page showing all comics for Discover, Shelf, or Local
/// with unified list/3-column grid switching, optional infinite paging,
/// and full management mode (batch delete with checklist confirmation,
/// drag-to-reorder custom sort, pin/unpin, reset progress, source filter,
/// batch source switching, and batch CBZ export).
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
    this.manageScope = AllComicsManageScope.none,
    this.entriesBuilder,
    this.onCustomSortApplied,
  });

  final String title;
  final String code;
  final LibraryStore store;
  final List<AllComicEntry> initialEntries;
  final bool initialGridLayout;
  final bool showSource;
  final String heroPrefix;
  final Future<List<AllComicEntry>?> Function()? onLoadMore;
  final AllComicsManageScope manageScope;
  final List<AllComicEntry> Function()? entriesBuilder;
  final VoidCallback? onCustomSortApplied;

  @override
  State<AllComicsSubPage> createState() => _AllComicsSubPageState();
}

class _AllComicsSubPageState extends State<AllComicsSubPage> {
  static const _nativeChannel = MethodChannel('org.wenkucomic/reader_native');

  final ScrollController _scrollCtrl = ScrollController();
  late List<AllComicEntry> _entries;
  late bool _gridLayout;
  bool _loadingMore = false;
  bool _hasMore = true;

  // Management mode state
  bool _managing = false;
  bool _reordering = false;
  final Set<String> _selectedKeys = {};
  String? _sourceFilterKey; // Shelf-only quick source filter
  bool _busy = false;

  bool get _canManage => widget.manageScope != AllComicsManageScope.none;

  @override
  void initState() {
    super.initState();
    _entries = List<AllComicEntry>.from(widget.initialEntries);
    _gridLayout = widget.initialGridLayout;
    _hasMore = widget.onLoadMore != null;
    _scrollCtrl.addListener(_onScroll);
    if (_canManage) {
      widget.store.addListener(_refreshFromBuilder);
      if (widget.manageScope == AllComicsManageScope.local) {
        DownloadManager.instance.addListener(_refreshFromBuilder);
      }
    }
  }

  @override
  void dispose() {
    if (_canManage) {
      widget.store.removeListener(_refreshFromBuilder);
      if (widget.manageScope == AllComicsManageScope.local) {
        DownloadManager.instance.removeListener(_refreshFromBuilder);
      }
    }
    _scrollCtrl.dispose();
    super.dispose();
  }

  void _refreshFromBuilder() {
    if (!mounted || widget.entriesBuilder == null) return;
    final next = widget.entriesBuilder!();
    final validKeys = next.map((e) => e.comic.uniqueKey).toSet();
    setState(() {
      _entries = next;
      _selectedKeys.removeWhere((k) => !validKeys.contains(k));
    });
  }

  bool _isPinned(String uniqueKey) {
    return widget.manageScope == AllComicsManageScope.local
        ? widget.store.isLocalPinned(uniqueKey)
        : widget.store.isShelfPinned(uniqueKey);
  }

  List<AllComicEntry> get _visibleEntries {
    if (_sourceFilterKey == null) return _entries;
    return _entries
        .where((e) => e.comic.sourceKey == _sourceFilterKey)
        .toList();
  }

  String _sourceLabel(String sourceKey) {
    if (sourceKey == 'local_novel') return '本地小说';
    if (sourceKey == 'local') return '本地漫画';
    return ComicSourceManager.instance.find(sourceKey)?.name ?? sourceKey;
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

  void _enterManage({String? initialSelectKey}) {
    if (!_canManage) return;
    WenkuHaptics.tap();
    setState(() {
      _managing = true;
      _reordering = false;
      if (initialSelectKey != null) {
        _selectedKeys.add(initialSelectKey);
      }
    });
  }

  void _exitManage() {
    WenkuHaptics.tap();
    setState(() {
      _managing = false;
      _reordering = false;
      _selectedKeys.clear();
    });
  }

  void _toggleSelect(String key) {
    WenkuHaptics.tap();
    setState(() {
      if (!_selectedKeys.add(key)) {
        _selectedKeys.remove(key);
      }
    });
  }

  void _selectAllVisible() {
    WenkuHaptics.tap();
    final visible = _visibleEntries;
    setState(() {
      if (_selectedKeys.length == visible.length && visible.isNotEmpty) {
        _selectedKeys.clear();
      } else {
        _selectedKeys
          ..clear()
          ..addAll(visible.map((e) => e.comic.uniqueKey));
      }
    });
  }

  void _invertSelection() {
    WenkuHaptics.tap();
    final visibleKeys = _visibleEntries.map((e) => e.comic.uniqueKey).toSet();
    setState(() {
      final next = visibleKeys.difference(_selectedKeys);
      _selectedKeys
        ..clear()
        ..addAll(next);
    });
  }

  List<AllComicEntry> get _selectedEntries => _visibleEntries
      .where((e) => _selectedKeys.contains(e.comic.uniqueKey))
      .toList();

  Future<void> _togglePinSelected() async {
    final chosen = _selectedEntries;
    if (chosen.isEmpty) return;
    WenkuHaptics.tap();
    final keys = chosen.map((e) => e.comic.uniqueKey).toList();
    final allPinned = keys.every(_isPinned);
    final nextPinned = !allPinned;
    if (widget.manageScope == AllComicsManageScope.local) {
      await widget.store.setLocalPinnedBatch(keys, nextPinned);
    } else {
      await widget.store.setShelfPinnedBatch(keys, nextPinned);
    }
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          nextPinned
              ? '已置顶 ${keys.length} 本书籍'
              : '已取消置顶 ${keys.length} 本书籍',
        ),
      ),
    );
    _refreshFromBuilder();
  }

  Future<void> _resetProgressSelected() async {
    final chosen = _selectedEntries;
    if (chosen.isEmpty) return;
    WenkuHaptics.tap();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('重置阅读进度'),
        content: Text('确定清除已选 ${chosen.length} 本书籍的阅读进度吗？（不会删除收藏或本地文件）'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('确认重置'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await widget.store
        .resetProgressBatch(chosen.map((e) => e.comic.uniqueKey));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('已重置 ${chosen.length} 本书籍的阅读进度')),
    );
    _refreshFromBuilder();
  }

  Future<void> _batchMigrateSelected() async {
    final chosen = _selectedEntries.map((e) => e.comic).toList();
    if (chosen.isEmpty) return;
    WenkuHaptics.tap();
    final migrated = await SourceMigrator.showBatchMigrateSheet(
      context,
      widget.store,
      chosen,
    );
    if (!mounted) return;
    if (migrated > 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已成功迁移 $migrated 本书籍')),
      );
      setState(() => _selectedKeys.clear());
      _refreshFromBuilder();
    }
  }

  Future<void> _batchExportSelected() async {
    final exportable = _selectedEntries;
    if (exportable.isEmpty) return;
    WenkuHaptics.tap();

    final comicCount = exportable.where((e) => !e.comic.isNovel).length;
    final novelCount = exportable.where((e) => e.comic.isNovel).length;
    var comicFmt = 'zip'; // 'zip' | 'cbz'
    var novelFmt = 'epub'; // 'epub' | 'txt' | 'md'

    final confirmed = await showModalBottomSheet<bool>(
      context: context,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheet) {
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          return SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 34,
                      height: 4,
                      decoration: BoxDecoration(
                        color: hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text('EXPORT / FORMAT', style: ArchiveDesign.codeStyle(ctx)),
                  const SizedBox(height: 5),
                  Text(
                    '选择导出格式（共 ${exportable.length} 本）',
                    style: ArchiveDesign.headingStyle(ctx, size: 19),
                  ),
                  const SizedBox(height: 12),
                  Container(height: 0.7, color: hairline),
                  const SizedBox(height: 14),
                  if (comicCount > 0) ...[
                    Text(
                      '漫画导出格式（$comicCount 本）',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      children: [
                        ArchiveFilterChip(
                          label: '.zip（通用压缩包）',
                          selected: comicFmt == 'zip',
                          onTap: () {
                            WenkuHaptics.tap();
                            setSheet(() => comicFmt = 'zip');
                          },
                        ),
                        ArchiveFilterChip(
                          label: '.cbz（漫画归档）',
                          selected: comicFmt == 'cbz',
                          onTap: () {
                            WenkuHaptics.tap();
                            setSheet(() => comicFmt = 'cbz');
                          },
                        ),
                      ],
                    ),
                    if (novelCount > 0) const SizedBox(height: 16),
                  ],
                  if (novelCount > 0) ...[
                    Text(
                      '小说导出格式（$novelCount 本）',
                      style: TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ArchiveFilterChip(
                          label: '.epub（电子书）',
                          selected: novelFmt == 'epub',
                          onTap: () {
                            WenkuHaptics.tap();
                            setSheet(() => novelFmt = 'epub');
                          },
                        ),
                        ArchiveFilterChip(
                          label: '.txt（纯文本）',
                          selected: novelFmt == 'txt',
                          onTap: () {
                            WenkuHaptics.tap();
                            setSheet(() => novelFmt = 'txt');
                          },
                        ),
                        ArchiveFilterChip(
                          label: '.md（Markdown）',
                          selected: novelFmt == 'md',
                          onTap: () {
                            WenkuHaptics.tap();
                            setSheet(() => novelFmt = 'md');
                          },
                        ),
                      ],
                    ),
                  ],
                  const SizedBox(height: 18),
                  Row(
                    children: [
                      const Spacer(),
                      TextButton(
                        onPressed: () => Navigator.pop(ctx, false),
                        child: const Text('取消'),
                      ),
                      const SizedBox(width: 8),
                      FilledButton(
                        onPressed: () => Navigator.pop(ctx, true),
                        child: Text('开始导出（${exportable.length} 本）'),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() => _busy = true);
    final messenger = ScaffoldMessenger.of(context);
    var exported = 0;
    try {
      for (final entry in exportable) {
        final safeName = entry.comic.title
            .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
            .trim();
        final baseName = safeName.isEmpty ? 'book' : safeName;
        if (entry.comic.isNovel) {
          final dirPath =
              widget.store.recordFor(entry.comic.uniqueKey)?.localArchivePath ??
                  '';
          if (dirPath.isEmpty) continue;
          final File tmpFile;
          final String mime;
          if (novelFmt == 'txt') {
            tmpFile = await LocalNovelManager.instance.exportNovelAsTxt(dirPath);
            mime = 'text/plain';
          } else if (novelFmt == 'md') {
            tmpFile =
                await LocalNovelManager.instance.exportNovelAsMarkdown(dirPath);
            mime = 'text/markdown';
          } else {
            tmpFile =
                await LocalNovelManager.instance.exportNovelAsEpub(dirPath);
            mime = 'application/epub+zip';
          }
          final saved = await _nativeChannel.invokeMethod<bool>(
            'exportBinaryFile',
            {
              'fileName': '$baseName.$novelFmt',
              'sourcePath': tmpFile.path,
              'mimeType': mime,
            },
          );
          if (tmpFile.existsSync()) await tmpFile.delete();
          if (saved == true) exported++;
        } else {
          final File tmpFile;
          if (entry.isDownloadedLocal) {
            tmpFile = await DownloadManager.instance.buildCbzArchive(
              entry.comic.sourceKey,
              entry.comic.id,
            );
          } else {
            final dirPath = widget.store
                    .recordFor(entry.comic.uniqueKey)
                    ?.localArchivePath ??
                '';
            if (dirPath.isEmpty) continue;
            tmpFile = await LocalComicManager.instance
                .buildZipArchive(dirPath, entry.comic.title);
          }
          final mime = comicFmt == 'cbz'
              ? 'application/vnd.comicbook+zip'
              : 'application/zip';
          final saved = await _nativeChannel.invokeMethod<bool>(
            'exportBinaryFile',
            {
              'fileName': '$baseName.$comicFmt',
              'sourcePath': tmpFile.path,
              'mimeType': mime,
            },
          );
          if (tmpFile.existsSync()) await tmpFile.delete();
          if (saved == true) exported++;
        }
      }
      if (mounted) {
        messenger.showSnackBar(
          SnackBar(
              content: Text('已完成导出：$exported / ${exportable.length} 本')),
        );
      }
    } catch (e) {
      if (mounted) {
        messenger.showSnackBar(SnackBar(content: Text('批量导出失败：$e')));
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Two-step cleanup confirmation sheet: lists EVERY book to be deleted,
  /// all checked by default, toggleable per book, confirms real-time count.
  Future<void> _showCleanupConfirmSheet() async {
    final initial = _selectedEntries;
    if (initial.isEmpty) return;
    WenkuHaptics.tap();

    final checkedKeys = initial.map((e) => e.comic.uniqueKey).toSet();
    final isLocalScope = widget.manageScope == AllComicsManageScope.local;

    final confirmedKeys = await showModalBottomSheet<Set<String>>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final scheme = Theme.of(ctx).colorScheme;
          final hairline = ArchiveDesign.hairlineOf(ctx);
          final maxH = MediaQuery.of(ctx).size.height * 0.78;
          return SafeArea(
            top: false,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxHeight: maxH),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const SizedBox(height: 10),
                  Center(
                    child: Container(
                      width: 34,
                      height: 4,
                      decoration: BoxDecoration(
                        color: hairline,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('CLEANUP / CONFIRM',
                            style: ArchiveDesign.codeStyle(ctx)),
                        const SizedBox(height: 5),
                        Text(
                          isLocalScope ? '确认清理本地书籍' : '确认移出书架',
                          style: ArchiveDesign.headingStyle(ctx, size: 19),
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '默认全选以下书籍，可点选取消不需要清理的项目：',
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ),
                  ),
                  Container(height: 0.7, color: hairline),
                  Flexible(
                    child: ListView.separated(
                      shrinkWrap: true,
                      padding: const EdgeInsets.fromLTRB(12, 6, 16, 6),
                      itemCount: initial.length,
                      separatorBuilder: (_, _) => Padding(
                        padding: const EdgeInsets.only(left: 12),
                        child: Container(height: 0.65, color: hairline),
                      ),
                      itemBuilder: (_, idx) {
                        final entry = initial[idx];
                        final key = entry.comic.uniqueKey;
                        final checked = checkedKeys.contains(key);
                        final srcLabel = entry.isDownloadedLocal
                            ? '离线下载 · ${_sourceLabel(entry.comic.sourceKey)}'
                            : _sourceLabel(entry.comic.sourceKey);
                        return CheckboxListTile(
                          value: checked,
                          dense: true,
                          controlAffinity: ListTileControlAffinity.leading,
                          title: Text(
                            entry.comic.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          subtitle: Text(
                            srcLabel,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 11.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                          onChanged: (v) {
                            WenkuHaptics.tap();
                            setSheetState(() {
                              if (v == true) {
                                checkedKeys.add(key);
                              } else {
                                checkedKeys.remove(key);
                              }
                            });
                          },
                        );
                      },
                    ),
                  ),
                  Container(height: 0.7, color: hairline),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                    child: Row(
                      children: [
                        TextButton(
                          onPressed: () {
                            WenkuHaptics.tap();
                            setSheetState(() {
                              if (checkedKeys.length == initial.length) {
                                checkedKeys.clear();
                              } else {
                                checkedKeys
                                  ..clear()
                                  ..addAll(initial.map((e) => e.comic.uniqueKey));
                              }
                            });
                          },
                          child: Text(
                            checkedKeys.length == initial.length ? '全不选' : '全选',
                          ),
                        ),
                        const Spacer(),
                        TextButton(
                          onPressed: () => Navigator.pop(ctx),
                          child: const Text('取消'),
                        ),
                        const SizedBox(width: 8),
                        FilledButton(
                          style: FilledButton.styleFrom(
                            backgroundColor: scheme.error,
                            foregroundColor: scheme.onError,
                          ),
                          onPressed: checkedKeys.isEmpty
                              ? null
                              : () => Navigator.pop(ctx, Set<String>.from(checkedKeys)),
                          child: Text('确认清理（${checkedKeys.length} 本）'),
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

    if (confirmedKeys == null || confirmedKeys.isEmpty || !mounted) return;

    if (isLocalScope) {
      var deleted = 0;
      for (final entry in initial) {
        if (!confirmedKeys.contains(entry.comic.uniqueKey)) continue;
        if (entry.isDownloadedLocal) {
          await DownloadManager.instance.deleteComic(
            entry.comic.sourceKey,
            entry.comic.id,
          );
        } else {
          await widget.store.toggleFavorite(entry.comic);
        }
        deleted++;
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已清理 $deleted 本本地书籍')),
      );
    } else {
      final removed = await widget.store.removeFromShelfBatch(confirmedKeys);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('已将 $removed 本书籍移出书架')),
      );
    }

    setState(() => _selectedKeys.removeAll(confirmedKeys));
    _refreshFromBuilder();
  }

  Future<void> _onReorder(int oldIndex, int newIndex) async {
    if (newIndex > oldIndex) newIndex -= 1;
    if (oldIndex == newIndex || oldIndex < 0 || newIndex < 0) return;
    WenkuHaptics.tap();
    final updated = List<AllComicEntry>.from(_entries);
    final moved = updated.removeAt(oldIndex);
    updated.insert(newIndex, moved);
    setState(() => _entries = updated);

    final orderedKeys = updated.map((e) => e.comic.uniqueKey).toList();
    if (widget.manageScope == AllComicsManageScope.local) {
      await widget.store.setLocalCustomOrder(orderedKeys);
    } else {
      await widget.store.setShelfCustomOrder(orderedKeys);
    }
    widget.onCustomSortApplied?.call();
  }

  Widget _buildSourceFilterBar(BuildContext context) {
    if (widget.manageScope != AllComicsManageScope.shelf) {
      return const SizedBox.shrink();
    }
    final counts = <String, int>{};
    for (final e in _entries) {
      counts[e.comic.sourceKey] = (counts[e.comic.sourceKey] ?? 0) + 1;
    }
    if (counts.length < 2 && _sourceFilterKey == null) {
      return const SizedBox.shrink();
    }

    final keys = counts.keys.toList();
    return SizedBox(
      height: 44,
      child: ListView(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 6),
        children: [
          ArchiveFilterChip(
            label: '全部书源 (${_entries.length})',
            selected: _sourceFilterKey == null,
            onTap: () {
              WenkuHaptics.tap();
              setState(() => _sourceFilterKey = null);
            },
          ),
          for (final k in keys) ...[
            const SizedBox(width: 8),
            ArchiveFilterChip(
              label: '${_sourceLabel(k)} (${counts[k]})',
              selected: _sourceFilterKey == k,
              onTap: () {
                WenkuHaptics.tap();
                setState(() {
                  _sourceFilterKey = _sourceFilterKey == k ? null : k;
                });
              },
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildManageBottomBar(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    final selectedCount = _selectedEntries.length;
    final allPinned = selectedCount > 0 &&
        _selectedEntries.every((e) => _isPinned(e.comic.uniqueKey));
    final hasExportable = selectedCount > 0;

    return Container(
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border(top: BorderSide(color: hairline, width: 0.7)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 14,
            offset: const Offset(0, -4),
          ),
        ],
      ),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Text(
                    '已选 $selectedCount / ${_visibleEntries.length} 本',
                    style: TextStyle(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _busy ? null : _selectAllVisible,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 32),
                    ),
                    child: Text(
                      selectedCount == _visibleEntries.length &&
                              _visibleEntries.isNotEmpty
                          ? '全不选'
                          : '全选',
                      style: const TextStyle(fontSize: 12.5),
                    ),
                  ),
                  TextButton(
                    onPressed: _busy ? null : _invertSelection,
                    style: TextButton.styleFrom(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      minimumSize: const Size(0, 32),
                    ),
                    child: const Text('反选', style: TextStyle(fontSize: 12.5)),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Row(
                children: [
                  Expanded(
                    child: _ManageActionButton(
                      icon: Icons.push_pin_outlined,
                      label: allPinned ? '取消置顶' : '置顶',
                      enabled: selectedCount > 0 && !_busy,
                      onTap: _togglePinSelected,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ManageActionButton(
                      icon: Icons.restart_alt_rounded,
                      label: '重置',
                      enabled: selectedCount > 0 && !_busy,
                      onTap: _resetProgressSelected,
                    ),
                  ),
                  if (widget.manageScope == AllComicsManageScope.shelf) ...[
                    const SizedBox(width: 8),
                    Expanded(
                      child: _ManageActionButton(
                        icon: Icons.swap_horiz_rounded,
                        label: '换源',
                        enabled: selectedCount > 0 && !_busy,
                        onTap: _batchMigrateSelected,
                      ),
                    ),
                  ],
                  if (widget.manageScope == AllComicsManageScope.local) ...[
                    const SizedBox(width: 6),
                    Expanded(
                      child: _ManageActionButton(
                        icon: Icons.ios_share_rounded,
                        label: _busy ? '导出中' : '导出',
                        enabled: hasExportable && !_busy,
                        onTap: _batchExportSelected,
                      ),
                    ),
                  ],
                  const SizedBox(width: 8),
                  Expanded(
                    child: _ManageActionButton(
                      icon: Icons.delete_outline_rounded,
                      label: '清理',
                      destructive: true,
                      enabled: selectedCount > 0 && !_busy,
                      onTap: _showCleanupConfirmSheet,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    final visible = _visibleEntries;

    return PopScope(
      canPop: !_managing,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && _managing) _exitManage();
      },
      child: Scaffold(
        body: ArchiveBlueprintBackground(
          child: SafeArea(
            bottom: false,
            child: Column(
              children: [
                // Header
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 10, 16, 8),
                  child: Row(
                    children: [
                      IconButton(
                        icon: Icon(
                          _managing
                              ? Icons.close_rounded
                              : Icons.arrow_back_ios_new_rounded,
                          size: 18,
                        ),
                        onPressed: () {
                          if (_managing) {
                            _exitManage();
                          } else {
                            Navigator.of(context).pop();
                          }
                        },
                      ),
                      const SizedBox(width: 2),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              _managing
                                  ? (_reordering
                                      ? 'CUSTOM / REORDER'
                                      : 'ARCHIVE / MANAGE')
                                  : widget.code,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ArchiveDesign.codeStyle(context),
                            ),
                            const SizedBox(height: 1),
                            Text(
                              _managing
                                  ? (_reordering
                                      ? '自定义排序（长按拖拽）'
                                      : '书籍管理 (${visible.length})')
                                  : '${widget.title} (${visible.length})',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: ArchiveDesign.headingStyle(context, size: 18),
                            ),
                          ],
                        ),
                      ),
                      if (_canManage && !_managing) ...[
                        TextButton(
                          onPressed: _enterManage,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text(
                            '管理',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 4),
                        ArchiveGridControl(
                          isGrid: _gridLayout,
                          columns: widget.store.gridColumns,
                          onToggleLayout: () =>
                              setState(() => _gridLayout = !_gridLayout),
                        ),
                      ] else if (_canManage && _managing) ...[
                        if (!_reordering)
                          TextButton(
                            onPressed: () {
                              WenkuHaptics.tap();
                              setState(() {
                                _reordering = true;
                                _sourceFilterKey = null;
                              });
                            },
                            style: TextButton.styleFrom(
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              minimumSize: const Size(0, 34),
                            ),
                            child: const Text(
                              '自定义排序',
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        TextButton(
                          onPressed: _exitManage,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            minimumSize: const Size(0, 34),
                          ),
                          child: const Text(
                            '完成',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(width: 10),
                        ArchiveGridControl(
                          isGrid: _gridLayout,
                          columns: widget.store.gridColumns,
                          onToggleLayout: () =>
                              setState(() => _gridLayout = !_gridLayout),
                        ),
                      ],
                    ],
                  ),
                ),

                if (!_reordering) _buildSourceFilterBar(context),

                // Main content
                Expanded(
                  child: visible.isEmpty
                      ? Center(
                          child: Text(
                            '暂无书籍',
                            style: TextStyle(
                              fontSize: 13.5,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        )
                      : _reordering
                          ? ReorderableListView.builder(
                              padding: const EdgeInsets.fromLTRB(20, 6, 20, 40),
                              buildDefaultDragHandles: false,
                              itemCount: _entries.length,
                              onReorder: _onReorder,
                              itemBuilder: (context, idx) {
                                final e = _entries[idx];
                                final pinned = _isPinned(e.comic.uniqueKey);
                                return Column(
                                  key: ValueKey('reorder::${e.comic.uniqueKey}'),
                                  children: [
                                    Padding(
                                      padding: const EdgeInsets.symmetric(
                                        vertical: 10,
                                      ),
                                      child: Row(
                                        children: [
                                          SizedBox(
                                            width: 26,
                                            child: Text(
                                              (idx + 1)
                                                  .toString()
                                                  .padLeft(2, '0'),
                                              style: ArchiveDesign.codeStyle(
                                                context,
                                              ),
                                            ),
                                          ),
                                          Expanded(
                                            child: Column(
                                              crossAxisAlignment:
                                                  CrossAxisAlignment.start,
                                              children: [
                                                Row(
                                                  children: [
                                                    if (pinned) ...[
                                                      Icon(
                                                        Icons.push_pin_rounded,
                                                        size: 13,
                                                        color: scheme.primary,
                                                      ),
                                                      const SizedBox(width: 4),
                                                    ],
                                                    Expanded(
                                                      child: Text(
                                                        e.comic.title,
                                                        maxLines: 1,
                                                        overflow: TextOverflow
                                                            .ellipsis,
                                                        style: const TextStyle(
                                                          fontSize: 14.5,
                                                          fontWeight:
                                                              FontWeight.w700,
                                                        ),
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                                const SizedBox(height: 2),
                                                Text(
                                                  _sourceLabel(
                                                      e.comic.sourceKey),
                                                  maxLines: 1,
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                  style: TextStyle(
                                                    fontSize: 11.5,
                                                    color:
                                                        scheme.onSurfaceVariant,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                          ReorderableDelayedDragStartListener(
                                            index: idx,
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.fromLTRB(
                                                12,
                                                6,
                                                4,
                                                6,
                                              ),
                                              child: Icon(
                                                Icons.drag_handle_rounded,
                                                size: 20,
                                                color: scheme.onSurfaceVariant,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    Container(height: 0.65, color: hairline),
                                  ],
                                );
                              },
                            )
                          : CustomScrollView(
                              controller: _scrollCtrl,
                              slivers: [
                                if (_gridLayout)
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                        20, 6, 20, 40),
                                    sliver: SliverGrid(
                                      delegate: SliverChildBuilderDelegate(
                                        (context, idx) {
                                          if (idx >= visible.length) {
                                            return const Center(
                                              child: SizedBox(
                                                width: 20,
                                                height: 20,
                                                child:
                                                    CircularProgressIndicator(
                                                  strokeWidth: 2,
                                                ),
                                              ),
                                            );
                                          }
                                          final e = visible[idx];
                                          final key = e.comic.uniqueKey;
                                          final selected =
                                              _selectedKeys.contains(key);
                                          final pinned = _isPinned(key);
                                          return Stack(
                                            children: [
                                              ComicCoverCard(
                                                comic: e.comic,
                                                heroPrefix:
                                                    '${widget.heroPrefix}_grid',
                                                badge: pinned ? '置顶' : null,
                                                progressText: e.progressText,
                                                onTap: _managing
                                                    ? () => _toggleSelect(key)
                                                    : e.onTap,
                                                onLongPress: _canManage
                                                    ? () => _enterManage(
                                                          initialSelectKey: key,
                                                        )
                                                    : e.onLongPress,
                                              ),
                                              if (_managing)
                                                Positioned(
                                                  top: 6,
                                                  right: 6,
                                                  child: _SelectionBadge(
                                                    selected: selected,
                                                  ),
                                                ),
                                            ],
                                          );
                                        },
                                        childCount: visible.length +
                                            (_loadingMore ? 1 : 0),
                                      ),
                                      gridDelegate:
                                          SliverGridDelegateWithFixedCrossAxisCount(
                                        crossAxisCount:
                                            widget.store.gridColumns,
                                        mainAxisSpacing: 16,
                                        crossAxisSpacing: 12,
                                        childAspectRatio: 0.56,
                                      ),
                                    ),
                                  )
                                else
                                  SliverPadding(
                                    padding: const EdgeInsets.fromLTRB(
                                        20, 0, 20, 40),
                                    sliver: SliverList(
                                      delegate: SliverChildBuilderDelegate(
                                        (context, idx) {
                                          if (idx >= visible.length) {
                                            return const Padding(
                                              padding: EdgeInsets.symmetric(
                                                  vertical: 20),
                                              child: Center(
                                                child: SizedBox(
                                                  width: 20,
                                                  height: 20,
                                                  child:
                                                      CircularProgressIndicator(
                                                    strokeWidth: 2,
                                                  ),
                                                ),
                                              ),
                                            );
                                          }
                                          final e = visible[idx];
                                          final key = e.comic.uniqueKey;
                                          final selected =
                                              _selectedKeys.contains(key);
                                          final pinned = _isPinned(key);
                                          final row = ComicArchiveListRow(
                                            comic: e.comic,
                                            heroPrefix:
                                                '${widget.heroPrefix}_list',
                                            subtitleOverride: pinned
                                                ? '置顶 · ${e.subtitleOverride ?? e.comic.subtitle}'
                                                : e.subtitleOverride,
                                            showSource: widget.showSource,
                                            onTap: _managing
                                                ? () => _toggleSelect(key)
                                                : e.onTap,
                                            onLongPress: _canManage
                                                ? () => _enterManage(
                                                      initialSelectKey: key,
                                                    )
                                                : e.onLongPress,
                                          );
                                          if (!_managing) return row;
                                          return Row(
                                            children: [
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                  right: 10,
                                                ),
                                                child: _SelectionBadge(
                                                  selected: selected,
                                                ),
                                              ),
                                              Expanded(child: row),
                                            ],
                                          );
                                        },
                                        childCount: visible.length +
                                            (_loadingMore ? 1 : 0),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                ),

                if (_managing && !_reordering) _buildManageBottomBar(context),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class _SelectionBadge extends StatelessWidget {
  const _SelectionBadge({required this.selected});

  final bool selected;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: 22,
      height: 22,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: selected ? scheme.primary : scheme.surface.withValues(alpha: 0.9),
        border: Border.all(
          color: selected ? scheme.primary : scheme.outline,
          width: 1.4,
        ),
      ),
      child: selected
          ? Icon(Icons.check_rounded, size: 14, color: scheme.onPrimary)
          : null,
    );
  }
}

class _ManageActionButton extends StatelessWidget {
  const _ManageActionButton({
    required this.icon,
    required this.label,
    required this.enabled,
    required this.onTap,
    this.destructive = false,
  });

  final IconData icon;
  final String label;
  final bool enabled;
  final VoidCallback onTap;
  final bool destructive;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final fg = !enabled
        ? scheme.onSurfaceVariant.withValues(alpha: 0.42)
        : (destructive ? scheme.error : scheme.onSurface);
    final bg = destructive && enabled
        ? scheme.error.withValues(alpha: 0.1)
        : scheme.surfaceContainerHigh.withValues(alpha: enabled ? 0.9 : 0.45);
    return InkWell(
      onTap: enabled ? onTap : null,
      borderRadius: BorderRadius.circular(10),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
        decoration: BoxDecoration(
          color: bg,
          borderRadius: BorderRadius.circular(10),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, size: 17, color: fg),
            const SizedBox(height: 3),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: fg,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
