import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// Lightweight 20 MB LRU disk cache for online comic cover thumbnails.
/// Never touches shelf data, bookmarks, history, or local/downloaded comics.
class CoverDiskCache {
  CoverDiskCache._();
  static final CoverDiskCache instance = CoverDiskCache._();

  static const int maxBytes = 20 * 1024 * 1024; // 20 MB

  Directory? _dir;
  bool _evicting = false;

  Future<Directory> _ensureDir() async {
    if (_dir != null) return _dir!;
    final tmp = await getTemporaryDirectory();
    final dir = Directory('${tmp.path}/ryeyomi_cover_cache');
    await dir.create(recursive: true);
    _dir = dir;
    return dir;
  }

  String _fileName(String key) => md5.convert(utf8.encode(key)).toString();

  Future<Uint8List?> get(String key) async {
    try {
      final dir = await _ensureDir();
      final file = File('${dir.path}/${_fileName(key)}.img');
      if (!file.existsSync()) return null;
      final bytes = await file.readAsBytes();
      if (bytes.isEmpty) return null;
      // Touch modified time for LRU ordering (best-effort)
      file.setLastModified(DateTime.now()).catchError((_) => file);
      return bytes;
    } catch (_) {
      return null;
    }
  }

  Future<void> put(String key, Uint8List bytes) async {
    if (bytes.isEmpty || bytes.length > 4 * 1024 * 1024) return;
    try {
      final dir = await _ensureDir();
      final file = File('${dir.path}/${_fileName(key)}.img');
      await file.writeAsBytes(bytes, flush: false);
      _evictIfNeeded();
    } catch (_) {}
  }

  Future<void> _evictIfNeeded() async {
    if (_evicting) return;
    _evicting = true;
    try {
      final dir = await _ensureDir();
      final files = dir.listSync().whereType<File>().toList();
      final stats = <(File, int, DateTime)>[];
      var total = 0;
      for (final f in files) {
        try {
          final st = f.statSync();
          total += st.size;
          stats.add((f, st.size, st.modified));
        } catch (_) {}
      }
      if (total <= maxBytes) return;
      // Oldest first
      stats.sort((a, b) => a.$3.compareTo(b.$3));
      final target = (maxBytes * 0.8).round();
      for (final entry in stats) {
        if (total <= target) break;
        try {
          await entry.$1.delete();
          total -= entry.$2;
        } catch (_) {}
      }
    } catch (_) {
    } finally {
      _evicting = false;
    }
  }

  Future<int> getTotalBytes() async {
    try {
      final dir = await _ensureDir();
      var total = 0;
      for (final f in dir.listSync().whereType<File>()) {
        try {
          total += f.lengthSync();
        } catch (_) {}
      }
      return total;
    } catch (_) {
      return 0;
    }
  }

  Future<void> clear() async {
    try {
      final dir = await _ensureDir();
      for (final f in dir.listSync().whereType<File>()) {
        try {
          await f.delete();
        } catch (_) {}
      }
    } catch (_) {}
  }
}
