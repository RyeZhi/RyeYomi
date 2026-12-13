import 'dart:async';

import 'package:flutter/material.dart';

import '../theme/archive_icons.dart';
import '../theme/archive_theme.dart';
import '../widgets/comic_image.dart';
import 'comic_models.dart';
import 'comic_source_manager.dart';
import 'library_store.dart';

class _ScoredCandidate {
  const _ScoredCandidate({
    required this.comic,
    required this.sourceName,
    required this.score,
  });

  final ComicSummary comic;
  final String sourceName;
  final int score;
}

class _BatchItemResult {
  _BatchItemResult({
    required this.original,
    required this.candidates,
    required this.selected,
  });

  final ComicSummary original;
  final List<_ScoredCandidate> candidates;
  bool selected;
  int selectedIndex = 0;

  bool get hasMatch => candidates.isNotEmpty;
  _ScoredCandidate? get chosen =>
      hasMatch ? candidates[selectedIndex.clamp(0, candidates.length - 1)] : null;
}

class SourceMigrator {
  SourceMigrator._();

  static String _normTitle(String s) {
    return s
        .toLowerCase()
        .replaceAll(RegExp(r'[\s\-_·・:：,，.。!！?？()（）\[\]【】《》「」『』~～]'), '');
  }

  static int _scoreMatch(String query, String candidate) {
    final q = _normTitle(query);
    final c = _normTitle(candidate);
    if (q.isEmpty || c.isEmpty) return 0;
    if (q == c) return 100;
    if (c.contains(q) || q.contains(c)) {
      final ratio = (q.length < c.length ? q.length / c.length : c.length / q.length);
      return (70 + ratio * 25).round();
    }
    final qChars = q.runes.toSet();
    final cChars = c.runes.toSet();
    final overlap = qChars.intersection(cChars).length;
    if (overlap == 0) return 0;
    final union = qChars.union(cChars).length;
    return ((overlap / union) * 65).round();
  }

  static int? _extractChapterNumber(String title) {
    final m = RegExp(r'(\d+)').firstMatch(title);
    if (m == null) return null;
    return int.tryParse(m.group(1)!);
  }

  static Future<List<_ScoredCandidate>> _searchCandidates(
    ComicSummary original,
    List<ComicSourceMeta> targetSources,
  ) async {
    final all = <_ScoredCandidate>[];
    final futures = targetSources.map((src) async {
      if (src.key == original.sourceKey) return;
      try {
        final page = await ComicSourceManager.instance
            .search(src.key, original.title, 1)
            .timeout(const Duration(seconds: 9));
        for (final item in page.comics.take(8)) {
          final score = _scoreMatch(original.title, item.title);
          if (score >= 25) {
            all.add(_ScoredCandidate(
              comic: item,
              sourceName: src.name,
              score: score,
            ));
          }
        }
      } catch (_) {}
    });
    await Future.wait(futures);
    all.sort((a, b) => b.score.compareTo(a.score));
    // Keep at most 12 best candidates
    return all.take(12).toList();
  }

