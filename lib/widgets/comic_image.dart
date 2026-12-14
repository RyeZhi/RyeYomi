import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../engine/cover_cache.dart';
import '../engine/js_engine.dart';

/// Displays either a local image file or a Venera JS-source network image
/// (respecting `onThumbnailLoad` / `onImageLoad` headers and cookies).
class ComicImage extends StatefulWidget {
  const ComicImage({
    super.key,
    required this.sourceKey,
    required this.urlOrPath,
    this.comicId,
    this.epId,
    this.isLocal = false,
    this.isThumbnail = false,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.placeholderHeight,
    this.darkReaderPlaceholder = false,
    this.pageNumber,
    this.onImageDimensions,
  });

  final String sourceKey;
  final String urlOrPath;
  final String? comicId;
  final String? epId;
  final bool isLocal;
  final bool isThumbnail;
  final BoxFit fit;
  final double? width;
  final double? height;
  final double? placeholderHeight;
  final bool darkReaderPlaceholder;
  final int? pageNumber;
  final ValueChanged<Size>? onImageDimensions;

  @override
  State<ComicImage> createState() => _ComicImageState();
}

class _ComicImageState extends State<ComicImage> {
  static final Map<String, Uint8List> _memCache = {};
  static int _memCacheBytes = 0;
  static const int _maxMemCacheBytes = 24 * 1024 * 1024; // 24 MB strict RAM cap
  static final Map<String, Future<Uint8List?>> _inFlight = {};
  static final Map<String, Size> _dimCache = {};

  static void _putMemCache(String key, Uint8List data) {
    final old = _memCache.remove(key);
    if (old != null) _memCacheBytes -= old.lengthInBytes;
    _memCache[key] = data;
    _memCacheBytes += data.lengthInBytes;
    while (_memCache.length > 80 || _memCacheBytes > _maxMemCacheBytes) {
      if (_memCache.isEmpty) break;
      final firstKey = _memCache.keys.first;
      final removed = _memCache.remove(firstKey);
      if (removed != null) _memCacheBytes -= removed.lengthInBytes;
    }
  }

  Uint8List? _bytes;
  bool _loading = false;
  bool _failed = false;
  bool _dimReported = false;
  bool? _localExists;

  String get _cacheKey =>
      '${widget.sourceKey}|${widget.isThumbnail}|${widget.urlOrPath}';

  bool get _isLocalPath =>
      widget.isLocal || widget.urlOrPath.startsWith('/');

  @override
  void initState() {
    super.initState();
    // Synchronous memory cache hit so scrolling back never flashes a placeholder!
    if (!_isLocalPath && !widget.urlOrPath.startsWith('demo://')) {
      final cached = _memCache[_cacheKey];
      if (cached != null) {
        _bytes = cached;
      } else {
        _loadNetwork();
      }
    }
    _reportCachedDimensionsIfAny();
  }

