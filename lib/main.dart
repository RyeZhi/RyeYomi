import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'engine/comic_source_manager.dart';
import 'engine/download_manager.dart';
import 'engine/library_store.dart';
import 'engine/update_checker.dart';
import 'pages/explore_page.dart';
import 'pages/local_page.dart';
import 'pages/my_page.dart';
import 'pages/shelf_page.dart';
import 'theme/archive_icons.dart';
import 'theme/archive_motion.dart';
import 'theme/archive_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Cap decoded image cache to 75 MB / 200 images to prevent RAM bloat & GC jank
  PaintingBinding.instance.imageCache.maximumSizeBytes = 75 << 20;
  PaintingBinding.instance.imageCache.maximumSize = 200;
  unawaited(SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge));
  final store = await LibraryStore.load();
  unawaited(ComicSourceManager.instance.init());
  unawaited(DownloadManager.instance.init());
  runApp(RyeYomiApp(store: store));
}

class RyeYomiApp extends StatelessWidget {
  const RyeYomiApp({super.key, required this.store});

  final LibraryStore store;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: store.themeEpoch,
      builder: (context, _, child) {
        final platformBrightness =
            WidgetsBinding.instance.platformDispatcher.platformBrightness;
        final resolvedBrightness = switch (store.themeMode) {
          ThemeMode.light => Brightness.light,
          ThemeMode.dark => Brightness.dark,
          ThemeMode.system => platformBrightness,
        };
        SystemChrome.setSystemUIOverlayStyle(
          archiveSystemUiStyle(resolvedBrightness),
        );
        return MaterialApp(
          title: 'RyeYomi',
          debugShowCheckedModeBanner: false,
          themeMode: store.themeMode,
          theme: buildArchiveTheme(Brightness.light, preset: store.palette),
          darkTheme: buildArchiveTheme(Brightness.dark, preset: store.palette),
          localizationsDelegates: const [
            GlobalMaterialLocalizations.delegate,
            GlobalWidgetsLocalizations.delegate,
            GlobalCupertinoLocalizations.delegate,
          ],
          supportedLocales: const [
            Locale('zh', 'CN'),
            Locale('en', 'US'),
          ],
          builder: (context, appChild) => _SystemEdgeGestureGuard(
            child: appChild ?? const SizedBox.shrink(),
          ),
          home: child,
        );
      },
      child: _MainShell(store: store),
    );
  }
}

/// Global top & bottom system-edge gesture guard:
/// Absorbs pointer drags starting strictly inside the Android top notification
/// shade edge and bottom Home / Recents / quick-switch gesture pill edge so
/// system swipes never accidentally scroll or flip any page in the app.
class _SystemEdgeGestureGuard extends StatelessWidget {
  const _SystemEdgeGestureGuard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final viewPadding = MediaQuery.viewPaddingOf(context);
    final gestureInsets = MediaQuery.systemGestureInsetsOf(context);

    final topGuard = viewPadding.top > 0
        ? viewPadding.top.clamp(20.0, 44.0)
        : math.max(gestureInsets.top, 22.0).clamp(22.0, 32.0);
    final bottomGuard = viewPadding.bottom > 0
        ? math.max(viewPadding.bottom, gestureInsets.bottom).clamp(24.0, 36.0)
        : math.max(gestureInsets.bottom, 32.0).clamp(32.0, 44.0);

    return Stack(
      fit: StackFit.expand,
      children: [
        child,
        Positioned(
          left: 0,
          right: 0,
          top: 0,
          height: topGuard,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) {},
            onVerticalDragUpdate: (_) {},
            onVerticalDragEnd: (_) {},
            onHorizontalDragStart: (_) {},
            onHorizontalDragUpdate: (_) {},
            onHorizontalDragEnd: (_) {},
          ),
        ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: bottomGuard,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onVerticalDragStart: (_) {},
            onVerticalDragUpdate: (_) {},
            onVerticalDragEnd: (_) {},
            onHorizontalDragStart: (_) {},
            onHorizontalDragUpdate: (_) {},
            onHorizontalDragEnd: (_) {},
          ),
        ),
      ],
    );
  }
}

