import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'comic_models.dart';
import 'js_engine.dart';
import 'showcase_demo.dart';

class RemoteSourceIndexItem {
  const RemoteSourceIndexItem({
    required this.name,
    required this.fileName,
    required this.key,
    required this.version,
    required this.description,
    required this.downloadUrl,
  });

  final String name;
  final String fileName;
  final String key;
  final String version;
  final String description;
  final String downloadUrl;
}

/// Manages Venera-compatible `.js` comic sources.
class ComicSourceManager extends ChangeNotifier {
  ComicSourceManager._();
  static final ComicSourceManager instance = ComicSourceManager._();

  static const String _kSourceOrderKey = 'wc_source_order_v1';
  static const String _kLastSourceKey = 'wc_last_source_key_v1';
  static const String _kLastIndexUrlKey = 'wc_last_index_url_v1';

  final List<ComicSourceMeta> _sources = [];
  List<ComicSourceMeta> get sources => List.unmodifiable(_sources);

  String? _lastUsedSourceKey;
  String? get lastUsedSourceKey => _lastUsedSourceKey;
  int _restoredEpoch = 0;
  int get restoredEpoch => _restoredEpoch;
  Future<void>? _initFuture;

  final Map<String, RemoteSourceIndexItem> _availableUpdates = {};
  Map<String, RemoteSourceIndexItem> get availableUpdates =>
      Map.unmodifiable(_availableUpdates);

  String _lastIndexUrl = '';
  String get lastIndexUrl => _lastIndexUrl;

  /// Returns true if [ver1] > [ver2] (exact Venera SemVer comparison).
  static bool compareSemVer(String ver1, String ver2) {
    final clean1 = ver1.trim().replaceFirst(RegExp(r'^[vV]'), '').replaceFirst('-', '.');
    final clean2 = ver2.trim().replaceFirst(RegExp(r'^[vV]'), '').replaceFirst('-', '.');
    final v1 = clean1.split('.');
    final v2 = clean2.split('.');
    for (var i = 0; i < 3; i++) {
      final n1 = i < v1.length ? (int.tryParse(v1[i]) ?? 0) : 0;
      final n2 = i < v2.length ? (int.tryParse(v2[i]) ?? 0) : 0;
      if (n1 > n2) return true;
      if (n1 < n2) return false;
    }
    final v14 = v1.length > 3 ? v1[3] : null;
    final v24 = v2.length > 3 ? v2[3] : null;
    if (v14 != v24) {
      if (v14 == null && v24 != 'hotfix') return true;
      if (v14 == null) return false;
      if (v24 == null) return v14 == 'hotfix';
      return v14.compareTo(v24) > 0;
    }
    return false;
  }

  ComicSourceMeta? find(String key) {
    for (final s in _sources) {
      if (s.key == key) return s;
    }
    return null;
  }

  Directory get _sourcesDir =>
      Directory('${ComicJsEngine.instance.dataDir}/comic_sources');

  Future<void> init() {
    return _initFuture ??= _doInit();
  }

  Future<void> _doInit() async {
    await ComicJsEngine.instance.ensureInit();
    await _sourcesDir.create(recursive: true);
    _sources.clear();
    ComicJsEngine.instance.runCode('ComicSource.sources = {};');

    final entities = _sourcesDir.listSync().whereType<File>().toList()
      ..sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    final seenKeys = <String>{};
    for (final file in entities) {
      if (!file.path.endsWith('.js')) continue;
      try {
        final code = await file.readAsString();
        final meta = await _registerJsSource(code, file.path);
        if (seenKeys.contains(meta.key)) {
          // Deduplicate stale leftover .js file with the same source key
          try {
            await file.delete();
          } catch (_) {}
          continue;
        }
        seenKeys.add(meta.key);
        _sources.add(meta);
      } catch (e) {
        debugPrint('Failed to load comic source ${file.path}: $e');
      }
    }

    final prefs = await SharedPreferences.getInstance();
    _lastUsedSourceKey = prefs.getString(_kLastSourceKey);
    _lastIndexUrl = prefs.getString(_kLastIndexUrlKey) ?? '';

    if (kShowcaseMode) {
      // Showcase / screenshot build: seed offline DemoArchiveSource if empty
      if (_sources.isEmpty) {
        try {
          final sanitized = kShowcaseDemoSourceJs.replaceAll('\r\n', '\n');
          final file = File('${_sourcesDir.path}/$kShowcaseSourceKey.js');
          await file.writeAsString(sanitized);
          final meta = await _registerJsSource(sanitized, file.path);
          _sources.add(meta);
        } catch (e) {
          debugPrint('Failed to seed showcase demo source: $e');
        }
      }
    }

    // Apply persisted user source ordering
    final savedOrder = prefs.getStringList(_kSourceOrderKey);
    if (savedOrder != null && savedOrder.isNotEmpty) {
      final orderMap = <String, int>{};
      for (var i = 0; i < savedOrder.length; i++) {
        orderMap[savedOrder[i]] = i;
      }
      _sources.sort((a, b) {
        final ia = orderMap[a.key] ?? 1 << 20;
        final ib = orderMap[b.key] ?? 1 << 20;
        return ia.compareTo(ib);
      });
    }
    notifyListeners();
  }