  static Future<void> _executeSingleMigration(
    LibraryStore store,
    ComicSummary original,
    ComicSummary target, {
    required bool keepOld,
  }) async {
    final oldRec = store.recordFor(original.uniqueKey);
    String? matchedChapterId;
    String? matchedChapterTitle = oldRec?.lastChapterTitle;
    int? matchedChapterIndex = oldRec?.lastChapterIndex;
    final int? matchedPageIndex = oldRec?.lastPageIndex;
    final int? matchedTotalPages = oldRec?.totalPages;

    if (oldRec != null &&
        (oldRec.lastChapterTitle.isNotEmpty ||
            oldRec.lastChapterIndex > 0 ||
            oldRec.lastPageIndex > 0)) {
      try {
        final detail = await ComicSourceManager.instance
            .loadComicDetail(target.sourceKey, target.id)
            .timeout(const Duration(seconds: 8));
        if (detail.chapters.isNotEmpty) {
          final oldNorm = _normTitle(oldRec.lastChapterTitle);
          final oldNum = _extractChapterNumber(oldRec.lastChapterTitle);
          var idx = -1;
          if (oldNorm.isNotEmpty) {
            idx = detail.chapters
                .indexWhere((c) => _normTitle(c.title) == oldNorm);
          }
          if (idx < 0 && oldNum != null) {
            idx = detail.chapters
                .indexWhere((c) => _extractChapterNumber(c.title) == oldNum);
          }
          if (idx < 0) {
            idx = oldRec.lastChapterIndex.clamp(0, detail.chapters.length - 1);
          }
          final ch = detail.chapters[idx];
          matchedChapterId = ch.id;
          matchedChapterTitle = ch.title;
          matchedChapterIndex = idx;
        }
      } catch (_) {}
    }

    await store.migrateShelfComic(
      oldUniqueKey: original.uniqueKey,
      newComic: target,
      keepOld: keepOld,
      chapterId: matchedChapterId,
      chapterTitle: matchedChapterTitle,
      chapterIndex: matchedChapterIndex,
      pageIndex: matchedPageIndex,
      totalPages: matchedTotalPages,
    );
  }

  /// Single-book source switch bottom sheet.
  /// Returns the newly migrated [ComicSummary] if switched, or null if cancelled.
  static Future<ComicSummary?> showSingleSwitchSheet(
    BuildContext context,
    LibraryStore store,
    ComicSummary original,
  ) async {
    final otherSources = ComicSourceManager.instance.sources
        .where((s) => s.key != original.sourceKey)
        .toList();
    if (otherSources.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('当前没有其他已安装的漫画源可切换')),
      );
      return null;
    }

    return showModalBottomSheet<ComicSummary>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _SingleSwitchSheetBody(
        store: store,
        original: original,
        otherSources: otherSources,
      ),
    );
  }

  /// Batch source migration bottom sheet for a list of shelf comics.
  /// Returns the count of migrated comics (0 if cancelled).
  static Future<int> showBatchMigrateSheet(
    BuildContext context,
    LibraryStore store,
    List<ComicSummary> comics,
  ) async {
    final onlineComics = comics.where((c) => !c.isLocal).toList();
    if (onlineComics.isEmpty) return 0;

    final allSources = ComicSourceManager.instance.sources;
    if (allSources.length < 2) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('至少需要安装 2 个漫画源才能进行批量换源')),
      );
      return 0;
    }

    final result = await showModalBottomSheet<int>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).colorScheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) => _BatchMigrateSheetBody(
        store: store,
        comics: onlineComics,
        allSources: allSources,
      ),
    );
    return result ?? 0;
  }
}

class _SingleSwitchSheetBody extends StatefulWidget {
  const _SingleSwitchSheetBody({
    required this.store,
    required this.original,
    required this.otherSources,
  });

  final LibraryStore store;
  final ComicSummary original;
  final List<ComicSourceMeta> otherSources;

  @override
  State<_SingleSwitchSheetBody> createState() => _SingleSwitchSheetBodyState();
}

class _SingleSwitchSheetBodyState extends State<_SingleSwitchSheetBody> {
  bool _searching = true;
  bool _migrating = false;
  bool _keepOld = false;
  List<_ScoredCandidate> _candidates = const [];

  @override
  void initState() {
    super.initState();
    _runSearch();
  }

  Future<void> _runSearch() async {
    final found = await SourceMigrator._searchCandidates(
      widget.original,
      widget.otherSources,
    );
    if (!mounted) return;
    setState(() {
      _candidates = found;
      _searching = false;
    });
  }

