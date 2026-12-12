import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

/// Lightweight persistent cookie store compatible with Venera's JS Cookie API.
class PersistentCookieStore {
  PersistentCookieStore._(this._file);

  final File _file;
  final Map<String, Map<String, _StoredCookie>> _store = {};

  static Future<PersistentCookieStore> open(String dirPath) async {
    final file = File('$dirPath/cookies.json');
    final instance = PersistentCookieStore._(file);
    await instance._load();
    return instance;
  }

  Future<void> _load() async {
    if (!await _file.exists()) return;
    try {
      final raw = jsonDecode(await _file.readAsString());
      if (raw is Map<String, dynamic>) {
        for (final entry in raw.entries) {
          if (entry.value is Map) {
            final hostMap = <String, _StoredCookie>{};
            (entry.value as Map).forEach((k, v) {
              if (v is Map) {
                hostMap[k.toString()] = _StoredCookie.fromJson(
                  Map<String, dynamic>.from(v),
                );
              }
            });
            _store[entry.key] = hostMap;
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _save() async {
    try {
      await _file.parent.create(recursive: true);
      final encoded = <String, dynamic>{};
      _store.forEach((host, cookies) {
        encoded[host] = cookies.map((k, v) => MapEntry(k, v.toJson()));
      });
      await _file.writeAsString(jsonEncode(encoded));
    } catch (_) {}
  }

  void saveFromResponse(Uri uri, List<Cookie> cookies) {
    final now = DateTime.now();
    for (final c in cookies) {
      final domain = (c.domain ?? uri.host).toLowerCase().replaceFirst(
            RegExp(r'^\.'),
            '',
          );
      final bucket = _store.putIfAbsent(domain, () => {});
      if ((c.maxAge != null && c.maxAge! <= 0) ||
          (c.expires != null && c.expires!.isBefore(now))) {
        bucket.remove(c.name);
      } else {
        bucket[c.name] = _StoredCookie(
          name: c.name,
          value: c.value,
          domain: domain,
          path: c.path ?? '/',
          expires: c.expires,
          secure: c.secure,
          httpOnly: c.httpOnly,
        );
      }
    }
    _save();
  }

  List<Cookie> loadForRequest(Uri uri) {
    final host = uri.host.toLowerCase();
    final now = DateTime.now();
    final result = <Cookie>[];
    for (final entry in _store.entries) {
      final domain = entry.key;
      if (host == domain || host.endsWith('.$domain')) {
        for (final sc in entry.value.values) {
          if (sc.expires != null && sc.expires!.isBefore(now)) continue;
          if (sc.secure && uri.scheme != 'https') continue;
          final cookie = Cookie(sc.name, sc.value)
            ..domain = sc.domain
            ..path = sc.path
            ..expires = sc.expires
            ..secure = sc.secure
            ..httpOnly = sc.httpOnly;
          result.add(cookie);
        }
      }
    }
    return result;
  }

  void deleteUri(Uri uri) {
    final host = uri.host.toLowerCase();
    _store.removeWhere((domain, _) => host == domain || host.endsWith('.$domain'));
    _save();
  }
}

class _StoredCookie {
  _StoredCookie({
    required this.name,
    required this.value,
    required this.domain,
    required this.path,
    this.expires,
    this.secure = false,
    this.httpOnly = false,
  });

  final String name;
  final String value;
  final String domain;
  final String path;
  final DateTime? expires;
  final bool secure;
  final bool httpOnly;

  Map<String, dynamic> toJson() => {
        'name': name,
        'value': value,
        'domain': domain,
        'path': path,
        if (expires != null) 'expires': expires!.toIso8601String(),
        'secure': secure,
        'httpOnly': httpOnly,
      };

  factory _StoredCookie.fromJson(Map<String, dynamic> json) => _StoredCookie(
        name: json['name']?.toString() ?? '',
        value: json['value']?.toString() ?? '',
        domain: json['domain']?.toString() ?? '',
        path: json['path']?.toString() ?? '/',
        expires: json['expires'] != null
            ? DateTime.tryParse(json['expires'].toString())
            : null,
        secure: json['secure'] == true,
        httpOnly: json['httpOnly'] == true,
      );
}

class CookieStoreInterceptor extends Interceptor {
  CookieStoreInterceptor(this.store);
  final PersistentCookieStore store;

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    final cookies = store.loadForRequest(options.uri);
    if (cookies.isNotEmpty) {
      final existing = options.headers['cookie'] ?? options.headers['Cookie'];
      final cookieHeader = cookies.map((c) => '${c.name}=${c.value}').join('; ');
      options.headers['Cookie'] =
          existing != null && existing.toString().isNotEmpty
              ? '$existing; $cookieHeader'
              : cookieHeader;
    }
    handler.next(options);
  }

  @override
  void onResponse(Response response, ResponseInterceptorHandler handler) {
    final setCookies = response.headers['set-cookie'];
    if (setCookies != null && setCookies.isNotEmpty) {
      final parsed = <Cookie>[];
      for (final raw in setCookies) {
        try {
          parsed.add(Cookie.fromSetCookieValue(raw));
        } catch (_) {}
      }
      if (parsed.isNotEmpty) {
        store.saveFromResponse(response.requestOptions.uri, parsed);
      }
    }
    handler.next(response);
  }
}