  Future<void> setLastUsedSourceKey(String key) async {
    if (_lastUsedSourceKey == key) return;
    _lastUsedSourceKey = key;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLastSourceKey, key);
  }

  Future<void> reorderSources(int oldIndex, int newIndex) async {
    if (oldIndex < 0 || oldIndex >= _sources.length) return;
    if (newIndex > oldIndex) newIndex -= 1;
    if (newIndex < 0 || newIndex >= _sources.length || oldIndex == newIndex) {
      return;
    }
    final moved = _sources.removeAt(oldIndex);
    _sources.insert(newIndex, moved);
    notifyListeners();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(
      _kSourceOrderKey,
      _sources.map((s) => s.key).toList(),
    );
  }

  /// Exports installed `.js` comic sources (code + pure per-source settings,
  /// excluding cookies/credentials) for portable JSON backups.
  List<Map<String, dynamic>> exportSourcesForBackup() {
    final result = <Map<String, dynamic>>[];
    for (final s in _sources) {
      if (s.filePath.isEmpty) continue;
      final f = File(s.filePath);
      if (!f.existsSync()) continue;
      try {
        final code = f.readAsStringSync();
        if (code.trim().isEmpty) continue;
        final settings = ComicJsEngine.instance.getSourceSettings(s.key);
        result.add({
          'key': s.key,
          'name': s.name,
          'fileName': f.uri.pathSegments.isNotEmpty
              ? f.uri.pathSegments.last
              : '${s.key}.js',
          'code': code,
          if (settings.isNotEmpty) 'settings': settings,
        });
      } catch (_) {}
    }
    return result;
  }

  /// Imports `.js` comic sources, per-source settings, order, and last active
  /// source from a portable JSON backup. Returns the number of restored sources.
  Future<int> importSourcesFromBackup(
    List<dynamic> rawSources, {
    List<String>? sourceOrder,
    String? lastActiveSourceKey,
  }) async {
    await init();
    var restored = 0;
    for (final item in rawSources) {
      if (item is! Map) continue;
      final code = item['code']?.toString() ?? '';
      if (code.trim().isEmpty) continue;
      final fileName = item['fileName']?.toString();
      try {
        final meta = await installFromCode(
          code,
          suggestedFileName: fileName,
          silent: true,
        );
        restored++;
        if (item['settings'] is Map) {
          final settings = Map<String, dynamic>.from(item['settings'] as Map);
          for (final entry in settings.entries) {
            ComicJsEngine.instance.saveSourceSetting(
              meta.key,
              entry.key,
              entry.value,
            );
          }
        }
      } catch (e) {
        debugPrint('备份恢复源失败 (${item['key']}): $e');
      }
    }

    if (sourceOrder != null && sourceOrder.isNotEmpty) {
      final orderMap = <String, int>{};
      for (var i = 0; i < sourceOrder.length; i++) {
        orderMap[sourceOrder[i]] = i;
      }
      _sources.sort((a, b) {
        final ia = orderMap[a.key] ?? 1 << 20;
        final ib = orderMap[b.key] ?? 1 << 20;
        return ia.compareTo(ib);
      });
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(
        _kSourceOrderKey,
        _sources.map((s) => s.key).toList(),
      );
    }

    if (lastActiveSourceKey != null &&
        lastActiveSourceKey.isNotEmpty &&
        find(lastActiveSourceKey) != null) {
      await setLastUsedSourceKey(lastActiveSourceKey);
    }

    _restoredEpoch++;
    notifyListeners();
    return restored;
  }

  Future<ComicSourceMeta> installFromCode(
    String jsCode, {
    String? suggestedFileName,
    bool silent = false,
  }) async {
    await ComicJsEngine.instance.ensureInit();
    await _sourcesDir.create(recursive: true);

    final sanitized = jsCode.replaceAll('\r\n', '\n');
    final tempMeta = await _registerJsSource(sanitized, '', dryRegister: true);
    final fileName =
        (suggestedFileName != null && suggestedFileName.endsWith('.js'))
            ? suggestedFileName
            : '${tempMeta.key}.js';
    final file = File('${_sourcesDir.path}/$fileName');
    // Remove any previously installed file with the same key but a different filename
    final prev = find(tempMeta.key);
    if (prev != null && prev.filePath.isNotEmpty && prev.filePath != file.path) {
      try {
        final oldFile = File(prev.filePath);
        if (await oldFile.exists()) await oldFile.delete();
      } catch (_) {}
    }
    await file.writeAsString(sanitized);

    final meta = await _registerJsSource(sanitized, file.path);
    _sources.removeWhere((s) => s.key == meta.key);
    _sources.add(meta);
    _availableUpdates.remove(meta.key);
    if (!silent) notifyListeners();
    return meta;
  }

  Future<ComicSourceMeta> installFromUrl(String url) async {
    await ComicJsEngine.instance.ensureInit();
    final resp = await ComicJsEngine.instance.dio.get<String>(
      url.trim(),
      options: Options(responseType: ResponseType.plain),
    );
    if (resp.statusCode != 200 || resp.data == null || resp.data!.isEmpty) {
      throw Exception('下载脚本失败（HTTP ${resp.statusCode}）');
    }
    final uri = Uri.tryParse(url.trim());
    final name =
        uri != null && uri.pathSegments.isNotEmpty ? uri.pathSegments.last : null;
    return installFromCode(resp.data!, suggestedFileName: name);
  }

  Future<List<RemoteSourceIndexItem>> fetchRemoteIndex(
    String indexUrl,
  ) async {
    await ComicJsEngine.instance.ensureInit();
    final trimmed = indexUrl.trim();
    if (trimmed.isEmpty) {
      throw Exception('请输入源索引仓库地址');
    }
    _lastIndexUrl = trimmed;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kLastIndexUrlKey, trimmed);
    final resp = await ComicJsEngine.instance.dio.get<String>(
      trimmed,
      options: Options(responseType: ResponseType.plain),
    );
    if (resp.statusCode != 200 || resp.data == null) {
      throw Exception('拉取源索引失败（HTTP ${resp.statusCode}）');
    }
    final decoded = jsonDecode(resp.data!);
    if (decoded is! List) {
      throw Exception('索引格式错误，应为 JSON 数组');
    }
    final baseUri = Uri.parse(trimmed);
    final items = <RemoteSourceIndexItem>[];
    for (final raw in decoded) {
      if (raw is! Map) continue;
      final fileName = raw['fileName']?.toString() ?? '';
      if (fileName.isEmpty) continue;
      final dlUrl = baseUri.resolve(fileName).toString();
      items.add(
        RemoteSourceIndexItem(
          name: raw['name']?.toString() ?? fileName,
          fileName: fileName,
          key: raw['key']?.toString() ?? fileName.replaceAll('.js', ''),
          version: raw['version']?.toString() ?? '1.0.0',
          description: raw['description']?.toString() ?? '',
          downloadUrl: dlUrl,
        ),
      );
    }
    return items;
  }

  /// Checks all installed sources for newer versions against [indexUrls]
  /// (and falls back to each source's own `url` if needed).
  /// Returns the count of sources with available updates.
  Future<int> checkUpdates({List<String>? indexUrls}) async {
    if (_sources.isEmpty) return 0;
    await ComicJsEngine.instance.ensureInit();
    final urls = <String>{
      if (indexUrls != null) ...indexUrls,
      _lastIndexUrl,
      for (final s in _sources)
        if (s.url.startsWith('http://') || s.url.startsWith('https://'))
          Uri.parse(s.url).resolve('index.json').toString(),
    }.where((u) => u.trim().isNotEmpty).toList();

    final latestByKey = <String, RemoteSourceIndexItem>{};
    for (final u in urls) {
      try {
        final items = await fetchRemoteIndex(u);
        for (final item in items) {
          final prev = latestByKey[item.key];
          if (prev == null || compareSemVer(item.version, prev.version)) {
            latestByKey[item.key] = item;
          }
        }
      } catch (_) {
        // Ignore individual unreachable repo mirrors
      }
    }

    _availableUpdates.clear();
    for (final s in _sources) {
      final remote = latestByKey[s.key];
      if (remote != null && compareSemVer(remote.version, s.version)) {
        _availableUpdates[s.key] = remote;
      }
    }
    notifyListeners();
    return _availableUpdates.length;
  }

  /// Updates a single installed source from its available update entry or its own `source.url`.
  Future<ComicSourceMeta> updateSource(String key) async {
    final existing = find(key);
    if (existing == null) {
      throw Exception('未找到已安装的源：$key');
    }
    final updateItem = _availableUpdates[key];
    final targetUrl = (updateItem != null && updateItem.downloadUrl.isNotEmpty)
        ? updateItem.downloadUrl
        : existing.url;
    if (targetUrl.isEmpty) {
      throw Exception('该漫画源未配置更新地址');
    }
    final meta = await installFromUrl(targetUrl);
    _availableUpdates.remove(key);
    notifyListeners();
    return meta;
  }

  /// Updates all sources currently marked in [availableUpdates].
  Future<({int updated, List<String> errors})> updateAllSources() async {
    final keys = _availableUpdates.keys.toList();
    var updated = 0;
    final errors = <String>[];
    for (final k in keys) {
      try {
        await updateSource(k);
        updated++;
      } catch (e) {
        errors.add('$k: $e');
      }
    }
    return (updated: updated, errors: errors);
  }

  Future<void> removeSource(String key) async {
    final existing = find(key);
    if (existing != null && existing.filePath.isNotEmpty) {
      final file = File(existing.filePath);
      if (await file.exists()) {
        await file.delete();
      }
    }
    // Also clean any orphan .js file on disk declaring the same key
    if (await _sourcesDir.exists()) {
      for (final entity in _sourcesDir.listSync().whereType<File>()) {
        if (!entity.path.endsWith('.js')) continue;
        try {
          final txt = await entity.readAsString();
          if (RegExp('key\\s*=\\s*["\']${RegExp.escape(key)}["\']')
              .hasMatch(txt)) {
            await entity.delete();
          }
        } catch (_) {}
      }
    }
    ComicJsEngine.instance
        .runCode('delete ComicSource.sources[${jsonEncode(key)}];');
    _sources.removeWhere((s) => s.key == key);
    if (_lastUsedSourceKey == key) {
      _lastUsedSourceKey = null;
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_kLastSourceKey);
    }
    notifyListeners();
  }

  Future<ComicSourceMeta> _registerJsSource(
    String js,
    String filePath, {
    bool dryRegister = false,
  }) async {
    final match =
        RegExp(r'class\s+([A-Za-z0-9_$]+)\s+extends\s+ComicSource')
            .firstMatch(js);
    if (match == null) {
      throw Exception('无效的 Venera 漫画源脚本（未找到 extends ComicSource 类）');
    }
    final className = match.group(1)!;
    final engine = ComicJsEngine.instance;
    engine.runCode(
      '(() => {\n$js\nthis.__wc_temp = new $className();\n}).call();',
      className,
    );

    final name = engine.runCode('this.__wc_temp.name')?.toString();
    final key = engine.runCode('this.__wc_temp.key')?.toString();
    final version =
        engine.runCode('this.__wc_temp.version')?.toString() ?? '1.0.0';
    final url = engine.runCode('this.__wc_temp.url')?.toString() ?? '';

    if (name == null || name.isEmpty || key == null || key.isEmpty) {
      throw Exception('漫画源缺少 name 或 key 字段');
    }

    final exploreTitlesRaw = engine.runCode(
      '(this.__wc_temp.explore || []).map(e => String(e.title || ""))',
    );
    final exploreTitles = exploreTitlesRaw is List
        ? exploreTitlesRaw.map((e) => e.toString()).toList()
        : <String>[];

    final hasSearch =
        engine.runCode('Boolean(this.__wc_temp.search && this.__wc_temp.search.load)') ==
            true;
    final hasSettings = engine.runCode('''
      (() => {
        const st = this.__wc_temp.settings;
        if (!st || typeof st !== "object") return false;
        return Object.values(st).some(v => v && typeof v === "object" && typeof v.type === "string");
      })()
    ''') == true;
    final hasCategory = engine.runCode('''
      (() => {
        const s = this.__wc_temp;
        return Boolean(
          s.category &&
          Array.isArray(s.category.parts) &&
          s.category.parts.length > 0 &&
          s.categoryComics &&
          typeof s.categoryComics.load === "function"
        );
      })()
    ''') == true;

    if (!dryRegister) {
      engine.runCode('ComicSource.sources[${jsonEncode(key)}] = this.__wc_temp;');
      // Fire init() non-blocking after 50ms (matching Venera) so slow network init()
      // never blocks startup or source registration.
      Future.delayed(const Duration(milliseconds: 50), () {
        try {
          final initRes = engine.runCode(
            '(() => { const s = ComicSource.sources[${jsonEncode(key)}]; '
            'if (s && typeof s.init === "function") return s.init(); })()',
          );
          if (initRes is Future) {
            initRes.catchError((_) {});
          }
        } catch (_) {}
      });
    }

    return ComicSourceMeta(
      key: key,
      name: name,
      version: version,
      filePath: filePath,
      url: url,
      exploreTitles: exploreTitles,
      hasSearch: hasSearch,
      hasSettings: hasSettings,
      hasCategory: hasCategory,
    );
  }

  // ---------------------------------------------------------------------------
  // Per-source Settings (P1)
  // ---------------------------------------------------------------------------

  List<SourceSettingDef> getSourceSettingDefs(String sourceKey) {
    final raw = ComicJsEngine.instance.runCode('''
      (() => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.settings || typeof s.settings !== "object") return [];
        const out = [];
        for (const [k, v] of Object.entries(s.settings)) {
          if (!v || typeof v !== "object" || typeof v.type !== "string") continue;
          const opts = Array.isArray(v.options) ? v.options.map(o => {
            if (o && typeof o === "object") {
              return { value: String(o.value ?? ""), text: String(o.text ?? o.value ?? "") };
            }
            return { value: String(o ?? ""), text: String(o ?? "") };
          }) : [];
          out.push({
            key: k,
            title: String(v.title || k),
            type: String(v.type),
            defaultValue: ("default" in v) ? v.default : null,
            options: opts,
            buttonText: String(v.buttonText || "执行"),
          });
        }
        return out;
      })()
    ''');
    if (raw is! List) return const [];
    final defs = <SourceSettingDef>[];
    for (final item in raw) {
      if (item is! Map) continue;
      final opts = <SourceSettingOption>[];
      if (item['options'] is List) {
        for (final o in item['options'] as List) {
          if (o is Map) {
            opts.add(
              SourceSettingOption(
                value: o['value']?.toString() ?? '',
                text: o['text']?.toString() ?? o['value']?.toString() ?? '',
              ),
            );
          }
        }
      }
      defs.add(
        SourceSettingDef(
          key: item['key']?.toString() ?? '',
          title: item['title']?.toString() ?? '',
          type: item['type']?.toString() ?? 'input',
          defaultValue: item['defaultValue'],
          options: opts,
          buttonText: item['buttonText']?.toString() ?? '执行',
        ),
      );
    }
    return defs;
  }

  Map<String, dynamic> getSourceSettingValues(String sourceKey) {
    final defs = getSourceSettingDefs(sourceKey);
    final stored = ComicJsEngine.instance.getSourceSettings(sourceKey);
    final merged = <String, dynamic>{};
    for (final d in defs) {
      if (stored.containsKey(d.key)) {
        merged[d.key] = stored[d.key];
      } else {
        merged[d.key] = d.defaultValue;
      }
    }
    return merged;
  }

  void saveSourceSetting(String sourceKey, String settingKey, dynamic value) {
    ComicJsEngine.instance.saveSourceSetting(sourceKey, settingKey, value);
    notifyListeners();
  }

  void resetSourceSettings(String sourceKey) {
    ComicJsEngine.instance.resetSourceSettings(sourceKey);
    notifyListeners();
  }

  Future<void> invokeSettingCallback(String sourceKey, String settingKey) async {
    await _invokeAsync('''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.settings || !s.settings[${jsonEncode(settingKey)}]) return;
        const cb = s.settings[${jsonEncode(settingKey)}].callback;
        if (typeof cb === "function") {
          await cb.call(s);
        }
      })()
    ''');
  }

  // ---------------------------------------------------------------------------
  // Category & CategoryComics (Venera standard)
  // ---------------------------------------------------------------------------

  List<ComicCategoryOptionGroup> _parseOptionGroups(dynamic rawList) {
    if (rawList is! List) return const [];
    final groups = <ComicCategoryOptionGroup>[];
    for (final element in rawList) {
      if (element is! Map) continue;
      final entries = <ComicCategoryOptionEntry>[];
      final rawOpts = element['options'];
      if (rawOpts is List) {
        for (final rawOpt in rawOpts) {
          final s = rawOpt?.toString() ?? '';
          if (s.isEmpty) continue;
          final dash = s.indexOf('-');
          if (dash >= 0) {
            entries.add(
              ComicCategoryOptionEntry(
                value: s.substring(0, dash),
                label: s.substring(dash + 1),
              ),
            );
          } else {
            entries.add(ComicCategoryOptionEntry(value: s, label: s));
          }
        }
      }
      if (entries.isEmpty) continue;
      final notShowWhen = (element['notShowWhen'] as List?)
              ?.map((e) => e.toString())
              .toList() ??
          const <String>[];
      final showWhen = (element['showWhen'] as List?)
          ?.map((e) => e.toString())
          .toList();
      groups.add(
        ComicCategoryOptionGroup(
          label: element['label']?.toString() ?? '',
          options: entries,
          notShowWhen: notShowWhen,
          showWhen: showWhen,
        ),
      );
    }
    return groups;
  }

  Future<ComicCategorySchema?> loadCategorySchema(String sourceKey) async {
    final raw = await _invokeAsync('''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.category || !Array.isArray(s.category.parts)) return null;
        const parts = [];
        for (const p of s.category.parts) {
          if (!p) continue;
          const partName = String(p.name || "分类");
          const partType = String(p.type || "fixed");
          let cats = p.categories;
          if (partType === "dynamic" && !cats && typeof p.loader === "function") {
            try {
              cats = await p.loader();
            } catch (_) {
              cats = [];
            }
          }
          if (!Array.isArray(cats) || cats.length === 0) continue;
          const items = [];
          if (cats[0] && typeof cats[0] === "object") {
            for (const c of cats) {
              if (!c) continue;
              const t = c.target || {};
              const page = String(t.page || "category");
              const attrs = t.attributes || {};
              if (page === "category") {
                items.push({
                  label: String(c.label || attrs.category || ""),
                  action: "category",
                  category: String(attrs.category ?? c.label ?? ""),
                  param: attrs.param != null ? String(attrs.param) : null,
                });
              } else if (page === "search") {
                items.push({
                  label: String(c.label || attrs.keyword || ""),
                  action: "search",
                  keyword: String(attrs.keyword ?? c.label ?? ""),
                });
              }
            }
          } else {
            const itemType = String(p.itemType || "category");
            const params = Array.isArray(p.categoryParams) ? p.categoryParams : null;
            const groupParam = p.groupParam != null ? String(p.groupParam) : null;
            for (let i = 0; i < cats.length; i++) {
              const label = String(cats[i] ?? "");
              if (!label) continue;
              if (itemType === "category") {
                const prm = groupParam != null
                  ? groupParam
                  : (params && i < params.length && params[i] != null ? String(params[i]) : null);
                items.push({
                  label: label,
                  action: "category",
                  category: label,
                  param: prm,
                });
              } else if (itemType === "search") {
                items.push({ label: label, action: "search", keyword: label });
              } else if (itemType === "search_with_namespace") {
                items.push({ label: label, action: "search", keyword: partName + ":" + label });
              }
            }
          }
          if (items.length > 0) {
            parts.push({ name: partName, items: items });
          }
        }
        const optList = (s.categoryComics && Array.isArray(s.categoryComics.optionList))
          ? s.categoryComics.optionList
          : [];
        const hasOptLoader = Boolean(s.categoryComics && typeof s.categoryComics.optionLoader === "function");
        return {
          title: String(s.category.title || s.name || "分类"),
          parts: parts,
          optionList: optList,
          hasOptionLoader: hasOptLoader,
        };
      })()
    ''');
    if (raw is! Map) return null;
    final parts = <ComicCategoryPart>[];
    if (raw['parts'] is List) {
      for (final p in raw['parts'] as List) {
        if (p is! Map) continue;
        final items = <ComicCategoryItem>[];
        if (p['items'] is List) {
          for (final it in p['items'] as List) {
            if (it is! Map) continue;
            items.add(
              ComicCategoryItem(
                label: it['label']?.toString() ?? '',
                action: it['action']?.toString() ?? 'category',
                category: it['category']?.toString() ?? '',
                param: it['param']?.toString(),
                keyword: it['keyword']?.toString() ?? '',
              ),
            );
          }
        }
        if (items.isNotEmpty) {
          parts.add(
            ComicCategoryPart(
              name: p['name']?.toString() ?? '分类',
              items: items,
            ),
          );
        }
      }
    }
    return ComicCategorySchema(
      title: raw['title']?.toString() ?? '分类',
      parts: parts,
      optionList: _parseOptionGroups(raw['optionList']),
      hasOptionLoader: raw['hasOptionLoader'] == true,
    );
  }

  Future<List<ComicCategoryOptionGroup>> loadCategoryOptions(
    String sourceKey,
    String category,
    String? param,
    ComicCategorySchema schema,
  ) async {
    if (schema.hasOptionLoader) {
      try {
        final raw = await _invokeAsync('''
          (async () => {
            const s = ComicSource.sources[${jsonEncode(sourceKey)}];
            if (!s || !s.categoryComics || typeof s.categoryComics.optionLoader !== "function") return [];
            return await s.categoryComics.optionLoader(${jsonEncode(category)}, ${jsonEncode(param)});
          })()
        ''');
        final parsed = _parseOptionGroups(raw);
        if (parsed.isNotEmpty) {
          return parsed.where((g) => g.isVisibleFor(category)).toList();
        }
      } catch (_) {}
    }
    return schema.optionList.where((g) => g.isVisibleFor(category)).toList();
  }

  Future<ComicExplorePageData> loadCategoryComics(
    String sourceKey,
    String category,
    String? param,
    List<String> options,
    int page,
  ) async {
    final raw = await _invokeAsync('''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.categoryComics || typeof s.categoryComics.load !== "function") {
          throw new Error("该漫画源不支持分类浏览");
        }
        return await s.categoryComics.load(
          ${jsonEncode(category)},
          ${jsonEncode(param)},
          ${jsonEncode(options)},
          $page
        );
      })()
    ''');
    return _parseComicPageResult(sourceKey, raw);
  }

  Future<ComicExplorePageData> loadExplore(
    String sourceKey,
    int tabIndex,
    int page, {
    String? nextToken,
  }) async {
    final raw = await _invokeAsync(
      '''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.explore || !s.explore[$tabIndex]) {
          throw new Error("未找到发现页配置");
        }
        const tab = s.explore[$tabIndex];
        const t = String(tab.type || "");
        if (t === "singlePageWithMultiPart" || t === "multiPartPage") {
          return { __wc_type: t, __wc_data: await tab.load() };
        }
        if (typeof tab.load === "function") {
          return { __wc_type: t || "multiPageComicList", __wc_data: await tab.load($page) };
        }
        if (typeof tab.loadNext === "function") {
          return { __wc_type: t || "multiPageComicList", __wc_data: await tab.loadNext(${jsonEncode(nextToken)}) };
        }
        return { __wc_type: "multiPageComicList", __wc_data: { comics: [], maxPage: 1 } };
      })()
      ''',
    );
    return _parseComicPageResult(sourceKey, raw);
  }

  Future<ComicExplorePageData> search(
    String sourceKey,
    String keyword,
    int page,
  ) async {
    final raw = await _invokeAsync(
      '''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.search || typeof s.search.load !== "function") {
          throw new Error("该漫画源不支持搜索");
        }
        const opts = (s.search.optionList || []).map(o => {
          if (o && Array.isArray(o.options) && o.options.length > 0) {
            return String(o.options[0]).split("-")[0];
          }
          return "";
        });
        return await s.search.load(${jsonEncode(keyword)}, opts, $page);
      })()
      ''',
    );
    return _parseComicPageResult(sourceKey, raw);
  }

  Future<ComicDetail> loadComicDetail(String sourceKey, String comicId) async {
    final raw = await _invokeAsync(
      '''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.comic || typeof s.comic.loadInfo !== "function") {
          throw new Error("该漫画源不支持详情加载");
        }
        return await s.comic.loadInfo(${jsonEncode(comicId)});
      })()
      ''',
    );
    if (raw is! Map) {
      throw Exception('详情数据格式异常');
    }
    final map = Map<String, dynamic>.from(raw);
    final tags = <String, List<String>>{};
    if (map['tags'] is Map) {
      (map['tags'] as Map).forEach((k, v) {
        if (v is List) {
          tags[k.toString()] = v.map((e) => e.toString()).toList();
        }
      });
    }

    final chapters = <ComicChapter>[];
    final rawChapters = map['chapters'];
    if (rawChapters is Map) {
      rawChapters.forEach((k, v) {
        if (v is Map) {
          v.forEach((epId, epTitle) {
            chapters.add(
              ComicChapter(
                id: epId.toString(),
                title: epTitle.toString(),
                group: k.toString(),
              ),
            );
          });
        } else {
          chapters.add(
            ComicChapter(id: k.toString(), title: v.toString()),
          );
        }
      });
    } else if (rawChapters is List) {
      for (var i = 0; i < rawChapters.length; i++) {
        chapters.add(
          ComicChapter(id: '${i + 1}', title: rawChapters[i].toString()),
        );
      }
    }

    return ComicDetail(
      id: comicId,
      sourceKey: sourceKey,
      title: map['title']?.toString() ?? '未命名漫画',
      cover: map['cover']?.toString() ?? '',
      subtitle: map['subtitle']?.toString() ?? '',
      description: map['description']?.toString() ?? '',
      tags: tags,
      chapters: chapters,
      updateTime: map['updateTime']?.toString() ?? '',
    );
  }

  Future<List<String>> loadChapterImages(
    String sourceKey,
    String comicId,
    String epId,
  ) async {
    final raw = await _invokeAsync(
      '''
      (async () => {
        const s = ComicSource.sources[${jsonEncode(sourceKey)}];
        if (!s || !s.comic || typeof s.comic.loadEp !== "function") {
          throw new Error("该漫画源不支持加载章节图片");
        }
        return await s.comic.loadEp(${jsonEncode(comicId)}, ${jsonEncode(epId)});
      })()
      ''',
    );
    if (raw is Map && raw['images'] is List) {
      return (raw['images'] as List).map((e) => e.toString()).toList();
    }
    if (raw is List) {
      return raw.map((e) => e.toString()).toList();
    }
    return const [];
  }

  Future<ResolvedImageRequest> resolveImageRequest(
    String sourceKey,
    String url, {
    String? comicId,
    String? epId,
    bool isThumbnail = false,
  }) async {
    if (sourceKey.isEmpty || sourceKey == 'local') {
      return ResolvedImageRequest(url: url);
    }
    try {
      final raw = await _invokeAsync(
        '''
        (async () => {
          const s = ComicSource.sources[${jsonEncode(sourceKey)}];
          if (!s || !s.comic) return null;
          if (${isThumbnail ? 'true' : 'false'} && typeof s.comic.onThumbnailLoad === "function") {
            return await s.comic.onThumbnailLoad(${jsonEncode(url)});
          }
          if (typeof s.comic.onImageLoad === "function") {
            return await s.comic.onImageLoad(${jsonEncode(url)}, ${jsonEncode(comicId ?? '')}, ${jsonEncode(epId ?? '')});
          }
          return null;
        })()
        ''',
      );
      if (raw is Map) {
        final finalUrl = raw['url']?.toString();
        final headers = <String, String>{};
        if (raw['headers'] is Map) {
          (raw['headers'] as Map).forEach((k, v) {
            headers[k.toString()] = v.toString();
          });
        }
        return ResolvedImageRequest(
          url: (finalUrl != null && finalUrl.isNotEmpty) ? finalUrl : url,
          headers: headers,
        );
      }
    } catch (_) {}
    return ResolvedImageRequest(url: url);
  }

  Future<dynamic> _invokeAsync(String code) async {
    await ComicJsEngine.instance.ensureInit();
    final res = ComicJsEngine.instance.runCode(code);
    if (res is Future) {
      return await res;
    }
    if (res is JSInvokable) {
      res.free();
      return null;
    }
    return res;
  }

  ComicExplorePageData _parseComicPageResult(String sourceKey, dynamic raw) {
    String? explicitType;
    dynamic payload = raw;
    if (raw is Map && raw.containsKey('__wc_data')) {
      explicitType = raw['__wc_type']?.toString();
      payload = raw['__wc_data'];
    }

    final comics = <ComicSummary>[];
    final seenIds = <String>{};
    final parts = <ComicExplorePart>[];
    int maxPage = 1;
    String? nextToken;

    ComicSummary? toSummary(dynamic item) {
      if (item is! Map) return null;
      final id = item['id']?.toString() ?? '';
      final title = item['title']?.toString() ?? '';
      if (id.isEmpty && title.isEmpty) return null;
      return ComicSummary(
        id: id,
        sourceKey: sourceKey,
        title: title,
        cover: item['cover']?.toString() ?? '',
        subtitle: item['subTitle']?.toString() ??
            item['subtitle']?.toString() ??
            '',
        description: item['description']?.toString() ?? '',
        tags: (item['tags'] as List?)?.map((e) => e.toString()).toList() ??
            const [],
      );
    }

    void addUnique(ComicSummary c) {
      if (seenIds.add(c.id.isNotEmpty ? c.id : c.title)) {
        comics.add(c);
      }
    }

    if (explicitType == 'singlePageWithMultiPart' && payload is Map) {
      payload.forEach((partTitle, partList) {
        if (partList is List) {
          final partComics = <ComicSummary>[];
          for (final item in partList) {
            final c = toSummary(item);
            if (c != null) {
              partComics.add(c);
              addUnique(c);
            }
          }
          if (partComics.isNotEmpty) {
            parts.add(
              ComicExplorePart(
                title: partTitle.toString(),
                comics: partComics,
              ),
            );
          }
        }
      });
      maxPage = 1;
    } else if (explicitType == 'multiPartPage' && payload is List) {
      for (final part in payload) {
        if (part is Map && part['comics'] is List) {
          final partComics = <ComicSummary>[];
          for (final item in part['comics'] as List) {
            final c = toSummary(item);
            if (c != null) {
              partComics.add(c);
              addUnique(c);
            }
          }
          if (partComics.isNotEmpty) {
            parts.add(
              ComicExplorePart(
                title: part['title']?.toString() ?? '推荐',
                comics: partComics,
              ),
            );
          }
        }
      }
      maxPage = 1;
    } else if (payload is Map) {
      if (payload['maxPage'] is num) {
        maxPage = (payload['maxPage'] as num).toInt();
      }
      if (payload['next'] != null && payload['next'].toString().isNotEmpty) {
        nextToken = payload['next'].toString();
        if (maxPage <= 1) maxPage = 999;
      }
      if (payload['comics'] is List) {
        for (final item in payload['comics'] as List) {
          final c = toSummary(item);
          if (c != null) addUnique(c);
        }
      } else if (payload['data'] is List) {
        for (final item in payload['data'] as List) {
          if (item is List) {
            for (final sub in item) {
              final c = toSummary(sub);
              if (c != null) addUnique(c);
            }
          } else if (item is Map && item['comics'] is List) {
            final partComics = <ComicSummary>[];
            for (final sub in item['comics'] as List) {
              final c = toSummary(sub);
              if (c != null) {
                partComics.add(c);
                addUnique(c);
              }
            }
            if (partComics.isNotEmpty) {
              parts.add(
                ComicExplorePart(
                  title: item['title']?.toString() ?? '分区',
                  comics: partComics,
                ),
              );
            }
          } else {
            final c = toSummary(item);
            if (c != null) addUnique(c);
          }
        }
      } else {
        // Fallback: Map<String, List> (singlePageWithMultiPart without explicit type)
        payload.forEach((k, v) {
          if (v is List) {
            final partComics = <ComicSummary>[];
            for (final item in v) {
              final c = toSummary(item);
              if (c != null) {
                partComics.add(c);
                addUnique(c);
              }
            }
            if (partComics.isNotEmpty) {
              parts.add(ComicExplorePart(title: k.toString(), comics: partComics));
            }
          }
        });
      }
    } else if (payload is List) {
      for (final item in payload) {
        if (item is Map && item['comics'] is List) {
          final partComics = <ComicSummary>[];
          for (final sub in item['comics'] as List) {
            final c = toSummary(sub);
            if (c != null) {
              partComics.add(c);
              addUnique(c);
            }
          }
          if (partComics.isNotEmpty) {
            parts.add(
              ComicExplorePart(
                title: item['title']?.toString() ?? '分区',
                comics: partComics,
              ),
            );
          }
        } else {
          final c = toSummary(item);
          if (c != null) addUnique(c);
        }
      }
    }

    return ComicExplorePageData(
      comics: comics,
      maxPage: maxPage < 1 ? 1 : maxPage,
      parts: parts,
      nextToken: nextToken,
    );
  }
}