class _MainShell extends StatefulWidget {
  const _MainShell({required this.store});

  final LibraryStore store;

  @override
  State<_MainShell> createState() => _MainShellState();
}

class _MainShellState extends State<_MainShell> {
  static const _nativeChannel = MethodChannel('org.wenkucomic/reader_native');
  final GlobalKey<ExplorePageState> _exploreKey = GlobalKey<ExplorePageState>();
  final GlobalKey<ShelfPageState> _shelfKey = GlobalKey<ShelfPageState>();
  final GlobalKey<LocalPageState> _localKey = GlobalKey<LocalPageState>();

  // Exact Wenku8 4-tab layout: 发现(0) / 书架(1) / 本地(2) / 我的(3)
  int _index = 0;
  DateTime? _lastBackPress;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        unawaited(UpdateChecker.checkSilentlyIfDue(context, widget.store));
      }
    });
  }

  static const _dockItems = [
    WenkuGlassDockItem(label: '发现', symbol: ArchiveSymbol.discover),
    WenkuGlassDockItem(label: '书架', symbol: ArchiveSymbol.shelf),
    WenkuGlassDockItem(label: '本地', symbol: ArchiveSymbol.folder),
    WenkuGlassDockItem(label: '我的', symbol: ArchiveSymbol.profile),
  ];

  Future<void> _handleBackPress() async {
    if (_index == 0 && (_exploreKey.currentState?.handleBackPress() ?? false)) {
      return;
    }
    if (_index == 1 && (_shelfKey.currentState?.handleBackPress() ?? false)) {
      return;
    }
    if (_index == 2 && (_localKey.currentState?.handleBackPress() ?? false)) {
      return;
    }
    final now = DateTime.now();
    if (_lastBackPress == null ||
        now.difference(_lastBackPress!) > const Duration(seconds: 2)) {
      _lastBackPress = now;
      WenkuHaptics.tap();
      if (!mounted) return;
      final messenger = ScaffoldMessenger.of(context);
      messenger.hideCurrentSnackBar();
      messenger.showSnackBar(
        const SnackBar(
          duration: Duration(seconds: 2),
          content: Text('再按一次返回键退至后台'),
        ),
      );
      return;
    }
    _lastBackPress = null;
    if (mounted) {
      ScaffoldMessenger.of(context).hideCurrentSnackBar();
    }
    try {
      await _nativeChannel.invokeMethod('moveTaskToBack');
    } catch (_) {}
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleBackPress();
        }
      },
      child: Scaffold(
        extendBody: true,
        body: ArchiveBlueprintBackground(
          child: Stack(
            fit: StackFit.expand,
            children: [
              ArchiveTabHost(
                index: _index,
                children: [
                  ExplorePage(key: _exploreKey, store: widget.store),
                  ShelfPage(
                    key: _shelfKey,
                    store: widget.store,
                    onGoExplore: () => setState(() => _index = 0),
                    onGoLocal: () => setState(() => _index = 2),
                  ),
                  LocalPage(key: _localKey, store: widget.store),
                  MyPage(store: widget.store),
                ],
              ),
              Align(
                alignment: Alignment.bottomCenter,
                child: WenkuGlassDock(
                  items: _dockItems,
                  selectedIndex: _index,
                  onSelected: (next) {
                    if (_index != next) {
                      if (_index == 0) {
                        _exploreKey.currentState?.exitSearchIfActive();
                      } else if (_index == 1) {
                        _shelfKey.currentState?.exitSearchIfActive();
                      } else if (_index == 2) {
                        _localKey.currentState?.exitSearchIfActive();
                      }
                    }
                    setState(() => _index = next);
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
