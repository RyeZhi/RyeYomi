import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:crypto/crypto.dart';
import 'package:dio/dio.dart';
import 'package:enough_convert/enough_convert.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_qjs/flutter_qjs.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:path_provider/path_provider.dart';
import 'package:pointycastle/api.dart';
import 'package:pointycastle/asn1/asn1_parser.dart';
import 'package:pointycastle/asn1/primitives/asn1_integer.dart';
import 'package:pointycastle/asn1/primitives/asn1_sequence.dart';
import 'package:pointycastle/asymmetric/api.dart';
import 'package:pointycastle/asymmetric/pkcs1.dart';
import 'package:pointycastle/asymmetric/rsa.dart';
import 'package:pointycastle/block/aes.dart';
import 'package:pointycastle/block/modes/cbc.dart';
import 'package:pointycastle/block/modes/cfb.dart';
import 'package:pointycastle/block/modes/ecb.dart';
import 'package:pointycastle/block/modes/ofb.dart';
import 'package:uuid/uuid.dart';

import 'cookie_store.dart';

const String kDefaultWebUA =
    'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
    '(KHTML, like Gecko) Chrome/119.0.0.0 Safari/537.36';

/// Venera-compatible QuickJS runtime powering `.js` comic sources.
class ComicJsEngine {
  ComicJsEngine._();
  static final ComicJsEngine instance = ComicJsEngine._();

  FlutterQjs? _engine;
  Dio? _dio;
  PersistentCookieStore? _cookieStore;
  String _dataDir = '';
  bool _initialized = false;
  Future<void>? _initFuture;

  final Map<String, Map<String, dynamic>> _sourceData = {};
  final Map<int, _DocumentWrapper> _documents = {};
  final List<String> logs = [];

  Dio get dio => _dio!;
  String get dataDir => _dataDir;

  Future<void> ensureInit() {
    if (_initialized) return Future.value();
    return _initFuture ??= _doInit();
  }

  Future<void> _doInit() async {
    try {
      final dir = await getApplicationDocumentsDirectory();
      _dataDir = '${dir.path}/wenku_comic';
      await Directory(_dataDir).create(recursive: true);

      _cookieStore = await PersistentCookieStore.open(_dataDir);
      _dio = Dio(
        BaseOptions(
          connectTimeout: const Duration(seconds: 20),
          receiveTimeout: const Duration(seconds: 30),
          responseType: ResponseType.plain,
          validateStatus: (_) => true,
          headers: {'User-Agent': kDefaultWebUA},
        ),
      )..interceptors.add(CookieStoreInterceptor(_cookieStore!));

      _engine = FlutterQjs();
      _engine!.dispatch();

      final setGlobal =
          _engine!.evaluate('(key, value) => { this[key] = value; }');
      if (setGlobal is JSInvokable) {
        setGlobal(['sendMessage', _handleMessage]);
        setGlobal(['appVersion', '1.6.3']);
        setGlobal.free();
      }

      final initBytes = await rootBundle.load('assets/init.js');
      final initScript = utf8.decode(initBytes.buffer.asUint8List());
      _engine!.evaluate(initScript, name: '<init>');
      _initialized = true;
    } catch (e) {
      _initFuture = null;
      rethrow;
    }
  }

  dynamic runCode(String js, [String? name]) {
    if (!_initialized || _engine == null) {
      throw StateError('ComicJsEngine not initialized');
    }
    return _engine!.evaluate(js, name: name);
  }

  void _log(String level, String title, String content) {
    final entry = '[$level] $title: $content';
    logs.add(entry);
    if (logs.length > 200) logs.removeAt(0);
    if (kDebugMode) {
      debugPrint(entry);
    }
  }

  Map<String, dynamic> _getSourceDataMap(String key) {
    return _sourceData.putIfAbsent(key, () {
      final file = File('$_dataDir/source_data_$key.json');
      if (file.existsSync()) {
        try {
          final decoded = jsonDecode(file.readAsStringSync());
          if (decoded is Map) {
            return Map<String, dynamic>.from(decoded);
          }
        } catch (_) {}
      }
      return <String, dynamic>{};
    });
  }

