import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../engine/cover_cache.dart';
import '../engine/library_store.dart';
import '../engine/showcase_demo.dart';
import '../engine/update_checker.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import '../widgets/comic_image.dart';
import 'comic_detail_page.dart';
import 'comic_reader_page.dart';
import 'novel_reader_page.dart';

/// 1. 漫画源管理独立子页
class ComicSourcesSubPage extends StatefulWidget {
  const ComicSourcesSubPage({super.key});

  @override
  State<ComicSourcesSubPage> createState() => _ComicSourcesSubPageState();
}

class _ComicSourcesSubPageState extends State<ComicSourcesSubPage> {
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    ComicSourceManager.instance.addListener(_refresh);
  }

  @override
  void dispose() {
    ComicSourceManager.instance.removeListener(_refresh);
    super.dispose();
  }

  void _refresh() {
    if (mounted) setState(() {});
  }

  void _toast(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  Future<void> _importJsFromFile() async {
    WenkuHaptics.tap();
    final file = await openFile(
      acceptedTypeGroups: const [
        XTypeGroup(label: 'Venera 漫画源脚本 (.js)', extensions: ['js']),
      ],
    );
    if (file == null) return;
    setState(() => _busy = true);
    try {
      final code = await File(file.path).readAsString();
      final meta = await ComicSourceManager.instance
          .installFromCode(code, suggestedFileName: file.name);
      _toast('已安装漫画源：${meta.name} (v${meta.version})');
    } catch (e) {
      _toast('导入失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showInstallUrlDialog() async {
    final ctrl = TextEditingController();
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        title: const Text('通过 URL 安装 .js 漫画源'),
        content: TextField(
          controller: ctrl,
          autofocus: true,
          decoration: const InputDecoration(
            hintText: 'https://raw.githubusercontent.com/.../source.js',
            border: OutlineInputBorder(),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('下载并安装'),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;
    setState(() => _busy = true);
    try {
      final meta = await ComicSourceManager.instance.installFromUrl(url);
      _toast('已安装漫画源：${meta.name} (v${meta.version})');
    } catch (e) {
      _toast('安装失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _showPasteCodeDialog() async {
    final ctrl = TextEditingController();
    final code = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        title: const Text('粘贴 Venera JS 源源码'),
        content: SizedBox(
          width: double.maxFinite,
          child: TextField(
            controller: ctrl,
            minLines: 4,
            maxLines: 8,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: const InputDecoration(
              hintText: 'class MySource extends ComicSource { ... }',
              border: OutlineInputBorder(),
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text),
            child: const Text('解析并安装'),
          ),
        ],
      ),
    );
    if (code == null || code.trim().isEmpty) return;
    setState(() => _busy = true);
    try {
      final meta = await ComicSourceManager.instance.installFromCode(code);
      _toast('已安装漫画源：${meta.name} (v${meta.version})');
    } catch (e) {
      _toast('解析失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _checkUpdates() async {
    WenkuHaptics.tap();
    setState(() => _busy = true);
    try {
      final count = await ComicSourceManager.instance.checkUpdates();
      if (!mounted) return;
      _toast(count > 0 ? '发现 $count 个漫画源有新版本' : '所有已安装漫画源均已是最新版本');
    } catch (e) {
      _toast('检查更新失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateSingleSource(ComicSourceMeta s) async {
    WenkuHaptics.tap();
    setState(() => _busy = true);
    try {
      final meta = await ComicSourceManager.instance.updateSource(s.key);
      _toast('已更新：${meta.name} (v${meta.version})');
    } catch (e) {
      _toast('更新失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _updateAllSources() async {
    WenkuHaptics.tap();
    setState(() => _busy = true);
    try {
      final res = await ComicSourceManager.instance.updateAllSources();
      if (res.errors.isEmpty) {
        _toast('全部更新完成，共更新 ${res.updated} 个漫画源');
      } else {
        _toast('已更新 ${res.updated} 个，${res.errors.length} 个失败');
      }
    } catch (e) {
      _toast('批量更新失败：$e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _openRemoteIndexSheet() async {
    final ctrl =
        TextEditingController(text: ComicSourceManager.instance.lastIndexUrl);
    final url = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 24),
        contentPadding: const EdgeInsets.fromLTRB(24, 14, 24, 12),
        actionsPadding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
        title: const Text('从源索引仓库批量安装'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              '支持 Venera 标准的 index.json 仓库地址，拉取后支持多选 / 全选 / 反选批量导入：',
              style: TextStyle(fontSize: 12.5, height: 1.45),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ctrl,
              decoration: const InputDecoration(
                isDense: true,
                hintText: 'https://example.com/index.json',
                border: OutlineInputBorder(),
              ),
            ),
            if (!kShowcaseMode) ...[
              const SizedBox(height: 12),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  ActionChip(
                    label: const Text('社区修复源库'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        ctrl.text = ComicSourceManager.defaultIndexUrl,
                  ),
                  ActionChip(
                    label: const Text('Venera 官方库'),
                    visualDensity: VisualDensity.compact,
                    onPressed: () =>
                        ctrl.text = ComicSourceManager.officialIndexUrl,
                  ),
                ],
              ),
            ],
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, ctrl.text.trim()),
            child: const Text('拉取列表'),
          ),
        ],
      ),
    );
    if (url == null || url.isEmpty) return;

    setState(() => _busy = true);
    try {
      final items = await ComicSourceManager.instance.fetchRemoteIndex(url);
      if (!mounted) return;
      setState(() => _busy = false);
      await showArchiveSheet<void>(
        context: context,
        builder: (_) => _RemoteIndexMultiSelectSheet(
          items: items,
          onDoneMessage: _toast,
        ),
      );
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _toast('拉取索引失败：$e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sources = ComicSourceManager.instance.sources;
    final updates = ComicSourceManager.instance.availableUpdates;
    return ArchiveFeaturePage(
      title: '漫画源管理',
      code: 'JS SOURCES · VENERA ENGINE',
      trailing: _busy
          ? const SizedBox(
              width: 18,
              height: 18,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 40),
        children: [
          const ArchiveSectionHeader(
            title: '导入与更新',
            code: 'INSTALL & UPDATE',
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              FilledButton.icon(
                onPressed: _busy ? null : _openRemoteIndexSheet,
                icon: const Icon(Icons.cloud_download_outlined, size: 17),
                label: const Text('仓库批量安装'),
              ),
              OutlinedButton.icon(
                onPressed: (_busy || sources.isEmpty) ? null : _checkUpdates,
                icon: const Icon(Icons.system_update_alt_rounded, size: 17),
                label: const Text('检查更新'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _showInstallUrlDialog,
                icon: const Icon(Icons.link_rounded, size: 17),
                label: const Text('URL 导入'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _importJsFromFile,
                icon: const Icon(Icons.file_open_outlined, size: 17),
                label: const Text('本地 .js'),
              ),
              OutlinedButton.icon(
                onPressed: _busy ? null : _showPasteCodeDialog,
                icon: const Icon(Icons.code_rounded, size: 17),
                label: const Text('粘贴源码'),
              ),
            ],
          ),
          if (updates.isNotEmpty) ...[
            const SizedBox(height: 14),
            ContentPanel(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Icon(Icons.new_releases_outlined,
                      size: 20, color: scheme.primary),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      '发现 ${updates.length} 个漫画源有新版本可更新',
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  FilledButton.tonal(
                    onPressed: _busy ? null : _updateAllSources,
                    child: const Text('全部更新'),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(height: 24),
          ArchiveSectionHeader(
            title: '已安装源',
            code: 'INSTALLED (${sources.length})',
            start: 0.22,
          ),
          const SizedBox(height: 12),
          if (sources.isEmpty)
            ContentPanel(
              child: Text(
                '当前尚未安装任何漫画源。支持直接从仓库多选导入，或导入 Venera 社区标准 .js 源脚本。',
                style: TextStyle(
                  fontSize: 13,
                  height: 1.55,
                  color: scheme.onSurfaceVariant,
                ),
              ),
            )
          else
            ContentPanel(
              padding: EdgeInsets.zero,
              child: Column(
                children: List.generate(sources.length, (i) {
                  final s = sources[i];
                  final avail = updates[s.key];
                  return Column(
                    children: [
                      ListTile(
                        onTap: s.hasSettings
                            ? () => _openSourceSettingsSheet(s)
                            : null,
                        title: Row(
                          children: [
                            Flexible(
                              child: Text(
                                s.name,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontWeight: FontWeight.w700),
                              ),
                            ),
                            if (avail != null) ...[
                              const SizedBox(width: 8),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: scheme.primary.withValues(alpha: 0.12),
                                  borderRadius: BorderRadius.circular(4),
                                ),
                                child: Text(
                                  'NEW v${avail.version}',
                                  style: ArchiveDesign.codeStyle(
                                    context,
                                    color: scheme.primary,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                        subtitle: Text(
                          '${s.key} · v${s.version} · ${s.exploreTitles.length} EXPLORE TABS',
                          style: ArchiveDesign.codeStyle(context),
                        ),
                        trailing: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            if (s.hasSettings)
                              IconButton(
                                tooltip: '源设置',
                                icon: Icon(
                                  Icons.tune_rounded,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _openSourceSettingsSheet(s),
                              ),
                            if (avail != null)
                              TextButton(
                                onPressed: _busy
                                    ? null
                                    : () => _updateSingleSource(s),
                                child: const Text('更新'),
                              )
                            else if (s.url.isNotEmpty)
                              IconButton(
                                tooltip: '从源地址拉取更新',
                                icon: Icon(
                                  Icons.refresh_rounded,
                                  size: 18,
                                  color: scheme.onSurfaceVariant,
                                ),
                                onPressed: _busy
                                    ? null
                                    : () => _updateSingleSource(s),
                              ),
                            IconButton(
                              tooltip: '删除源',
                              icon: ArchiveIcon.symbol(
                                ArchiveSymbol.delete,
                                size: 18,
                                color: scheme.onSurfaceVariant,
                              ),
                              onPressed: _busy
                                  ? null
                                  : () {
                                      WenkuHaptics.medium();
                                      ComicSourceManager.instance
                                          .removeSource(s.key);
                                    },
                            ),
                          ],
                        ),
                      ),
                      if (i < sources.length - 1)
                        Divider(
                          height: 1,
                          color: ArchiveDesign.hairlineOf(context),
                        ),
                    ],
                  );
                }),
              ),
            ),
        ],
      ),
    );
  }

  void _openSourceSettingsSheet(ComicSourceMeta source) {
    WenkuHaptics.tap();
    final defs = ComicSourceManager.instance.getSourceSettingDefs(source.key);
    if (defs.isEmpty) {
      _toast('${source.name} 没有可配置项');
      return;
    }
    var values = ComicSourceManager.instance.getSourceSettingValues(source.key);
    final controllers = <String, TextEditingController>{};
    for (final d in defs) {
      if (d.type == 'input') {
        controllers[d.key] = TextEditingController(
          text: values[d.key]?.toString() ?? '',
        );
      }
    }

    showArchiveSheet<void>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setSheetState) {
          final scheme = Theme.of(ctx).colorScheme;
          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
            child: SafeArea(
              top: false,
              child: Container(
                decoration: BoxDecoration(
                  color: scheme.surface,
                  borderRadius:
                      const BorderRadius.vertical(top: Radius.circular(18)),
                ),
                padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxHeight: MediaQuery.sizeOf(ctx).height * 0.8,
                  ),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Center(
                          child: Container(
                            width: 36,
                            height: 4,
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
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    'SOURCE / SETTINGS',
                                    style: ArchiveDesign.codeStyle(ctx),
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${source.name} · 源设置',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: ArchiveDesign.headingStyle(
                                      ctx,
                                      size: 16.5,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            TextButton(
                              onPressed: () {
                                WenkuHaptics.tap();
                                ComicSourceManager.instance
                                    .resetSourceSettings(source.key);
                                values = ComicSourceManager.instance
                                    .getSourceSettingValues(source.key);
                                for (final d in defs) {
                                  if (d.type == 'input') {
                                    controllers[d.key]?.text =
                                        values[d.key]?.toString() ?? '';
                                  }
                                }
                                setSheetState(() {});
                                _toast('已恢复 ${source.name} 默认配置');
                              },
                              child: const Text('恢复默认'),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        for (final d in defs) ...[
                          if (d.type == 'select') ...[
                            const SizedBox(height: 10),
                            Text(d.title, style: ArchiveDesign.codeStyle(ctx)),
                            const SizedBox(height: 8),
                            Wrap(
                              spacing: 7,
                              runSpacing: 7,
                              children: [
                                for (final opt in d.options)
                                  ArchiveFilterChip(
                                    label: opt.text,
                                    selected:
                                        values[d.key]?.toString() == opt.value,
                                    onTap: () {
                                      ComicSourceManager.instance
                                          .saveSourceSetting(
                                        source.key,
                                        d.key,
                                        opt.value,
                                      );
                                      values[d.key] = opt.value;
                                      setSheetState(() {});
                                      _toast('已更新 ${source.name}「${d.title}」');
                                    },
                                  ),
                              ],
                            ),
                          ] else if (d.type == 'switch') ...[
                            SwitchListTile.adaptive(
                              contentPadding: EdgeInsets.zero,
                              title: Text(
                                d.title,
                                style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              value: values[d.key] == true,
                              onChanged: (v) {
                                WenkuHaptics.tap();
                                ComicSourceManager.instance.saveSourceSetting(
                                  source.key,
                                  d.key,
                                  v,
                                );
                                values[d.key] = v;
                                setSheetState(() {});
                              },
                            ),
                          ] else if (d.type == 'input') ...[
                            const SizedBox(height: 12),
                            Text(d.title, style: ArchiveDesign.codeStyle(ctx)),
                            const SizedBox(height: 6),
                            Row(
                              children: [
                                Expanded(
                                  child: TextField(
                                    controller: controllers[d.key],
                                    decoration: InputDecoration(
                                      isDense: true,
                                      hintText: d.defaultValue?.toString() ??
                                          '请输入${d.title}',
                                      border: const OutlineInputBorder(),
                                    ),
                                    onSubmitted: (v) {
                                      ComicSourceManager.instance
                                          .saveSourceSetting(
                                        source.key,
                                        d.key,
                                        v.trim(),
                                      );
                                      values[d.key] = v.trim();
                                      _toast('已保存 ${source.name}「${d.title}」');
                                    },
                                  ),
                                ),
                                const SizedBox(width: 8),
                                FilledButton.tonal(
                                  onPressed: () {
                                    WenkuHaptics.tap();
                                    final v =
                                        controllers[d.key]?.text.trim() ?? '';
                                    ComicSourceManager.instance
                                        .saveSourceSetting(
                                      source.key,
                                      d.key,
                                      v,
                                    );
                                    values[d.key] = v;
                                    FocusScope.of(ctx).unfocus();
                                    _toast('已保存 ${source.name}「${d.title}」');
                                  },
                                  child: const Text('保存'),
                                ),
                              ],
                            ),
                          ] else if (d.type == 'callback') ...[
                            const SizedBox(height: 12),
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    d.title,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                                OutlinedButton(
                                  onPressed: () async {
                                    WenkuHaptics.tap();
                                    try {
                                      await ComicSourceManager.instance
                                          .invokeSettingCallback(
                                        source.key,
                                        d.key,
                                      );
                                      _toast('已执行 ${source.name}「${d.title}」');
                                    } catch (e) {
                                      _toast('执行失败：$e');
                                    }
                                  },
                                  child: Text(d.buttonText),
                                ),
                              ],
                            ),
                          ],
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    ).whenComplete(() {
      for (final c in controllers.values) {
        c.dispose();
      }
    });
  }
}

class _RemoteIndexMultiSelectSheet extends StatefulWidget {
  const _RemoteIndexMultiSelectSheet({
    required this.items,
    required this.onDoneMessage,
  });

  final List<RemoteSourceIndexItem> items;
  final ValueChanged<String> onDoneMessage;

  @override
  State<_RemoteIndexMultiSelectSheet> createState() =>
      _RemoteIndexMultiSelectSheetState();
}

class _RemoteIndexMultiSelectSheetState
    extends State<_RemoteIndexMultiSelectSheet> {
  final Set<String> _selectedKeys = {};
  final TextEditingController _filterCtrl = TextEditingController();
  bool _installing = false;
  int _doneCount = 0;
  int _totalCount = 0;
  String _currentName = '';

  @override
  void dispose() {
    _filterCtrl.dispose();
    super.dispose();
  }

  List<RemoteSourceIndexItem> get _filteredItems {
    final q = _filterCtrl.text.trim().toLowerCase();
    if (q.isEmpty) return widget.items;
    return widget.items
        .where(
          (e) =>
              e.name.toLowerCase().contains(q) ||
              e.key.toLowerCase().contains(q) ||
              e.description.toLowerCase().contains(q),
        )
        .toList();
  }

  void _selectAll() {
    WenkuHaptics.tap();
    final visible = _filteredItems;
    setState(() {
      for (final item in visible) {
        _selectedKeys.add(item.key);
      }
    });
  }

  void _invertSelection() {
    WenkuHaptics.tap();
    final visible = _filteredItems;
    setState(() {
      for (final item in visible) {
        if (_selectedKeys.contains(item.key)) {
          _selectedKeys.remove(item.key);
        } else {
          _selectedKeys.add(item.key);
        }
      }
    });
  }

  void _clearSelection() {
    WenkuHaptics.tap();
    setState(() => _selectedKeys.clear());
  }

  Future<void> _installSelected() async {
    final targets =
        widget.items.where((e) => _selectedKeys.contains(e.key)).toList();
    if (targets.isEmpty) return;
    WenkuHaptics.light();
    setState(() {
      _installing = true;
      _doneCount = 0;
      _totalCount = targets.length;
      _currentName = targets.first.name;
    });
    var ok = 0;
    final failed = <String>[];
    for (final item in targets) {
      if (!mounted) return;
      setState(() => _currentName = item.name);
      try {
        await ComicSourceManager.instance.installFromUrl(item.downloadUrl);
        ok++;
      } catch (_) {
        failed.add(item.name);
      }
      if (!mounted) return;
      setState(() => _doneCount++);
    }
    if (!mounted) return;
    setState(() => _installing = false);
    Navigator.pop(context);
    widget.onDoneMessage(
      failed.isEmpty
          ? '批量安装完成：成功导入 $ok 个漫画源'
          : '批量安装完成：成功 $ok 个，失败 ${failed.length} 个（${failed.take(3).join('、')}）',
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final visible = _filteredItems;

    return AnimatedPadding(
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: DraggableScrollableSheet(
        initialChildSize: 0.78,
        maxChildSize: 0.94,
        minChildSize: 0.45,
        builder: (_, scrollCtrl) => Container(
        decoration: BoxDecoration(
          color: scheme.surface,
          borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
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
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
              child: Row(
                children: [
                  Text(
                    '仓库漫画源列表',
                    style: ArchiveDesign.headingStyle(context, size: 18),
                  ),
                  const Spacer(),
                  Text(
                    '已选 ${_selectedKeys.length} / ${widget.items.length}',
                    style: ArchiveDesign.codeStyle(context),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
              child: TextField(
                controller: _filterCtrl,
                enabled: !_installing,
                onChanged: (_) => setState(() {}),
                decoration: InputDecoration(
                  hintText: '搜索漫画源名称或 key...',
                  prefixIcon: const Icon(Icons.search_rounded, size: 18),
                  isDense: true,
                  contentPadding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Row(
                children: [
                  TextButton.icon(
                    onPressed: _installing ? null : _selectAll,
                    icon: const Icon(Icons.select_all_rounded, size: 16),
                    label: const Text('全选'),
                  ),
                  TextButton.icon(
                    onPressed: _installing ? null : _invertSelection,
                    icon: const Icon(Icons.flip_rounded, size: 16),
                    label: const Text('反选'),
                  ),
                  TextButton(
                    onPressed: (_installing || _selectedKeys.isEmpty)
                        ? null
                        : _clearSelection,
                    child: const Text('清空'),
                  ),
                  const Spacer(),
                  Text(
                    '${visible.length} 项',
                    style: ArchiveDesign.codeStyle(context),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: ArchiveDesign.hairlineOf(context)),
            if (_installing)
              Padding(
                padding:
                    const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      '正在安装 $_doneCount / $_totalCount：$_currentName',
                      style: const TextStyle(
                        fontSize: 12.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    LinearProgressIndicator(
                      value: _totalCount > 0 ? _doneCount / _totalCount : null,
                    ),
                  ],
                ),
              ),
            Expanded(
              child: ListView.separated(
                controller: scrollCtrl,
                itemCount: visible.length,
                separatorBuilder: (_, _) => Divider(
                  height: 1,
                  color: ArchiveDesign.hairlineOf(context),
                ),
                itemBuilder: (_, idx) {
                  final item = visible[idx];
                  final existing = ComicSourceManager.instance.find(item.key);
                  final hasUpdate = existing != null &&
                      ComicSourceManager.compareSemVer(
                        item.version,
                        existing.version,
                      );
                  final checked = _selectedKeys.contains(item.key);
                  return CheckboxListTile(
                    value: checked,
                    enabled: !_installing,
                    controlAffinity: ListTileControlAffinity.leading,
                    onChanged: (v) {
                      WenkuHaptics.tap();
                      setState(() {
                        if (v == true) {
                          _selectedKeys.add(item.key);
                        } else {
                          _selectedKeys.remove(item.key);
                        }
                      });
                    },
                    title: Row(
                      children: [
                        Flexible(
                          child: Text(
                            item.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w600),
                          ),
                        ),
                        if (hasUpdate) ...[
                          const SizedBox(width: 6),
                          Text(
                            'v${existing.version}→v${item.version}',
                            style: ArchiveDesign.codeStyle(
                              context,
                              color: scheme.primary,
                            ),
                          ),
                        ] else if (existing != null) ...[
                          const SizedBox(width: 6),
                          Text(
                            '已安装',
                            style: ArchiveDesign.codeStyle(context),
                          ),
                        ],
                      ],
                    ),
                    subtitle: Text(
                      item.description.isNotEmpty
                          ? 'v${item.version} · ${item.description}'
                          : '${item.key} · v${item.version}',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 12),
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
                    onPressed: (_installing || _selectedKeys.isEmpty)
                        ? null
                        : _installSelected,
                    child: Text(
                      _installing
                          ? '正在安装 ($_doneCount/$_totalCount)...'
                          : '批量安装所选 (${_selectedKeys.length})',
                    ),
                  ),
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

/// 2. 阅读统计独立子页
class StatisticsSubPage extends StatelessWidget {
  const StatisticsSubPage({super.key, required this.store});

  final LibraryStore store;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final all = store.shelfRecords;
    final onlineCount = all.where((r) => !r.comic.isLocal).length;
    final localCount = all.where((r) => r.comic.isLocal).length;
    final readPages = store.totalPagesRead;
    final sourcesCount = ComicSourceManager.instance.sources.length;

    return ArchiveFeaturePage(
      title: '阅读统计',
      code: 'STATISTICS / READING ARCHIVE',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 18, 20, 40),
        children: [
          const ArchiveSectionHeader(
            title: '藏书与阅读概览',
            code: 'OVERVIEW',
          ),
          const SizedBox(height: 12),
          GridView.count(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            crossAxisCount: 2,
            mainAxisSpacing: 10,
            crossAxisSpacing: 10,
            childAspectRatio: 1.75,
            children: [
              _StatTile(label: '馆藏总数', value: '${all.length}', code: 'VOLUMES'),
              _StatTile(
                  label: '在线 / 本地',
                  value: '$onlineCount / $localCount',
                  code: 'ONLINE · LOCAL'),
              _StatTile(label: '累计已读页数', value: '$readPages', code: 'PAGES READ'),
              _StatTile(
                  label: '已装漫画源', value: '$sourcesCount', code: 'JS SOURCES'),
            ],
          ),
          const SizedBox(height: 22),
          const ArchiveSectionHeader(
            title: '构成比例',
            code: 'ARCHIVE RATIO',
            start: 0.22,
          ),
          const SizedBox(height: 12),
          ContentPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Builder(
                  builder: (ctx) {
                    final startedCount = all
                        .where((r) =>
                            r.totalPages > 0 ||
                            r.lastChapterTitle.isNotEmpty ||
                            r.lastPageIndex > 0)
                        .length;
                    final ratio =
                        all.isEmpty ? 0.0 : (startedCount / all.length);
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text('已开读书籍',
                                style: TextStyle(
                                    color: scheme.onSurfaceVariant,
                                    fontSize: 13)),
                            Text('$startedCount / ${all.length} VOLUMES',
                                style: ArchiveDesign.codeStyle(ctx)),
                          ],
                        ),
                        const SizedBox(height: 10),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(3),
                          child: LinearProgressIndicator(
                            minHeight: 7,
                            value: ratio.clamp(0.0, 1.0),
                            backgroundColor: scheme.surfaceContainer,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          all.isEmpty
                              ? '暂无馆藏记录'
                              : '已开读 ${(ratio * 100).toStringAsFixed(0)}% · 累计历史 ${store.historyRecords.length} 本',
                          style: TextStyle(
                              fontSize: 12, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    );
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StatTile extends StatelessWidget {
  const _StatTile({
    required this.label,
    required this.value,
    required this.code,
  });

  final String label;
  final String value;
  final String code;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ContentPanel(
      padding: const EdgeInsets.all(14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          Text(code, style: ArchiveDesign.codeStyle(context)),
          Text(
            value,
            style: TextStyle(
              fontFamily: 'ReadingDisplay',
              fontSize: 24,
              fontWeight: FontWeight.w700,
              color: scheme.onSurface,
            ),
          ),
          Text(
            label,
            style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
          ),
        ],
      ),
    );
  }
}

/// 3. 书签与阅读记录独立子页（拆分「阅读记录」与「手动书签」）
class BookmarksSubPage extends StatefulWidget {
  const BookmarksSubPage({super.key, required this.store});

  final LibraryStore store;

  @override
  State<BookmarksSubPage> createState() => _BookmarksSubPageState();
}

class _BookmarksSubPageState extends State<BookmarksSubPage> {
  int _tab = 0; // 0 = 阅读记录, 1 = 我的书签
  int _historyScope = 0; // 0 = 全部, 1 = 在线, 2 = 本地

  String _formatTime(int ms) {
    if (ms <= 0) return '';
    final dt = DateTime.fromMillisecondsSinceEpoch(ms);
    final mm = dt.month.toString().padLeft(2, '0');
    final dd = dt.day.toString().padLeft(2, '0');
    final hh = dt.hour.toString().padLeft(2, '0');
    final mi = dt.minute.toString().padLeft(2, '0');
    return '$mm-$dd $hh:$mi';
  }

  Future<void> _confirmClearHistory() async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('清空阅读记录'),
        content: const Text('确定清空所有阅读历史记录吗？已添加的手动书签与书架收藏不受影响。'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('取消'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('清空'),
          ),
        ],
      ),
    );
    if (ok == true) {
      await widget.store.clearHistory();
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ListenableBuilder(
      listenable: widget.store,
      builder: (context, _) {
        final allHistory = widget.store.historyRecords;
        final history = switch (_historyScope) {
          1 => allHistory.where((r) => !r.comic.isLocal).toList(),
          2 => allHistory.where((r) => r.comic.isLocal).toList(),
          _ => allHistory,
        };
        final bookmarks = widget.store.bookmarks;

        return ArchiveFeaturePage(
          title: '书签与记录',
          code: 'BOOKMARKS / READING HISTORY',
          trailing: _tab == 0 && allHistory.isNotEmpty
              ? TextButton(
                  onPressed: _confirmClearHistory,
                  child: const Text('清空'),
                )
              : null,
          child: Column(
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 8),
                child: SizedBox(
                  width: double.infinity,
                  child: SegmentedButton<int>(
                    showSelectedIcon: false,
                    segments: [
                      ButtonSegment(
                        value: 0,
                        label: Text('阅读记录 (${allHistory.length})'),
                      ),
                      ButtonSegment(
                        value: 1,
                        label: Text('我的书签 (${bookmarks.length})'),
                      ),
                    ],
                    selected: {_tab},
                    onSelectionChanged: (s) {
                      WenkuHaptics.tap();
                      setState(() => _tab = s.first);
                    },
                  ),
                ),
              ),
              if (_tab == 0)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 4, 20, 8),
                  child: Row(
                    children: [
                      for (final (idx, label) in const [
                        (0, '全部'),
                        (1, '在线'),
                        (2, '本地'),
                      ])
                        Padding(
                          padding: const EdgeInsets.only(right: 8),
                          child: ChoiceChip(
                            label: Text(label),
                            visualDensity: VisualDensity.compact,
                            selected: _historyScope == idx,
                            onSelected: (_) {
                              WenkuHaptics.tap();
                              setState(() => _historyScope = idx);
                            },
                          ),
                        ),
                    ],
                  ),
                ),
              Expanded(
                child: _tab == 0
                    ? _buildHistoryList(context, scheme, history)
                    : _buildBookmarksList(context, scheme, bookmarks),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildHistoryList(
    BuildContext context,
    ColorScheme scheme,
    List<ShelfRecord> records,
  ) {
    if (records.isEmpty) {
      return Center(
        child: Text(
          '暂无阅读记录',
          style: TextStyle(color: scheme.onSurfaceVariant),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      itemCount: records.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (ctx, i) {
        final rec = records[i];
        final timeStr = _formatTime(rec.updatedAtMs);
        final tag = rec.comic.isNovel
            ? '小说'
            : (rec.comic.isLocal ? '本地' : '在线');
        return ContentPanel(
          onTap: () {
            if (rec.comic.isNovel) {
              Navigator.of(ctx).push(
                bookOpenRoute(
                  paperColor: Theme.of(ctx).scaffoldBackgroundColor,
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
            } else if (rec.comic.isLocal) {
              Navigator.of(ctx).push(
                bookOpenRoute(
                  paperColor: Theme.of(ctx).scaffoldBackgroundColor,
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
                    chapters: const [
                      ComicChapter(id: 'local_full', title: '全一卷'),
                    ],
                    initialChapterIndex: 0,
                    initialPageIndex: rec.lastPageIndex,
                    localPagesDir: rec.localArchivePath,
                  ),
                ),
              );
            } else {
              Navigator.of(ctx).push(
                archiveRoute(
                  ComicDetailPage(store: widget.store, summary: rec.comic),
                ),
              );
            }
          },
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 5,
                            vertical: 1.5,
                          ),
                          decoration: BoxDecoration(
                            color: scheme.surfaceContainerHigh,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Text(
                            tag,
                            style: TextStyle(
                              fontSize: 10,
                              color: scheme.onSurfaceVariant,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            rec.comic.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      '${rec.lastChapterTitle.isNotEmpty ? '${rec.lastChapterTitle} · ' : ''}第 ${rec.lastPageIndex + 1} / ${rec.totalPages} 页${timeStr.isNotEmpty ? ' · $timeStr' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '删除记录',
                icon: ArchiveIcon.symbol(
                  ArchiveSymbol.close,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
                onPressed: () {
                  WenkuHaptics.tap();
                  widget.store.removeHistory(rec.comic.uniqueKey);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildBookmarksList(
    BuildContext context,
    ColorScheme scheme,
    List<ComicBookmark> bookmarks,
  ) {
    if (bookmarks.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Text(
            '还没有手动书签\n阅读漫画时点击右上角书签图标即可收藏当前页码',
            textAlign: TextAlign.center,
            style: TextStyle(
              color: scheme.onSurfaceVariant,
              fontSize: 13,
              height: 1.6,
            ),
          ),
        ),
      );
    }
    return ListView.separated(
      padding: const EdgeInsets.fromLTRB(20, 8, 20, 40),
      itemCount: bookmarks.length,
      separatorBuilder: (_, _) => const SizedBox(height: 10),
      itemBuilder: (ctx, i) {
        final bm = bookmarks[i];
        final timeStr = _formatTime(bm.createdAtMs);
        return ContentPanel(
          onTap: () {
            if (bm.comic.isNovel) {
              Navigator.of(ctx).push(
                archiveRoute(
                  NovelReaderPage(
                    store: widget.store,
                    summary: bm.comic,
                    novelDirPath: bm.localArchivePath,
                    initialChapterIndex: bm.chapterIndex,
                    initialBlockIndex: bm.pageIndex,
                  ),
                  fadeOnly: true,
                ),
              );
              return;
            }
            Navigator.of(ctx).push(
              archiveRoute(
                ComicReaderPage(
                  store: widget.store,
                  comic: bm.comic,
                  chapters: [
                    ComicChapter(
                      id: bm.chapterId.isNotEmpty ? bm.chapterId : 'local_full',
                      title: bm.chapterTitle.isNotEmpty
                          ? bm.chapterTitle
                          : '全一卷',
                    ),
                  ],
                  initialChapterIndex: 0,
                  initialPageIndex: bm.pageIndex,
                  localPagesDir: bm.localArchivePath,
                ),
                fadeOnly: true,
              ),
            );
          },
          padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
          child: Row(
            children: [
              ArchiveIcon.symbol(
                ArchiveSymbol.bookmark,
                size: 18,
                color: scheme.onSurface,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bm.comic.title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${bm.chapterTitle.isNotEmpty ? '${bm.chapterTitle} · ' : ''}第 ${bm.pageIndex + 1} / ${bm.totalPages} 页${timeStr.isNotEmpty ? ' · $timeStr' : ''}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: scheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              IconButton(
                tooltip: '删除书签',
                icon: ArchiveIcon.symbol(
                  ArchiveSymbol.delete,
                  size: 16,
                  color: scheme.onSurfaceVariant,
                ),
                onPressed: () {
                  WenkuHaptics.tap();
                  widget.store.removeBookmark(bm.id);
                },
              ),
            ],
          ),
        );
      },
    );
  }
}

/// 4. 系统设置独立子页
class SystemSettingsSubPage extends StatelessWidget {
  const SystemSettingsSubPage({super.key, required this.store});

  final LibraryStore store;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: store,
      builder: (context, _) {
        final scheme = Theme.of(context).colorScheme;
        return ArchiveFeaturePage(
          title: '设置',
          code: 'SYSTEM / PREFERENCES',
          child: ListView(
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 40),
            children: [
              const ArchiveSectionHeader(
                title: '外观与调色盘',
                code: 'APPEARANCE',
              ),
              const SizedBox(height: 12),
              ContentPanel(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('明暗主题', style: ArchiveDesign.codeStyle(context)),
                    const SizedBox(height: 8),
                    SegmentedButton<ThemeMode>(
                      showSelectedIcon: false,
                      segments: const [
                        ButtonSegment(
                            value: ThemeMode.system, label: Text('跟随系统')),
                        ButtonSegment(
                            value: ThemeMode.light, label: Text('浅色纸面')),
                        ButtonSegment(
                            value: ThemeMode.dark, label: Text('深邃墨黑')),
                      ],
                      selected: {store.themeMode},
                      onSelectionChanged: (s) {
                        WenkuHaptics.tap();
                        store.setThemeMode(s.first);
                      },
                    ),
                    const SizedBox(height: 16),
                    Text('主题调色盘', style: ArchiveDesign.codeStyle(context)),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: PalettePreset.values.map((preset) {
                        final active = store.palette == preset;
                        return ArchivePressScale(
                          onTap: () => store.setPalette(preset),
                          pressedScale: 0.95,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 7,
                            ),
                            decoration: BoxDecoration(
                              color: active
                                  ? scheme.primary.withValues(alpha: 0.12)
                                  : Colors.transparent,
                              borderRadius: BorderRadius.circular(
                                ArchiveDesign.panelRadius,
                              ),
                              border: Border.all(
                                color: active
                                    ? scheme.primary
                                    : ArchiveDesign.hairlineOf(context),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Container(
                                  width: 12,
                                  height: 12,
                                  decoration: BoxDecoration(
                                    color: Color(preset.seed),
                                    shape: BoxShape.circle,
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Text(
                                  preset.label,
                                  style: TextStyle(
                                    fontSize: 12,
                                    fontWeight: active
                                        ? FontWeight.w700
                                        : FontWeight.w500,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        );
                      }).toList(),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const ArchiveSectionHeader(
                title: '阅读与交互',
                code: 'READING & MOTION',
                start: 0.22,
              ),
              const SizedBox(height: 12),
              ContentPanel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      title:
                          const Text('默认阅读模式', style: TextStyle(fontSize: 14)),
                      trailing: DropdownButton<ComicReadingMode>(
                        value: store.defaultReadingMode,
                        underline: const SizedBox.shrink(),
                        items: ComicReadingMode.values
                            .map(
                              (m) => DropdownMenuItem(
                                value: m,
                                child: Text(m.label,
                                    style: const TextStyle(fontSize: 13)),
                              ),
                            )
                            .toList(),
                        onChanged: (v) {
                          if (v != null) {
                            WenkuHaptics.tap();
                            store.setDefaultReadingMode(v);
                          }
                        },
                      ),
                    ),
                    Divider(
                        height: 1, color: ArchiveDesign.hairlineOf(context)),
                    SwitchListTile(
                      title:
                          const Text('触觉反馈', style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '操作与翻页时提供震动反馈',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      value: store.hapticsEnabled,
                      onChanged: (v) => store.setHapticsEnabled(v),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 22),
              const ArchiveSectionHeader(
                title: '数据与更新',
                code: 'DATA & BACKUP',
                start: 0.34,
              ),
              const SizedBox(height: 12),
              ContentPanel(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.upload_file_outlined, size: 20),
                      title: const Text('导出备份 (.json)',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '保存书架、漫画源、书签、历史与设置',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      onTap: () => _exportBackupToFile(context),
                    ),
                    Divider(
                        height: 1, color: ArchiveDesign.hairlineOf(context)),
                    ListTile(
                      leading:
                          const Icon(Icons.download_for_offline_outlined, size: 20),
                      title: const Text('导入备份 (.json)',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '从本地备份文件恢复数据',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      onTap: () => _importBackupFromFile(context),
                    ),
                    Divider(
                        height: 1, color: ArchiveDesign.hairlineOf(context)),
                    ListTile(
                      leading: const Icon(Icons.copy_all_outlined, size: 20),
                      title: const Text('剪贴板备份 / 恢复',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '通过剪贴板快速导出或导入',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      onTap: () => _showClipboardBackupDialog(context),
                    ),
                    Divider(
                        height: 1, color: ArchiveDesign.hairlineOf(context)),
                    SwitchListTile(
                      secondary: const Icon(Icons.system_update_outlined, size: 20),
                      title: const Text('自动检查更新',
                          style: TextStyle(fontSize: 14)),
                      subtitle: Text(
                        '启动时静默检测新版本',
                        style: TextStyle(
                          fontSize: 12,
                          color: scheme.onSurfaceVariant,
                        ),
                      ),
                      value: store.autoCheckUpdate,
                      onChanged: (v) {
                        WenkuHaptics.tap();
                        store.setAutoCheckUpdate(v);
                      },
                    ),
                    Divider(
                        height: 1, color: ArchiveDesign.hairlineOf(context)),
                    const _CoverCacheTile(),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  static const _nativeChannel = MethodChannel('org.wenkucomic/reader_native');

  Future<void> _exportBackupToFile(BuildContext context) async {
    WenkuHaptics.tap();
    final now = DateTime.now();
    final stamp =
        '${now.year}${now.month.toString().padLeft(2, '0')}${now.day.toString().padLeft(2, '0')}';
    final fileName = 'RyeYomi_backup_$stamp.json';
    final jsonText = store.exportBackupJson();
    try {
      final saved = await _nativeChannel.invokeMethod<bool>(
        'exportJsonFile',
        {'fileName': fileName, 'content': jsonText},
      );
      if (!context.mounted) return;
      if (saved == true) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('备份已导出：$fileName')),
        );
      }
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导出失败：$e')),
      );
    }
  }

  Future<void> _importBackupFromFile(BuildContext context) async {
    WenkuHaptics.tap();
    try {
      final file = await openFile(
        acceptedTypeGroups: const [
          XTypeGroup(label: 'RyeYomi 备份文件 (.json)', extensions: ['json']),
        ],
      );
      if (file == null) return;
      final raw = await File(file.path).readAsString();
      final res = await store.importBackupJson(raw);
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '恢复成功：书架 ${res.shelf} 本 · 漫画源 ${res.sources} 个 · 历史 ${res.history} 条 · 书签 ${res.bookmarks} 个',
          ),
        ),
      );
    } catch (e) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('导入备份失败：$e')),
      );
    }
  }

  Future<void> _showClipboardBackupDialog(BuildContext context) async {
    WenkuHaptics.tap();
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        scrollable: true,
        title: const Text('剪贴板备份 / 恢复'),
        content: const Text(
          '可将书架、漫画源、书签与阅读记录复制为 JSON 文本，或直接从剪贴板恢复。\n若已安装源较多导致体积超过 200 KB，剪贴板导出将自动跳过源源码（请使用「导出备份文件」保存完整备份）。',
          style: TextStyle(fontSize: 13),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('取消'),
          ),
          OutlinedButton(
            onPressed: () async {
              Navigator.pop(ctx);
              var text = store.exportBackupJson(includeSources: true);
              var omittedSources = false;
              if (text.length > 200 * 1024) {
                text = store.exportBackupJson(includeSources: false);
                omittedSources = true;
              }
              await Clipboard.setData(ClipboardData(text: text));
              if (context.mounted) {
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(
                    content: Text(
                      omittedSources
                          ? '体积较大已跳过漫画源源码，其余数据已复制（完整备份请用文件导出）'
                          : '完整备份 JSON 已复制到剪贴板',
                    ),
                  ),
                );
              }
            },
            child: const Text('复制备份'),
          ),
          FilledButton(
            onPressed: () async {
              Navigator.pop(ctx);
              try {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                final text = data?.text?.trim() ?? '';
                if (text.isEmpty) throw Exception('剪贴板为空');
                final res = await store.importBackupJson(text);
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      content: Text(
                        '恢复成功：书架 ${res.shelf} 本 · 漫画源 ${res.sources} 个 · 历史 ${res.history} 条 · 书签 ${res.bookmarks} 个',
                      ),
                    ),
                  );
                }
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('恢复失败：$e')),
                  );
                }
              }
            },
            child: const Text('从剪贴板恢复'),
          ),
        ],
      ),
    );
  }
}

class _CoverCacheTile extends StatefulWidget {
  const _CoverCacheTile();

  @override
  State<_CoverCacheTile> createState() => _CoverCacheTileState();
}

class _CoverCacheTileState extends State<_CoverCacheTile> {
  int _bytes = 0;
  bool _clearing = false;

  @override
  void initState() {
    super.initState();
    _refreshSize();
  }

  Future<void> _refreshSize() async {
    final size = await CoverDiskCache.instance.getTotalBytes();
    if (mounted) setState(() => _bytes = size);
  }

  Future<void> _clear() async {
    WenkuHaptics.tap();
    setState(() => _clearing = true);
    await CoverDiskCache.instance.clear();
    if (!mounted) return;
    setState(() {
      _bytes = 0;
      _clearing = false;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('已清理封面缓存（书架、本地书与下载不受影响）')),
    );
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mb = (_bytes / (1024 * 1024)).toStringAsFixed(2);
    return ListTile(
      leading: const Icon(Icons.cleaning_services_outlined, size: 20),
      title: const Text('清理封面缓存', style: TextStyle(fontSize: 14)),
      subtitle: Text(
        '已占用 $mb MB / 20 MB',
        style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
      ),
      trailing: _clearing
          ? const SizedBox(
              width: 16,
              height: 16,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : null,
      onTap: _clearing ? null : _clear,
    );
  }
}

/// 5. 关于独立子页
class AboutSubPage extends StatefulWidget {
  const AboutSubPage({super.key, this.store});

  final LibraryStore? store;

  @override
  State<AboutSubPage> createState() => _AboutSubPageState();
}

class _AboutSubPageState extends State<AboutSubPage> {
  bool _checkingUpdate = false;

  Future<void> _manualCheckUpdate() async {
    if (_checkingUpdate) return;
    WenkuHaptics.tap();
    setState(() => _checkingUpdate = true);
    try {
      final info = await UpdateChecker.checkForUpdate(fetchNotes: true);
      if (!mounted) return;
      if (info == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('当前已是最新版本（v$kAppVersion）')),
        );
      } else if (widget.store != null) {
        await UpdateChecker.showUpdateSheet(context, widget.store!, info);
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('无法连接 GitHub，请检查网络或代理后重试')),
        );
      }
    } finally {
      if (mounted) setState(() => _checkingUpdate = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return ArchiveFeaturePage(
      title: '关于',
      code: 'ABOUT / RYEYOMI',
      child: ListView(
        padding: const EdgeInsets.fromLTRB(20, 20, 20, 40),
        children: [
          ContentPanel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset(
                        'assets/logo.jpg',
                        width: 44,
                        height: 44,
                        fit: BoxFit.cover,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'RyeYomi',
                            style: ArchiveDesign.headingStyle(context, size: 20),
                          ),
                          const SizedBox(height: 3),
                          Text('VERSION $kAppVersion · GPL-3.0',
                              style: ArchiveDesign.codeStyle(context)),
                        ],
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  'RyeYomi 是一款结合归档纸页美学（暖纸视觉、立体书架、纸页折痕图标动效、弹簧磨砂玻璃底栏）与 Venera 标准 JS 漫画源引擎打造的跨源漫画阅读器。',
                  style: TextStyle(
                    fontSize: 13.5,
                    height: 1.65,
                    color: scheme.onSurface.withValues(alpha: 0.86),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ContentPanel(
            padding: EdgeInsets.zero,
            child: ListTile(
              leading: const Icon(Icons.system_update_outlined, size: 20),
              title: const Text('检查更新', style: TextStyle(fontSize: 14)),
              subtitle: Text(
                '当前版本 v$kAppVersion',
                style: TextStyle(fontSize: 12, color: scheme.onSurfaceVariant),
              ),
              trailing: _checkingUpdate
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : ArchiveIcon.symbol(
                      ArchiveSymbol.forward,
                      size: 14,
                      color: scheme.onSurfaceVariant,
                    ),
              onTap: _checkingUpdate ? null : _manualCheckUpdate,
            ),
          ),
          const SizedBox(height: 16),
          const ArchiveSectionHeader(
            title: '开源致谢',
            code: 'OPEN SOURCE CREDITS',
          ),
          const SizedBox(height: 10),
          ContentPanel(
            padding: EdgeInsets.zero,
            child: Column(
              children: [
                _CreditRow(
                  name: 'Wenku8_Flutter',
                  author: 'mikufoxxx',
                  license: 'GPL-3.0',
                  note: '视觉审美、排版规范与 3D 立体书架参考',
                ),
                Divider(height: 1, color: ArchiveDesign.hairlineOf(context)),
                _CreditRow(
                  name: 'Venera & flutter_qjs',
                  author: 'venera-app',
                  license: 'GPL-3.0',
                  note: 'JS 漫画源协议规范与运行时支持',
                ),
                Divider(height: 1, color: ArchiveDesign.hairlineOf(context)),
                _CreditRow(
                  name: 'venera_comic_source',
                  author: 'handahao666-boop',
                  note: '社区漫画源脚本生态参考',
                ),
                Divider(height: 1, color: ArchiveDesign.hairlineOf(context)),
                _CreditRow(
                  name: 'Flutter / Dio / Archive / PointyCastle',
                  note: '开源基础框架与依赖库',
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CreditRow extends StatelessWidget {
  const _CreditRow({
    required this.name,
    this.author,
    this.license,
    required this.note,
  });

  final String name;
  final String? author;
  final String? license;
  final String note;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  author != null ? '$author / $name' : name,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 13.5,
                    fontWeight: FontWeight.w600,
                    color: scheme.onSurface,
                  ),
                ),
              ),
              if (license != null) ...[
                const SizedBox(width: 8),
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: scheme.surfaceContainerHigh,
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Text(
                    license!,
                    style: TextStyle(
                      fontFamily: 'ReadingDisplay',
                      fontSize: 10,
                      fontWeight: FontWeight.w600,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ],
            ],
          ),
          const SizedBox(height: 3),
          Text(
            note,
            style: TextStyle(
              fontSize: 12,
              color: scheme.onSurfaceVariant,
            ),
          ),
        ],
      ),
    );
  }
}