  @override
  void didUpdateWidget(covariant ComicImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.urlOrPath != widget.urlOrPath ||
        oldWidget.sourceKey != widget.sourceKey ||
        oldWidget.isLocal != widget.isLocal) {
      _bytes = null;
      _failed = false;
      _dimReported = false;
      _localExists = null;
      if (!_isLocalPath && !widget.urlOrPath.startsWith('demo://')) {
        final cached = _memCache[_cacheKey];
        if (cached != null) {
          _bytes = cached;
        } else {
          _loadNetwork();
        }
      }
      _reportCachedDimensionsIfAny();
    }
  }

  void _reportCachedDimensionsIfAny() {
    final cb = widget.onImageDimensions;
    if (cb == null || _dimReported) return;
    final cachedSize = _dimCache[_cacheKey];
    if (cachedSize != null) {
      _dimReported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) cb(cachedSize);
      });
    }
  }

  void _resolveDimensionsOnce(ImageProvider provider) {
    final cb = widget.onImageDimensions;
    if (cb == null || _dimReported) return;
    final key = _cacheKey;
    final cachedSize = _dimCache[key];
    if (cachedSize != null) {
      _dimReported = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) cb(cachedSize);
      });
      return;
    }
    _dimReported = true;
    final stream = provider.resolve(ImageConfiguration.empty);
    late final ImageStreamListener listener;
    listener = ImageStreamListener(
      (info, _) {
        final sz = Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        );
        if (_dimCache.length > 400) {
          _dimCache.remove(_dimCache.keys.first);
        }
        _dimCache[key] = sz;
        stream.removeListener(listener);
        if (mounted) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) cb(sz);
          });
        }
      },
      onError: (_, _) => stream.removeListener(listener),
    );
    stream.addListener(listener);
  }

  Future<void> _loadNetwork() async {
    if (widget.urlOrPath.startsWith('novel_cover://')) {
      _loading = false;
      return;
    }
    if (widget.urlOrPath.isEmpty) {
      setState(() => _failed = true);
      return;
    }
    final cached = _memCache[_cacheKey];
    if (cached != null) {
      setState(() => _bytes = cached);
      return;
    }
    setState(() {
      _loading = true;
      _failed = false;
    });
    final key = _cacheKey;
    final future = _inFlight.putIfAbsent(key, () async {
      try {
        // 1. Check 20 MB LRU disk cache for cover thumbnails before hitting network
        if (widget.isThumbnail) {
          final diskBytes = await CoverDiskCache.instance.get(key);
          if (diskBytes != null && diskBytes.isNotEmpty) {
            _putMemCache(key, diskBytes);
            return diskBytes;
          }
        }
        await ComicJsEngine.instance.ensureInit();
        final ResolvedImageRequest req =
            await ComicSourceManager.instance.resolveImageRequest(
          widget.sourceKey,
          widget.urlOrPath,
          comicId: widget.comicId,
          epId: widget.epId,
          isThumbnail: widget.isThumbnail,
        );
        final headers = <String, dynamic>{
          'User-Agent': kDefaultWebUA,
          ...req.headers,
        };
        final resp = await ComicJsEngine.instance.dio.get<List<int>>(
          req.url,
          options: Options(
            responseType: ResponseType.bytes,
            headers: headers,
          ),
        );
        if (resp.statusCode == 200 &&
            resp.data != null &&
            resp.data!.isNotEmpty) {
          final data = Uint8List.fromList(resp.data!);
          _putMemCache(key, data);
          if (widget.isThumbnail) {
            CoverDiskCache.instance.put(key, data);
          }
          return data;
        }
        return null;
      } catch (_) {
        return null;
      } finally {
        _inFlight.remove(key);
      }
    });
    final data = await future;
    if (!mounted) return;
    if (data != null) {
      setState(() {
        _bytes = data;
        _loading = false;
      });
    } else {
      setState(() {
        _loading = false;
        _failed = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    if (widget.urlOrPath.startsWith('novel_cover://')) {
      final parts = widget.urlOrPath.replaceFirst('novel_cover://', '').split('/');
      final fmt = parts.isNotEmpty ? Uri.decodeComponent(parts[0]) : 'TXT';
      final title = parts.length > 1 ? Uri.decodeComponent(parts[1]) : '本地小说';
      final author = parts.length > 2 ? Uri.decodeComponent(parts[2]) : '';
      final dark = Theme.of(context).brightness == Brightness.dark;
      final paper = dark ? const Color(0xFF282724) : const Color(0xFFF3EFE6);
      final ink = dark ? const Color(0xFFEAE6DC) : const Color(0xFF23221F);
      final muted = dark ? const Color(0xFF9A958B) : const Color(0xFF7B766C);
      final rule = dark ? const Color(0xFF3E3C37) : const Color(0xFFD6D0C4);
      return Container(
        width: widget.width,
        height: widget.height,
        color: paper,
        padding: const EdgeInsets.all(8),
        child: Container(
          decoration: BoxDecoration(
            border: Border.all(color: rule, width: 0.8),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 7),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'NOVEL · $fmt',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontFamily: 'ReadingDisplay',
                  fontSize: 7.5,
                  letterSpacing: 1.0,
                  color: muted,
                ),
              ),
              const SizedBox(height: 4),
              Container(height: 0.6, color: rule),
              const Spacer(),
              Text(
                title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 10.5,
                  height: 1.3,
                  fontWeight: FontWeight.w700,
                  color: ink,
                ),
              ),
              const Spacer(),
              if (author.isNotEmpty)
                Text(
                  author,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 8.5, color: muted),
                ),
            ],
          ),
        ),
      );
    }
    if (widget.urlOrPath.startsWith('demo://')) {
      final token = widget.urlOrPath.replaceFirst('demo://', '');
      if (token.startsWith('page_')) {
        // Minimalist warm-paper comic page mockup for Showcase reader screenshots
        final parts = token.split('_');
        final pageNo = int.tryParse(parts.last) ?? 1;
        return Container(
          width: widget.width ?? double.infinity,
          height: widget.height ?? widget.placeholderHeight ?? 540,
          color: const Color(0xFFF6F4EE),
          padding: const EdgeInsets.all(18),
          child: Column(
            children: [
              Expanded(
                flex: 4,
                child: Container(
                  width: double.infinity,
                  decoration: BoxDecoration(
                    color: const Color(0xFFEAE6DC),
                    border: Border.all(
                      color: const Color(0xFF2B2B2B),
                      width: 1.2,
                    ),
                  ),
                  alignment: Alignment.center,
                  child: Text(
                    'SAMPLE PANEL · ${pageNo.toString().padLeft(2, '0')}A',
                    style: const TextStyle(
                      fontFamily: 'ReadingDisplay',
                      fontSize: 12,
                      letterSpacing: 1.6,
                      color: Color(0xFF5A564D),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 10),
              Expanded(
                flex: 3,
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFE4E0D5),
                          border: Border.all(
                            color: const Color(0xFF2B2B2B),
                            width: 1.2,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      flex: 2,
                      child: Container(
                        decoration: BoxDecoration(
                          color: const Color(0xFFEEEAE0),
                          border: Border.all(
                            color: const Color(0xFF2B2B2B),
                            width: 1.2,
                          ),
                        ),
                        alignment: Alignment.bottomRight,
                        padding: const EdgeInsets.all(10),
                        child: Text(
                          'P.${pageNo.toString().padLeft(2, '0')}',
                          style: const TextStyle(
                            fontFamily: 'ReadingDisplay',
                            fontSize: 11,
                            color: Color(0xFF6A655C),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      }
      final seed = int.tryParse(token) ?? 1;
      const palettes = [
        [Color(0xFF2B3A42), Color(0xFF4F6D7A)],
        [Color(0xFF3E4E50), Color(0xFF6B818C)],
        [Color(0xFF5D4A66), Color(0xFF8C7AA9)],
        [Color(0xFF4A5859), Color(0xFF7D938A)],
        [Color(0xFF6D4C41), Color(0xFFA1887F)],
        [Color(0xFF283593), Color(0xFF5C6BC0)],
        [Color(0xFF37474F), Color(0xFF78909C)],
        [Color(0xFF4E342E), Color(0xFF8D6E63)],
        [Color(0xFF2E4053), Color(0xFF5D6D7E)],
        [Color(0xFF334E58), Color(0xFF678D99)],
      ];
      final pair = palettes[seed % palettes.length];
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: pair,
          ),
        ),
        alignment: Alignment.bottomLeft,
        padding: const EdgeInsets.all(6),
        child: Text(
          'VOL.${seed.toString().padLeft(2, '0')}',
          style: const TextStyle(
            fontFamily: 'ReadingDisplay',
            fontSize: 9,
            color: Colors.white70,
            letterSpacing: 0.8,
          ),
        ),
      );
    }
    final dpr = MediaQuery.devicePixelRatioOf(context);
    final int? cacheW = widget.isThumbnail
        ? ((widget.width ?? 140) * dpr).round().clamp(120, 480)
        : null;

    if (_isLocalPath) {
      final file = File(widget.urlOrPath);
      _localExists ??= widget.urlOrPath.isNotEmpty && file.existsSync();
      if (!_localExists!) {
        return _placeholder(scheme, icon: Icons.broken_image_outlined);
      }
      final provider = FileImage(file);
      _resolveDimensionsOnce(provider);
      return Image(
        image: cacheW != null ? ResizeImage(provider, width: cacheW) : provider,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        frameBuilder: widget.darkReaderPlaceholder ? _readerFadeFrame : null,
        errorBuilder: (_, _, _) =>
            _placeholder(scheme, icon: Icons.broken_image_outlined),
      );
    }

    if (_bytes != null) {
      final provider = MemoryImage(_bytes!);
      _resolveDimensionsOnce(provider);
      return Image(
        image: cacheW != null ? ResizeImage(provider, width: cacheW) : provider,
        fit: widget.fit,
        width: widget.width,
        height: widget.height,
        gaplessPlayback: true,
        frameBuilder: widget.darkReaderPlaceholder ? _readerFadeFrame : null,
        errorBuilder: (_, _, _) =>
            _placeholder(scheme, icon: Icons.broken_image_outlined),
      );
    }

    if (_failed) {
      return GestureDetector(
        onTap: _loadNetwork,
        child: _placeholder(
          scheme,
          icon: Icons.refresh_rounded,
          label: widget.isThumbnail ? null : '点击重试',
        ),
      );
    }

    if (widget.darkReaderPlaceholder) {
      return Container(
        width: widget.width ?? double.infinity,
        height: widget.placeholderHeight ?? widget.height ?? 520,
        decoration: const BoxDecoration(
          color: Color(0xFF0D0D0D),
          border: Border(
            bottom: BorderSide(color: Color(0xFF1D1D1D), width: 0.6),
          ),
        ),
        child: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.pageNumber != null) ...[
                Text(
                  widget.pageNumber!.toString().padLeft(2, '0'),
                  style: TextStyle(
                    fontFamily: 'ReadingDisplay',
                    fontSize: 40,
                    fontWeight: FontWeight.w700,
                    letterSpacing: 3,
                    color: Colors.white.withValues(alpha: 0.16),
                  ),
                ),
                const SizedBox(height: 14),
              ],
              const SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 1.6,
                  color: Colors.white38,
                ),
              ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: widget.width,
      height: widget.placeholderHeight ?? widget.height,
      color: scheme.surfaceContainer,
      child: Center(
        child: _loading
            ? SizedBox(
                width: 18,
                height: 18,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: scheme.onSurfaceVariant.withValues(alpha: 0.6),
                ),
              )
            : Icon(
                Icons.menu_book_outlined,
                size: 20,
                color: scheme.onSurfaceVariant.withValues(alpha: 0.4),
              ),
      ),
    );
  }

  Widget _readerFadeFrame(
    BuildContext context,
    Widget child,
    int? frame,
    bool wasSynchronouslyLoaded,
  ) {
    if (wasSynchronouslyLoaded) return child;
    return AnimatedOpacity(
      opacity: frame == null ? 0.0 : 1.0,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
      child: child,
    );
  }

  Widget _placeholder(
    ColorScheme scheme, {
    required IconData icon,
    String? label,
  }) {
    if (widget.darkReaderPlaceholder) {
      return Container(
        width: widget.width ?? double.infinity,
        height: widget.placeholderHeight ?? widget.height ?? 520,
        decoration: const BoxDecoration(
          color: Color(0xFF0D0D0D),
          border: Border(
            bottom: BorderSide(color: Color(0xFF1D1D1D), width: 0.6),
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.pageNumber != null) ...[
              Text(
                widget.pageNumber!.toString().padLeft(2, '0'),
                style: TextStyle(
                  fontFamily: 'ReadingDisplay',
                  fontSize: 40,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 3,
                  color: Colors.white.withValues(alpha: 0.14),
                ),
              ),
              const SizedBox(height: 12),
            ],
            Icon(icon, size: 22, color: Colors.white38),
            if (label != null) ...[
              const SizedBox(height: 8),
              Text(
                label,
                style: const TextStyle(fontSize: 12, color: Colors.white54),
              ),
            ],
          ],
        ),
      );
    }
    return Container(
      width: widget.width,
      height: widget.placeholderHeight ?? widget.height,
      color: scheme.surfaceContainer,
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            icon,
            size: 22,
            color: scheme.onSurfaceVariant.withValues(alpha: 0.55),
          ),
          if (label != null) ...[
            const SizedBox(height: 6),
            Text(
              label,
              style: TextStyle(
                fontSize: 12,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