  Future<void> _pick(_ScoredCandidate candidate) async {
    if (_migrating) return;
    WenkuHaptics.tap();
    setState(() => _migrating = true);
    await SourceMigrator._executeSingleMigration(
      widget.store,
      widget.original,
      candidate.comic,
      keepOld: _keepOld,
    );
    if (!mounted) return;
    Navigator.pop(context, candidate.comic);
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    final maxH = MediaQuery.of(context).size.height * 0.78;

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
                  Text('SOURCE / MIGRATE', style: ArchiveDesign.codeStyle(context)),
                  const SizedBox(height: 5),
                  Text(
                    '切换漫画源',
                    style: ArchiveDesign.headingStyle(context, size: 19),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '正在跨源匹配「${widget.original.title}」',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 12.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
            Container(height: 0.7, color: hairline),
            if (_searching || _migrating)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 40),
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _migrating
                            ? '正在迁移阅读进度与书架记录...'
                            : '正在搜索 ${widget.otherSources.length} 个漫画源...',
                        style: TextStyle(
                          fontSize: 13,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else if (_candidates.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 32, 20, 32),
                child: Center(
                  child: Text(
                    '其他已安装漫画源中未找到匹配结果，原书保持不变',
                    style: TextStyle(
                      fontSize: 13.5,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              )
            else
              Flexible(
                child: ListView.separated(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                  itemCount: _candidates.length,
                  separatorBuilder: (_, _) =>
                      Container(height: 0.65, color: hairline),
                  itemBuilder: (_, i) {
                    final item = _candidates[i];
                    return InkWell(
                      onTap: () => _pick(item),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 10),
                        child: Row(
                          children: [
                            ClipRRect(
                              borderRadius: BorderRadius.circular(
                                ArchiveDesign.coverRadius,
                              ),
                              child: SizedBox(
                                width: 46,
                                height: 64,
                                child: ComicImage(
                                  sourceKey: item.comic.sourceKey,
                                  urlOrPath: item.comic.cover,
                                  comicId: item.comic.id,
                                  isThumbnail: true,
                                ),
                              ),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 2,
                                    ),
                                    decoration: BoxDecoration(
                                      color: scheme.surfaceContainerHigh,
                                      borderRadius: BorderRadius.circular(4),
                                    ),
                                    child: Text(
                                      item.sourceName,
                                      style: TextStyle(
                                        fontSize: 10.5,
                                        fontWeight: FontWeight.w600,
                                        color: scheme.onSurface,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    item.comic.title,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      fontSize: 14.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                  if (item.comic.subtitle.isNotEmpty) ...[
                                    const SizedBox(height: 2),
                                    Text(
                                      item.comic.subtitle,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: scheme.onSurfaceVariant,
                                      ),
                                    ),
                                  ],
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
                    );
                  },
                ),
              ),
            Container(height: 0.7, color: hairline),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 8, 20, 12),
              child: Row(
                children: [
                  Switch(
                    value: _keepOld,
                    onChanged: _migrating
                        ? null
                        : (v) => setState(() => _keepOld = v),
                  ),
                  const SizedBox(width: 8),
                  Text(
                    '同时保留原书',
                    style: TextStyle(
                      fontSize: 13,
                      color: scheme.onSurface.withValues(alpha: 0.85),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: _migrating ? null : () => Navigator.pop(context),
                    child: const Text('关闭'),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

enum _BatchStage { pickTarget, searching, review, applying }

class _BatchMigrateSheetBody extends StatefulWidget {
  const _BatchMigrateSheetBody({
    required this.store,
    required this.comics,
    required this.allSources,
  });

  final LibraryStore store;
  final List<ComicSummary> comics;
  final List<ComicSourceMeta> allSources;

  @override
  State<_BatchMigrateSheetBody> createState() => _BatchMigrateSheetBodyState();
}

class _BatchMigrateSheetBodyState extends State<_BatchMigrateSheetBody> {
  _BatchStage _stage = _BatchStage.pickTarget;
  String? _targetSourceKey; // null = all other installed sources
  bool _keepOld = false;
  bool _cancelled = false;
  int _doneCount = 0;
  String _currentTitle = '';
  List<_BatchItemResult> _results = [];

  Future<void> _startSearch() async {
    WenkuHaptics.tap();
    final targets = _targetSourceKey == null
        ? widget.allSources
        : widget.allSources.where((s) => s.key == _targetSourceKey).toList();

    setState(() {
      _stage = _BatchStage.searching;
      _doneCount = 0;
      _cancelled = false;
      _results = [];
    });

    final collected = <_BatchItemResult>[];
    for (final comic in widget.comics) {
      if (_cancelled || !mounted) return;
      setState(() => _currentTitle = comic.title);
      final candidates = await SourceMigrator._searchCandidates(comic, targets);
      if (_cancelled || !mounted) return;
      collected.add(_BatchItemResult(
        original: comic,
        candidates: candidates,
        selected: candidates.isNotEmpty,
      ));
      setState(() => _doneCount++);
    }

    if (!mounted) return;
    setState(() {
      _results = collected;
      _stage = _BatchStage.review;
    });
  }

  Future<void> _applyMigration() async {
    final chosen = _results.where((r) => r.selected && r.hasMatch).toList();
    if (chosen.isEmpty) {
      Navigator.pop(context, 0);
      return;
    }
    WenkuHaptics.tap();
    setState(() {
      _stage = _BatchStage.applying;
      _doneCount = 0;
    });
    var migrated = 0;
    for (final item in chosen) {
      if (!mounted) return;
      setState(() => _currentTitle = item.original.title);
      await SourceMigrator._executeSingleMigration(
        widget.store,
        item.original,
        item.chosen!.comic,
        keepOld: _keepOld,
      );
      migrated++;
      if (mounted) setState(() => _doneCount = migrated);
    }
    if (mounted) Navigator.pop(context, migrated);
  }

  Future<void> _pickAlternative(_BatchItemResult item) async {
    final scheme = Theme.of(context).colorScheme;
    final picked = await showModalBottomSheet<int>(
      context: context,
      backgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (ctx) => SafeArea(
        top: false,
        child: ListView.builder(
          shrinkWrap: true,
          padding: const EdgeInsets.fromLTRB(16, 14, 16, 16),
          itemCount: item.candidates.length,
          itemBuilder: (_, idx) {
            final c = item.candidates[idx];
            return ListTile(
              title: Text(c.comic.title, maxLines: 1, overflow: TextOverflow.ellipsis),
              subtitle: Text('${c.sourceName}  ${c.comic.subtitle}'),
              trailing: idx == item.selectedIndex
                  ? Icon(Icons.check, size: 18, color: scheme.primary)
                  : null,
              onTap: () => Navigator.pop(ctx, idx),
            );
          },
        ),
      ),
    );
    if (picked != null && mounted) {
      setState(() {
        item.selectedIndex = picked;
        item.selected = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    final maxH = MediaQuery.of(context).size.height * 0.82;

    final matched = _results.where((r) => r.hasMatch).toList();
    final unmatched = _results.where((r) => !r.hasMatch).toList();
    final selectedCount = matched.where((r) => r.selected).length;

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
                  Text('BATCH / MIGRATE', style: ArchiveDesign.codeStyle(context)),
                  const SizedBox(height: 5),
                  Text(
                    '批量换源（${widget.comics.length} 本）',
                    style: ArchiveDesign.headingStyle(context, size: 19),
                  ),
                ],
              ),
            ),
            Container(height: 0.7, color: hairline),
            if (_stage == _BatchStage.pickTarget) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '选择目标漫画源',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        ArchiveFilterChip(
                          label: '全部其他已装源',
                          selected: _targetSourceKey == null,
                          onTap: () => setState(() => _targetSourceKey = null),
                        ),
                        for (final s in widget.allSources)
                          ArchiveFilterChip(
                            label: s.name,
                            selected: _targetSourceKey == s.key,
                            onTap: () => setState(() => _targetSourceKey = s.key),
                          ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Text(
                      '未在目标源搜到的书籍将自动跳过并保留原样，不会删除。',
                      style: TextStyle(
                        fontSize: 12.5,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Container(height: 0.7, color: hairline),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                child: Row(
                  children: [
                    Switch(
                      value: _keepOld,
                      onChanged: (v) => setState(() => _keepOld = v),
                    ),
                    const SizedBox(width: 8),
                    const Text('同时保留原书', style: TextStyle(fontSize: 13)),
                    const Spacer(),
                    TextButton(
                      onPressed: () => Navigator.pop(context, 0),
                      child: const Text('取消'),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: _startSearch,
                      child: const Text('开始匹配'),
                    ),
                  ],
                ),
              ),
            ] else if (_stage == _BatchStage.searching ||
                _stage == _BatchStage.applying) ...[
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 28, 20, 28),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    LinearProgressIndicator(
                      value: widget.comics.isEmpty
                          ? null
                          : _doneCount /
                              (_stage == _BatchStage.searching
                                  ? widget.comics.length
                                  : matched.where((r) => r.selected).length.clamp(1, 9999)),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      _stage == _BatchStage.searching
                          ? '正在跨源匹配（$_doneCount / ${widget.comics.length}）：$_currentTitle'
                          : '正在迁移进度与书架（$_doneCount）：$_currentTitle',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 13.5,
                        color: scheme.onSurface,
                      ),
                    ),
                    if (_stage == _BatchStage.searching) ...[
                      const SizedBox(height: 16),
                      Align(
                        alignment: Alignment.centerRight,
                        child: TextButton(
                          onPressed: () {
                            _cancelled = true;
                            Navigator.pop(context, 0);
                          },
                          child: const Text('取消匹配'),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ] else ...[
              // Review checklist stage
              Flexible(
                child: ListView(
                  shrinkWrap: true,
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  children: [
                    if (matched.isNotEmpty) ...[
                      Text(
                        '匹配成功（${matched.length} 本 · 默认全选，可取消或切换候选）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 8),
                      for (final item in matched) ...[
                        InkWell(
                          onTap: () =>
                              setState(() => item.selected = !item.selected),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 8),
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Checkbox(
                                  value: item.selected,
                                  onChanged: (v) => setState(
                                    () => item.selected = v ?? false,
                                  ),
                                  visualDensity: VisualDensity.compact,
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.original.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 14,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        '→ [${item.chosen!.sourceName}] ${item.chosen!.comic.title}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 12.5,
                                          color: scheme.onSurfaceVariant,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (item.candidates.length > 1)
                                  TextButton(
                                    onPressed: () => _pickAlternative(item),
                                    style: TextButton.styleFrom(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 8,
                                      ),
                                      minimumSize: const Size(0, 32),
                                    ),
                                    child: Text(
                                      '换候选(${item.candidates.length})',
                                      style: const TextStyle(fontSize: 12),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        Container(height: 0.65, color: hairline),
                      ],
                    ],
                    if (unmatched.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        '未找到替代源（${unmatched.length} 本 · 已自动跳过，保留原书）',
                        style: TextStyle(
                          fontSize: 12.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      const SizedBox(height: 6),
                      for (final item in unmatched)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 5),
                          child: Text(
                            '• ${item.original.title}',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: scheme.onSurfaceVariant.withValues(
                                alpha: 0.75,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              Container(height: 0.7, color: hairline),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 14),
                child: Row(
                  children: [
                    TextButton(
                      onPressed: () => Navigator.pop(context, 0),
                      child: const Text('取消'),
                    ),
                    const Spacer(),
                    FilledButton(
                      onPressed: selectedCount == 0 ? null : _applyMigration,
                      child: Text('确认迁移（$selectedCount 本）'),
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
