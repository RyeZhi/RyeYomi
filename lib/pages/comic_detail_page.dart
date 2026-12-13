import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../engine/download_manager.dart';
import '../engine/library_store.dart';
import '../engine/source_migrator.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import '../widgets/comic_image.dart';
import 'comic_reader_page.dart';

class ComicDetailPage extends StatefulWidget {
  const ComicDetailPage({
    super.key,
    required this.store,
    required this.summary,
    this.heroPrefix = 'cover',
  });

  final LibraryStore store;
  final ComicSummary summary;
  final String heroPrefix;

  @override
  State<ComicDetailPage> createState() => _ComicDetailPageState();
}

class _ComicDetailPageState extends State<ComicDetailPage> {
  ComicDetail? _detail;
  bool _loading = true;
  String? _error;
  bool _reversed = false;

  @override
  void initState() {
    super.initState();
    DownloadManager.instance.addListener(_onDownloadChanged);
    _load();
  }

  @override
  void dispose() {
    DownloadManager.instance.removeListener(_onDownloadChanged);
    super.dispose();
  }

  void _onDownloadChanged() {
    if (mounted) setState(() {});
  }

  void _openDownloadSheet() {
    final detail = _detail;
    if (detail == null || detail.chapters.isEmpty) return;
    WenkuHaptics.tap();
    showArchiveSheet<void>(
      context: context,
      builder: (_) => _DownloadChaptersSheet(
        comic: detail.toSummary(),
        chapters: detail.chapters,
      ),
    );
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final d = await ComicSourceManager.instance
          .loadComicDetail(widget.summary.sourceKey, widget.summary.id)
          .timeout(const Duration(seconds: 12));
      if (!mounted) return;
      setState(() {
        _detail = d;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      // Offline / unreachable fallback: show downloaded chapters seamlessly
      final offlineFallback = DownloadManager.instance.buildOfflineDetail(
        widget.summary.sourceKey,
        widget.summary.id,
      );
      if (offlineFallback != null) {
        setState(() {
          _detail = offlineFallback;
          _loading = false;
          _error = null;
        });
      } else if (_detail != null) {
        setState(() => _loading = false);
      } else {
        setState(() {
          _loading = false;
          _error = e.toString();
        });
      }
    }
  }

  void _openChapter(int index, {int startPage = 0}) {
    final detail = _detail;
    if (detail == null || detail.chapters.isEmpty) return;
    Navigator.of(context).push(
      archiveRoute(
        ComicReaderPage(
          store: widget.store,
          comic: detail.toSummary(),
          chapters: detail.chapters,
          initialChapterIndex: index,
          initialPageIndex: startPage,
        ),
        fadeOnly: true,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final detail = _detail;
    final summary = detail?.toSummary() ?? widget.summary;
    final inShelf = widget.store.isInShelf(summary.uniqueKey);
    final record = widget.store.recordFor(summary.uniqueKey);
    final chapters = detail?.chapters ?? const <ComicChapter>[];
    final displayChapters = _reversed ? chapters.reversed.toList() : chapters;

    return Scaffold(
      appBar: AppBar(
        title: Text(
          ArchiveDesign.comicCode(summary.id),
          style: ArchiveDesign.codeStyle(context),
        ),
        actions: [
          if (chapters.isNotEmpty)
            IconButton(
              tooltip: '下载到本地',
              icon: const Icon(Icons.download_outlined),
              onPressed: _openDownloadSheet,
            ),
          IconButton(
            tooltip: inShelf ? '移出书架' : '加入书架',
            icon: Icon(
              inShelf
                  ? Icons.bookmark_rounded
                  : Icons.bookmark_border_rounded,
            ),
            onPressed: () {
              WenkuHaptics.light();
              widget.store.toggleFavorite(summary);
              setState(() {});
            },
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(18, 6, 18, 40),
          children: [
            // Archival header card
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Hero(
                  tag: '${widget.heroPrefix}::${summary.uniqueKey}',
                  child: Container(
                    width: 112,
                    height: 156,
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(ArchiveDesign.coverRadius),
                      border: Border.all(
                        color: ArchiveDesign.hairlineOf(context),
                        width: 0.8,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.circular(ArchiveDesign.coverRadius),
                      child: ComicImage(
                        sourceKey: summary.sourceKey,
                        urlOrPath: summary.cover,
                        comicId: summary.id,
                        isThumbnail: true,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        summary.title,
                        style: ArchiveDesign.headingStyle(context, size: 20),
                      ),
                      if (summary.subtitle.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          summary.subtitle,
                          style: TextStyle(
                            fontSize: 13,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                      const SizedBox(height: 10),
                      InkWell(
                        borderRadius: BorderRadius.circular(4),
                        onTap: summary.isLocal
                            ? null
                            : () async {
                                final switched =
                                    await SourceMigrator.showSingleSwitchSheet(
                                  context,
                                  widget.store,
                                  summary,
                                );
                                if (switched != null && context.mounted) {
                                  ScaffoldMessenger.of(context).showSnackBar(
                                    SnackBar(
                                      content: Text(
                                        '已切换至 ${ComicSourceManager.instance.find(switched.sourceKey)?.name ?? switched.sourceKey}',
                                      ),
                                    ),
                                  );
                                  Navigator.of(context).pushReplacement(
                                    archiveRoute(
                                      ComicDetailPage(
                                        store: widget.store,
                                        summary: switched,
                                        heroPrefix: widget.heroPrefix,
                                      ),
                                    ),
                                  );
                                }
                              },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainer,
                            borderRadius: BorderRadius.circular(4),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                ComicSourceManager.instance
                                        .find(summary.sourceKey)
                                        ?.name ??
                                    summary.sourceKey,
                                style: ArchiveDesign.codeStyle(context),
                              ),
                              if (!summary.isLocal) ...[
                                const SizedBox(width: 5),
                                Icon(
                                  Icons.swap_horiz_rounded,
                                  size: 13,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (detail != null && detail.updateTime.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        Text(
                          '更新：${detail.updateTime}',
                          style: TextStyle(
                            fontSize: 11.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            // Primary CTA buttons
            Row(
              children: [
                Expanded(
                  child: FilledButton.icon(
                    style: FilledButton.styleFrom(
                      padding: const EdgeInsets.symmetric(vertical: 13),
                      shape: RoundedRectangleBorder(
                        borderRadius:
                            BorderRadius.circular(ArchiveDesign.panelRadius),
                      ),
                    ),
                    onPressed: chapters.isEmpty
                        ? null
                        : () {
                            if (record != null) {
                              var targetIdx = -1;
                              if (record.lastChapterId.isNotEmpty) {
                                targetIdx = chapters.indexWhere(
                                  (c) => c.id == record.lastChapterId,
                                );
                              }
                              if (targetIdx < 0 &&
                                  record.lastChapterIndex >= 0 &&
                                  record.lastChapterIndex < chapters.length) {
                                targetIdx = record.lastChapterIndex;
                              }
                              if (targetIdx >= 0) {
                                _openChapter(
                                  targetIdx,
                                  startPage: record.lastPageIndex,
                                );
                                return;
                              }
                            }
                            _openChapter(0);
                          },
                    icon: const Icon(Icons.menu_book_rounded, size: 18),
                    label: Text(
                      record != null && record.lastChapterTitle.isNotEmpty
                          ? (record.lastPageIndex > 0
                              ? '继续阅读 · ${record.lastChapterTitle} P${record.lastPageIndex + 1}'
                              : '继续阅读 · ${record.lastChapterTitle}')
                          : '开始阅读',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 13,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius:
                          BorderRadius.circular(ArchiveDesign.panelRadius),
                    ),
                  ),
                  onPressed: () {
                    WenkuHaptics.light();
                    widget.store.toggleFavorite(summary);
                    setState(() {});
                  },
                  icon: Icon(
                    inShelf ? Icons.check_rounded : Icons.add_rounded,
                    size: 18,
                  ),
                  label: Text(inShelf ? '已在书架' : '收藏'),
                ),
              ],
            ),
            if (_loading) ...[
              const SizedBox(height: 40),
              const Center(child: CircularProgressIndicator(strokeWidth: 2)),
            ] else if (_error != null) ...[
              const SizedBox(height: 28),
              Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: scheme.errorContainer.withValues(alpha: 0.4),
                  borderRadius:
                      BorderRadius.circular(ArchiveDesign.panelRadius),
                ),
                child: Column(
                  children: [
                    Text(
                      '加载详情失败：$_error',
                      style: TextStyle(fontSize: 12.5, color: scheme.error),
                    ),
                    const SizedBox(height: 10),
                    TextButton(onPressed: _load, child: const Text('重试')),
                  ],
                ),
              ),
            ] else if (detail != null) ...[
              if (detail.tags.isNotEmpty) ...[
                const SizedBox(height: 18),
                Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  children: detail.tags.values
                      .expand((e) => e)
                      .take(16)
                      .map(
                        (tag) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 4,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surface,
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: ArchiveDesign.hairlineOf(context),
                              width: 0.7,
                            ),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 11,
                              color: scheme.onSurfaceVariant,
                            ),
                          ),
                        ),
                      )
                      .toList(),
                ),
              ],
              if (detail.description.trim().isNotEmpty) ...[
                const SizedBox(height: 18),
                Text(
                  detail.description.trim(),
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.6,
                    color: scheme.onSurface.withValues(alpha: 0.86),
                  ),
                ),
              ],
              const SizedBox(height: 22),
              Row(
                children: [
                  Text(
                    '章节目录',
                    style: ArchiveDesign.headingStyle(context, size: 17),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '${chapters.length} EP',
                    style: ArchiveDesign.codeStyle(context),
                  ),
                  const Spacer(),
                  TextButton.icon(
                    onPressed: () {
                      WenkuHaptics.tap();
                      setState(() => _reversed = !_reversed);
                    },
                    icon: Icon(
                      _reversed
                          ? Icons.arrow_upward_rounded
                          : Icons.arrow_downward_rounded,
                      size: 16,
                    ),
                    label: Text(_reversed ? '倒序' : '正序',
                        style: const TextStyle(fontSize: 12)),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              GridView.builder(
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: 3,
                  mainAxisSpacing: 8,
                  crossAxisSpacing: 8,
                  childAspectRatio: 2.6,
                ),
                itemCount: displayChapters.length,
                itemBuilder: (_, idx) {
                  final ch = displayChapters[idx];
                  final realIdx =
                      _reversed ? (chapters.length - 1 - idx) : idx;
                  final isCurrent =
                      record != null && record.lastChapterId == ch.id;
                  final isDownloaded = DownloadManager.instance
                      .isChapterDownloaded(summary.sourceKey, summary.id, ch.id);
                  return InkWell(
                    borderRadius:
                        BorderRadius.circular(ArchiveDesign.panelRadius),
                    onTap: () {
                      WenkuHaptics.tap();
                      _openChapter(realIdx);
                    },
                    child: Container(
                      alignment: Alignment.center,
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      decoration: BoxDecoration(
                        color: isCurrent
                            ? scheme.primary.withValues(alpha: 0.12)
                            : scheme.surface,
                        borderRadius:
                            BorderRadius.circular(ArchiveDesign.panelRadius),
                        border: Border.all(
                          color: isCurrent
                              ? scheme.primary
                              : ArchiveDesign.hairlineOf(context),
                          width: isCurrent ? 1.1 : 0.7,
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          if (isDownloaded) ...[
                            Icon(
                              Icons.download_done_rounded,
                              size: 13,
                              color: isCurrent
                                  ? scheme.primary
                                  : scheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 3),
                          ],
                          Flexible(
                            child: Text(
                              ch.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: isCurrent
                                    ? FontWeight.w700
                                    : FontWeight.w500,
                                color: isCurrent
                                    ? scheme.primary
                                    : scheme.onSurface,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ],
          ],
        ),
      ),
    );
  }
}

class _DownloadChaptersSheet extends StatefulWidget {
  const _DownloadChaptersSheet({
    required this.comic,
    required this.chapters,
  });

  final ComicSummary comic;
  final List<ComicChapter> chapters;

  @override
  State<_DownloadChaptersSheet> createState() => _DownloadChaptersSheetState();
}

class _DownloadChaptersSheetState extends State<_DownloadChaptersSheet> {
  static const _nativeChannel = MethodChannel('org.wenkucomic/reader_native');
  final Set<String> _selectedIds = {};
  bool _exportingCbz = false;

  Future<void> _exportCbz() async {
    WenkuHaptics.tap();
    setState(() => _exportingCbz = true);
    final messenger = ScaffoldMessenger.of(context);
    try {
      final tmpFile = await DownloadManager.instance.buildCbzArchive(
        widget.comic.sourceKey,
        widget.comic.id,
      );
      final safeName = widget.comic.title
          .replaceAll(RegExp(r'[\\/:*?"<>|]'), '_')
          .trim();
      final saved = await _nativeChannel.invokeMethod<bool>(
        'exportBinaryFile',
        {
          'fileName': '${safeName.isEmpty ? 'comic' : safeName}.cbz',
          'sourcePath': tmpFile.path,
          'mimeType': 'application/vnd.comicbook+zip',
        },
      );
      if (tmpFile.existsSync()) {
        await tmpFile.delete();
      }
      if (saved == true) {
        messenger.showSnackBar(
          SnackBar(content: Text('已导出 CBZ：${widget.comic.title}.cbz')),
        );
      }
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('导出 CBZ 失败：$e')));
    } finally {
      if (mounted) setState(() => _exportingCbz = false);
    }
  }

  bool _isSelectable(ComicChapter ch) {
    final dm = DownloadManager.instance;
    return !dm.isChapterDownloaded(
          widget.comic.sourceKey,
          widget.comic.id,
          ch.id,
        ) &&
        !dm.isChapterDownloading(
          widget.comic.sourceKey,
          widget.comic.id,
          ch.id,
        );
  }

  void _selectAll() {
    WenkuHaptics.tap();
    setState(() {
      for (final ch in widget.chapters) {
        if (_isSelectable(ch)) _selectedIds.add(ch.id);
      }
    });
  }

  void _invertSelection() {
    WenkuHaptics.tap();
    setState(() {
      for (final ch in widget.chapters) {
        if (!_isSelectable(ch)) {
          _selectedIds.remove(ch.id);
          continue;
        }
        if (!_selectedIds.remove(ch.id)) {
          _selectedIds.add(ch.id);
        }
      }
    });
  }

  Future<void> _downloadSelected() async {
    final targets = widget.chapters
        .where((c) => _selectedIds.contains(c.id) && _isSelectable(c))
        .toList();
    if (targets.isEmpty) return;
    WenkuHaptics.light();
    setState(() => _selectedIds.clear());
    final messenger = ScaffoldMessenger.of(context);
    final res = await DownloadManager.instance.downloadChapters(
      comic: widget.comic,
      chapters: targets,
    );
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          res.failed.isEmpty
              ? '下载完成：共 ${res.ok} 话，已存入「本地」可离线观看'
              : '下载完成：成功 ${res.ok} 话，失败 ${res.failed.length} 话',
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dm = DownloadManager.instance;

    return ListenableBuilder(
      listenable: dm,
      builder: (context, _) {
        final downloadedCount =
            dm.downloadedChapterCount(widget.comic.sourceKey, widget.comic.id);
        final isDownloadingThis =
            dm.isComicDownloading(widget.comic.sourceKey, widget.comic.id);
        // Prune any ids that finished or started downloading
        _selectedIds.removeWhere(
          (id) =>
              dm.isChapterDownloaded(
                widget.comic.sourceKey,
                widget.comic.id,
                id,
              ) ||
              dm.isChapterDownloading(
                widget.comic.sourceKey,
                widget.comic.id,
                id,
              ),
        );

        return DraggableScrollableSheet(
          initialChildSize: 0.76,
          maxChildSize: 0.92,
          minChildSize: 0.45,
          builder: (_, scrollCtrl) => Container(
            decoration: BoxDecoration(
              color: scheme.surface,
              borderRadius:
                  const BorderRadius.vertical(top: Radius.circular(18)),
            ),
            child: Column(
              children: [
                const SizedBox(height: 10),
                Container(
                  width: 36,
                  height: 4,
                  decoration: BoxDecoration(
                    color: scheme.outlineVariant,
                    borderRadius: BorderRadius.circular(2),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 6),
                  child: Row(
                    children: [
                      Text(
                        '离线下载管理',
                        style: ArchiveDesign.headingStyle(context, size: 18),
                      ),
                      const Spacer(),
                      Text(
                        '已下载 $downloadedCount / ${widget.chapters.length}',
                        style: ArchiveDesign.codeStyle(context),
                      ),
                    ],
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 0, 16, 6),
                  child: Row(
                    children: [
                      TextButton.icon(
                        onPressed: _selectAll,
                        icon: const Icon(Icons.select_all_rounded, size: 16),
                        label: const Text('全选未下'),
                      ),
                      TextButton.icon(
                        onPressed: _invertSelection,
                        icon: const Icon(Icons.flip_rounded, size: 16),
                        label: const Text('反选'),
                      ),
                      TextButton(
                        onPressed: _selectedIds.isEmpty
                            ? null
                            : () => setState(() => _selectedIds.clear()),
                        child: const Text('清空'),
                      ),
                      const Spacer(),
                      if (downloadedCount > 0 && !isDownloadingThis) ...[
                        TextButton(
                          onPressed: _exportingCbz ? null : _exportCbz,
                          child: Text(_exportingCbz ? '打包中...' : '导出CBZ'),
                        ),
                        TextButton(
                          onPressed: _exportingCbz
                              ? null
                              : () async {
                                  await dm.deleteComic(
                                    widget.comic.sourceKey,
                                    widget.comic.id,
                                  );
                                },
                          child: const Text('删全本'),
                        ),
                      ],
                    ],
                  ),
                ),
                Divider(height: 1, color: ArchiveDesign.hairlineOf(context)),
                if (dm.isDownloading)
                  Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 10,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          dm.activeStatus.isNotEmpty
                              ? dm.activeStatus
                              : '后台下载进行中...',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        const SizedBox(height: 6),
                        LinearProgressIndicator(
                          value:
                              dm.activeProgress > 0 ? dm.activeProgress : null,
                        ),
                      ],
                    ),
                  ),
                Expanded(
                  child: ListView.separated(
                    controller: scrollCtrl,
                    itemCount: widget.chapters.length,
                    separatorBuilder: (_, _) => Divider(
                      height: 1,
                      color: ArchiveDesign.hairlineOf(context),
                    ),
                    itemBuilder: (_, idx) {
                      final ch = widget.chapters[idx];
                      final isDown = dm.isChapterDownloaded(
                        widget.comic.sourceKey,
                        widget.comic.id,
                        ch.id,
                      );
                      final isRunning = dm.isChapterDownloading(
                        widget.comic.sourceKey,
                        widget.comic.id,
                        ch.id,
                      );
                      if (isDown) {
                        return ListTile(
                          leading: Icon(
                            Icons.download_done_rounded,
                            size: 20,
                            color: scheme.primary,
                          ),
                          title: Text(
                            ch.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                '已下载',
                                style: ArchiveDesign.codeStyle(
                                  context,
                                  color: scheme.primary,
                                ),
                              ),
                              IconButton(
                                tooltip: '删除本话缓存',
                                icon: Icon(
                                  Icons.delete_outline_rounded,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                                onPressed: () async {
                                  WenkuHaptics.tap();
                                  await dm.deleteChapter(
                                    widget.comic.sourceKey,
                                    widget.comic.id,
                                    ch.id,
                                  );
                                },
                              ),
                            ],
                          ),
                        );
                      }
                      if (isRunning) {
                        return ListTile(
                          leading: const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                          title: Text(
                            ch.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: 14),
                          ),
                          trailing: Text(
                            '下载中',
                            style: ArchiveDesign.codeStyle(context),
                          ),
                        );
                      }
                      return CheckboxListTile(
                        value: _selectedIds.contains(ch.id),
                        controlAffinity: ListTileControlAffinity.leading,
                        onChanged: (v) {
                          WenkuHaptics.tap();
                          setState(() {
                            if (v == true) {
                              _selectedIds.add(ch.id);
                            } else {
                              _selectedIds.remove(ch.id);
                            }
                          });
                        },
                        title: Text(
                          ch.title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 14),
                        ),
                      );
                    },
                  ),
                ),
                Divider(height: 1, color: ArchiveDesign.hairlineOf(context)),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 12),
                    child: SizedBox(
                      width: double.infinity,
                      height: 44,
                      child: FilledButton(
                        onPressed:
                            _selectedIds.isEmpty ? null : _downloadSelected,
                        child: Text(
                          _selectedIds.isEmpty
                              ? (isDownloadingThis ? '后台下载中...' : '请选择要下载的章节')
                              : '下载所选 (${_selectedIds.length} 话)',
                        ),
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