  void _saveSourceDataMap(String key) {
    try {
      final file = File('$_dataDir/source_data_$key.json');
      file.writeAsStringSync(jsonEncode(_sourceData[key] ?? {}));
    } catch (_) {}
  }

  Map<String, dynamic> getSourceSettings(String key) {
    final stored = _getSourceDataMap(key)['settings'];
    if (stored is Map) {
      return Map<String, dynamic>.from(stored);
    }
    return <String, dynamic>{};
  }

  void saveSourceSetting(String key, String settingKey, dynamic value) {
    final map = _getSourceDataMap(key);
    final settings = map['settings'] is Map
        ? Map<String, dynamic>.from(map['settings'] as Map)
        : <String, dynamic>{};
    settings[settingKey] = value;
    map['settings'] = settings;
    _saveSourceDataMap(key);
  }

  void resetSourceSettings(String key) {
    final map = _getSourceDataMap(key);
    map.remove('settings');
    _saveSourceDataMap(key);
  }

  Object? _handleMessage(dynamic message) {
    if (message is! Map) return null;
    final method = message['method']?.toString();
    if (method == null) return null;
    try {
      switch (method) {
        case 'log':
          _log(
            message['level']?.toString() ?? 'info',
            message['title']?.toString() ?? 'JS',
            message['content']?.toString() ?? '',
          );
          return null;
        case 'load_data':
          final key = message['key'].toString();
          final dataKey = message['data_key'].toString();
          return _getSourceDataMap(key)[dataKey];
        case 'save_data':
          final key = message['key'].toString();
          final dataKey = message['data_key'].toString();
          _getSourceDataMap(key)[dataKey] = message['data'];
          _saveSourceDataMap(key);
          return null;
        case 'delete_data':
          final key = message['key'].toString();
          final dataKey = message['data_key'].toString();
          _getSourceDataMap(key).remove(dataKey);
          _saveSourceDataMap(key);
          return null;
        case 'load_setting':
          final key = message['key'].toString();
          final settingKey = message['setting_key'].toString();
          final stored = _getSourceDataMap(key)['settings'];
          if (stored is Map && stored.containsKey(settingKey)) {
            return stored[settingKey];
          }
          // Fall back to default value declared on JS source object.
          // Handle both `{ default: ... }` descriptor objects AND direct values
          // (some sources overwrite `this.settings.base_url = str` directly).
          final def = runCode(
            '(() => { const s = ComicSource.sources[${jsonEncode(key)}]; '
            'if (!s || !s.settings) return null; '
            'const entry = s.settings[${jsonEncode(settingKey)}]; '
            'if (entry && typeof entry === "object") { '
            '  if ("default" in entry) return entry.default; '
            '  if ("type" in entry || "title" in entry) return null; '
            '} '
            'return entry !== undefined ? entry : null; })()',
          );
          return def;
        case 'isLogged':
          final key = message['key'].toString();
          return _getSourceDataMap(key)['account'] != null;
        case 'http':
          return _http(Map<String, dynamic>.from(message));
        case 'html':
          return _handleHtml(Map<String, dynamic>.from(message));
        case 'convert':
          return _convert(Map<String, dynamic>.from(message));
        case 'cookie':
          return _handleCookie(Map<String, dynamic>.from(message));
        case 'random':
          final min = (message['min'] as num?) ?? 0;
          final max = (message['max'] as num?) ?? 1;
          final type = message['type']?.toString() ?? 'int';
          final v = min + (max - min) * math.Random().nextDouble();
          return type == 'double' ? v : v.toInt();
        case 'uuid':
          return const Uuid().v1();
        case 'delay':
          final ms = (message['time'] as num?)?.toInt() ?? 0;
          return Future.delayed(Duration(milliseconds: ms));
        case 'getLocale':
          return 'zh_CN';
        case 'getPlatform':
          return Platform.operatingSystem;
        case 'setClipboard':
          return Clipboard.setData(
            ClipboardData(text: message['text']?.toString() ?? ''),
          );
        case 'getClipboard':
          return Clipboard.getData(Clipboard.kTextPlain).then((d) => d?.text);
        case 'UI':
          return null;
        case 'compute':
          return _handleCompute(Map<String, dynamic>.from(message));
        default:
          return null;
      }
    } catch (e) {
      _log('error', 'JsEngine', 'Method $method error: $e');
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _http(Map<String, dynamic> req) async {
    Response? response;
    String? error;
    try {
      final headers = <String, dynamic>{};
      if (req['headers'] is Map) {
        (req['headers'] as Map).forEach((k, v) {
          if (v != null) {
            final keyStr = k.toString();
            // Internal Venera client selector header — never send over wire.
            if (keyStr.toLowerCase() == 'http_client') return;
            headers[keyStr] = v;
          }
        });
      }
      // Dart HttpClient only auto-decompresses gzip/deflate, NOT br/zstd.
      // Strip br/zstd so servers don't send unreadable Brotli bytes.
      String? aeKey;
      for (final k in headers.keys) {
        if (k.toLowerCase() == 'accept-encoding') {
          aeKey = k;
          break;
        }
      }
      if (aeKey != null) {
        final cleaned = headers[aeKey]
            .toString()
            .split(',')
            .map((e) => e.trim())
            .where((e) {
          final low = e.toLowerCase();
          return e.isNotEmpty && low != 'br' && low != 'zstd';
        }).toList();
        if (cleaned.isEmpty) {
          headers.remove(aeKey);
        } else {
          headers[aeKey] = cleaned.join(', ');
        }
      }
      if (!headers.keys.any((k) => k.toLowerCase() == 'user-agent')) {
        headers['User-Agent'] = kDefaultWebUA;
      }
      response = await _dio!.request(
        req['url'].toString(),
        data: req['data'],
        options: Options(
          method: req['http_method']?.toString() ?? 'GET',
          responseType:
              req['bytes'] == true ? ResponseType.bytes : ResponseType.plain,
          headers: headers,
          followRedirects: true,
          maxRedirects: 8,
          receiveDataWhenStatusError: true,
        ),
      );
    } catch (e) {
      error = e.toString();
    }

    final respHeaders = <String, String>{};
    response?.headers.forEach((name, values) {
      respHeaders[name] = values.join(',');
    });

    dynamic body = response?.data;
    if (body is! Uint8List && body is List<int>) {
      body = Uint8List.fromList(body);
    }

    return {
      'status': response?.statusCode,
      'headers': respHeaders,
      'body': body,
      'error': error,
    };
  }

  dynamic _handleCookie(Map<String, dynamic> data) {
    final fn = data['function']?.toString();
    final url = data['url']?.toString() ?? '';
    final uri = Uri.tryParse(url);
    if (uri == null || _cookieStore == null) return null;
    switch (fn) {
      case 'set':
        final list = (data['cookies'] as List?) ?? const [];
        final cookies = list.whereType<Map>().map((e) {
          final c = Cookie(
            e['name']?.toString() ?? '',
            e['value']?.toString() ?? '',
          );
          if (e['domain'] != null) c.domain = e['domain'].toString();
          return c;
        }).toList();
        _cookieStore!.saveFromResponse(uri, cookies);
        return null;
      case 'get':
        return _cookieStore!
            .loadForRequest(uri)
            .map(
              (c) => {
                'name': c.name,
                'value': c.value,
                'domain': c.domain,
                'path': c.path,
                'secure': c.secure,
                'httpOnly': c.httpOnly,
                'session': c.expires == null,
              },
            )
            .toList();
      case 'delete':
        _cookieStore!.deleteUri(uri);
        return null;
      default:
        return null;
    }
  }

  Object? _handleHtml(Map<String, dynamic> data) {
    final fn = data['function']?.toString();
    switch (fn) {
      case 'parse':
        if (_documents.length > 12) {
          _documents.remove(_documents.keys.first);
        }
        _documents[(data['key'] as num).toInt()] =
            _DocumentWrapper.parse(data['data']?.toString() ?? '');
        return null;
      case 'dispose':
        _documents.remove((data['key'] as num).toInt());
        return null;
      case 'querySelector':
        return _documents[(data['key'] as num).toInt()]
            ?.querySelector(data['query'].toString());
      case 'querySelectorAll':
        return _documents[(data['key'] as num).toInt()]
                ?.querySelectorAll(data['query'].toString()) ??
            const <int>[];
      case 'getElementById':
        return _documents[(data['key'] as num).toInt()]
            ?.getElementById(data['id'].toString());
      case 'getText':
        return _documents[(data['doc'] as num).toInt()]
            ?.elementGetText((data['key'] as num).toInt());
      case 'getAttributes':
        return _documents[(data['doc'] as num).toInt()]
                ?.elementGetAttributes((data['key'] as num).toInt()) ??
            const <String, String>{};
      case 'dom_querySelector':
        return _documents[(data['doc'] as num).toInt()]?.elementQuerySelector(
          (data['key'] as num).toInt(),
          data['query'].toString(),
        );
      case 'dom_querySelectorAll':
        return _documents[(data['doc'] as num).toInt()]
                ?.elementQuerySelectorAll(
              (data['key'] as num).toInt(),
              data['query'].toString(),
            ) ??
            const <int>[];
      case 'getChildren':
        return _documents[(data['doc'] as num).toInt()]
                ?.elementGetChildren((data['key'] as num).toInt()) ??
            const <int>[];
      case 'getNodes':
        return _documents[(data['doc'] as num).toInt()]
                ?.elementGetNodes((data['key'] as num).toInt()) ??
            const <int>[];
      case 'getInnerHTML':
        return _documents[(data['doc'] as num).toInt()]
            ?.elementGetInnerHTML((data['key'] as num).toInt());
      case 'getParent':
        return _documents[(data['doc'] as num).toInt()]
            ?.elementGetParent((data['key'] as num).toInt());
      case 'node_text':
        return _documents[(data['doc'] as num).toInt()]
            ?.nodeGetText((data['key'] as num).toInt());
      case 'node_type':
        return _documents[(data['doc'] as num).toInt()]
            ?.nodeType((data['key'] as num).toInt());
      case 'node_to_element':
      case 'node_toElement':
        return _documents[(data['doc'] as num).toInt()]
            ?.nodeToElement((data['key'] as num).toInt());
      case 'getClassNames':
        return _documents[(data['doc'] as num).toInt()]
                ?.getClassNames((data['key'] as num).toInt()) ??
            const <String>[];
      case 'getId':
        return _documents[(data['doc'] as num).toInt()]
            ?.getId((data['key'] as num).toInt());
      case 'getLocalName':
        return _documents[(data['doc'] as num).toInt()]
            ?.getLocalName((data['key'] as num).toInt());
      case 'getPreviousSibling':
        return _documents[(data['doc'] as num).toInt()]
            ?.getPreviousSibling((data['key'] as num).toInt());
      case 'getNextSibling':
        return _documents[(data['doc'] as num).toInt()]
            ?.getNextSibling((data['key'] as num).toInt());
      default:
        return null;
    }
  }

  Object? _handleCompute(Map<String, dynamic> data) {
    final func = data['function'];
    final args = data['args'];
    if (func is JSInvokable) {
      func.free();
      throw ArgumentError('compute function must be a string');
    }
    if (func is! String) {
      throw ArgumentError('compute function must be a string');
    }
    final argList = args is List ? args : const <dynamic>[];
    final invoker = _engine!.evaluate(
      '(fnStr, args) => { '
      'const fn = (0, eval)("(" + fnStr + ")"); '
      'return Promise.resolve(fn(...args)); '
      '}',
    );
    if (invoker is JSInvokable) {
      try {
        return invoker([func, argList]);
      } finally {
        invoker.free();
      }
    }
    return null;
  }

  Uint8List _toBytes(dynamic v) {
    if (v is Uint8List) return v;
    if (v is List<int>) return Uint8List.fromList(v);
    if (v is List) return Uint8List.fromList(v.cast<int>());
    if (v is String) return Uint8List.fromList(utf8.encode(v));
    return Uint8List(0);
  }

  Object? _convert(Map<String, dynamic> data) {
    final type = data['type']?.toString() ?? '';
    final value = data['value'];
    final isEncode = data['isEncode'] == true;
    try {
      switch (type) {
        case 'utf8':
          return isEncode
              ? Uint8List.fromList(utf8.encode(value.toString()))
              : utf8.decode(_toBytes(value), allowMalformed: true);
        case 'gbk':
          const codec = GbkCodec();
          return isEncode
              ? Uint8List.fromList(codec.encode(value.toString()))
              : codec.decode(_toBytes(value));
        case 'base64':
          return isEncode
              ? base64Encode(_toBytes(value))
              : base64Decode(value.toString());
        case 'md5':
          return Uint8List.fromList(md5.convert(_toBytes(value)).bytes);
        case 'sha1':
          return Uint8List.fromList(sha1.convert(_toBytes(value)).bytes);
        case 'sha256':
          return Uint8List.fromList(sha256.convert(_toBytes(value)).bytes);
        case 'sha512':
          return Uint8List.fromList(sha512.convert(_toBytes(value)).bytes);
        case 'hmac':
          final key = _toBytes(data['key']);
          final hashName = data['hash']?.toString() ?? 'sha256';
          final algo = switch (hashName) {
            'md5' => md5,
            'sha1' => sha1,
            'sha256' => sha256,
            'sha512' => sha512,
            _ => sha256,
          };
          final digest = Hmac(algo, key).convert(_toBytes(value));
          return data['isString'] == true
              ? digest.toString()
              : Uint8List.fromList(digest.bytes);
        case 'aes-ecb':
          return _processBlockCipher(
            ECBBlockCipher(AESEngine())
              ..init(isEncode, KeyParameter(_toBytes(data['key']))),
            _toBytes(value),
          );
        case 'aes-cbc':
          return _processBlockCipher(
            CBCBlockCipher(AESEngine())
              ..init(
                isEncode,
                ParametersWithIV(
                  KeyParameter(_toBytes(data['key'])),
                  _toBytes(data['iv']),
                ),
              ),
            _toBytes(value),
          );
        case 'aes-cfb':
          return _processBlockCipher(
            CFBBlockCipher(AESEngine(), (data['blockSize'] as num).toInt())
              ..init(
                isEncode,
                ParametersWithIV(
                  KeyParameter(_toBytes(data['key'])),
                  _toBytes(data['iv']),
                ),
              ),
            _toBytes(value),
          );
        case 'aes-ofb':
          return _processBlockCipher(
            OFBBlockCipher(AESEngine(), (data['blockSize'] as num).toInt())
              ..init(isEncode, KeyParameter(_toBytes(data['key']))),
            _toBytes(value),
          );
        case 'rsa':
          if (!isEncode) {
            final cipher = PKCS1Encoding(RSAEngine())
              ..init(
                false,
                PrivateKeyParameter<RSAPrivateKey>(
                  _parsePrivateKey(data['key'].toString()),
                ),
              );
            return _processAsymmetric(cipher, _toBytes(value));
          }
          return null;
        default:
          return value;
      }
    } catch (e) {
      _log('error', 'Convert', 'Failed to convert $type: $e');
      return null;
    }
  }

  Uint8List _processBlockCipher(BlockCipher cipher, Uint8List input) {
    final result = Uint8List(input.length);
    var offset = 0;
    while (offset < input.length) {
      offset += cipher.processBlock(input, offset, result, offset);
    }
    return result;
  }

  RSAPrivateKey _parsePrivateKey(String privateKeyString) {
    final der = base64Decode(privateKeyString);
    var parser = ASN1Parser(der);
    final top = parser.nextObject() as ASN1Sequence;
    final pk = top.elements![2];
    parser = ASN1Parser(pk.valueBytes!);
    final seq = parser.nextObject() as ASN1Sequence;
    return RSAPrivateKey(
      (seq.elements![1] as ASN1Integer).integer!,
      (seq.elements![3] as ASN1Integer).integer!,
      (seq.elements![4] as ASN1Integer).integer!,
      (seq.elements![5] as ASN1Integer).integer!,
    );
  }

  Uint8List _processAsymmetric(AsymmetricBlockCipher engine, Uint8List input) {
    final blocks = input.length ~/ engine.inputBlockSize +
        (input.length % engine.inputBlockSize != 0 ? 1 : 0);
    final out = Uint8List(blocks * engine.outputBlockSize);
    var inOff = 0;
    var outOff = 0;
    while (inOff < input.length) {
      final chunk = (inOff + engine.inputBlockSize <= input.length)
          ? engine.inputBlockSize
          : input.length - inOff;
      outOff += engine.processBlock(input, inOff, chunk, out, outOff);
      inOff += chunk;
    }
    return out.length == outOff ? out : out.sublist(0, outOff);
  }
}

class _DocumentWrapper {
  _DocumentWrapper.parse(String raw) : doc = html.parse(raw);

  final dom.Document doc;
  final List<dom.Element> elements = [];
  final List<dom.Node> nodes = [];

  int? querySelector(String q) {
    final el = doc.querySelector(q);
    if (el == null) return null;
    elements.add(el);
    return elements.length - 1;
  }

  List<int> querySelectorAll(String q) {
    final list = <int>[];
    for (final el in doc.querySelectorAll(q)) {
      elements.add(el);
      list.add(elements.length - 1);
    }
    return list;
  }

  int? getElementById(String id) {
    final el = doc.getElementById(id);
    if (el == null) return null;
    elements.add(el);
    return elements.length - 1;
  }

  String elementGetText(int k) => elements[k].text;

  Map<String, String> elementGetAttributes(int k) => elements[k]
      .attributes
      .map((key, value) => MapEntry(key.toString(), value));

  String elementGetInnerHTML(int k) => elements[k].innerHtml;

  int? elementGetParent(int k) {
    final p = elements[k].parent;
    if (p == null) return null;
    elements.add(p);
    return elements.length - 1;
  }

  int? elementQuerySelector(int k, String q) {
    final el = elements[k].querySelector(q);
    if (el == null) return null;
    elements.add(el);
    return elements.length - 1;
  }

  List<int> elementQuerySelectorAll(int k, String q) {
    final list = <int>[];
    for (final el in elements[k].querySelectorAll(q)) {
      elements.add(el);
      list.add(elements.length - 1);
    }
    return list;
  }

  List<int> elementGetChildren(int k) {
    final list = <int>[];
    for (final el in elements[k].children) {
      elements.add(el);
      list.add(elements.length - 1);
    }
    return list;
  }

  List<int> elementGetNodes(int k) {
    final list = <int>[];
    for (final n in elements[k].nodes) {
      nodes.add(n);
      list.add(nodes.length - 1);
    }
    return list;
  }

  String? nodeGetText(int k) => nodes[k].text;

  String nodeType(int k) => switch (nodes[k].nodeType) {
        dom.Node.ELEMENT_NODE => 'element',
        dom.Node.TEXT_NODE => 'text',
        dom.Node.COMMENT_NODE => 'comment',
        dom.Node.DOCUMENT_NODE => 'document',
        _ => 'unknown',
      };

  int? nodeToElement(int k) {
    if (nodes[k] is dom.Element) {
      elements.add(nodes[k] as dom.Element);
      return elements.length - 1;
    }
    return null;
  }

  List<String> getClassNames(int k) => elements[k].classes.toList();
  String getId(int k) => elements[k].id;
  String? getLocalName(int k) => elements[k].localName;

  int? getPreviousSibling(int k) {
    final el = elements[k].previousElementSibling;
    if (el == null) return null;
    elements.add(el);
    return elements.length - 1;
  }

  int? getNextSibling(int k) {
    final el = elements[k].nextElementSibling;
    if (el == null) return null;
    elements.add(el);
    return elements.length - 1;
  }
}
