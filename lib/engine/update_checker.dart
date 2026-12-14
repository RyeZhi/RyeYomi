import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../theme/archive_theme.dart';
import 'comic_source_manager.dart';
import 'library_store.dart';
import 'showcase_demo.dart';

const String kAppVersion = '1.0.0';
const String kGithubRepo = 'RyeZhi/RyeYomi';
const String kLatestReleaseWebUrl =
    'https://github.com/$kGithubRepo/releases/latest';

class AppUpdateInfo {
  const AppUpdateInfo({
    required this.latestVersion,
    required this.releaseUrl,
    this.apkDownloadUrl,
    this.notes = '',
  });

  final String latestVersion;
  final String releaseUrl;
  final String? apkDownloadUrl;
  final String notes;
}

class UpdateChecker {
  UpdateChecker._();

  static const _cooldownMs = 24 * 60 * 60 * 1000; // 24 hours
  static bool _checkedThisSession = false;

  static Dio _createDio({int timeoutSec = 5}) => Dio(
        BaseOptions(
          connectTimeout: Duration(seconds: timeoutSec),
          receiveTimeout: Duration(seconds: timeoutSec),
          headers: const {
            'User-Agent': 'RyeYomi/$kAppVersion',
          },
        ),
      );

  /// Lightweight, API-rate-limit-free latest version check via `releases/latest`
  /// 302 redirect header. Returns null if already up to date.
  /// Throws on network error (manual check catches and shows feedback;
  /// silent check swallows errors).
  static Future<AppUpdateInfo?> checkForUpdate({
    bool fetchNotes = true,
  }) async {
    final dio = _createDio(timeoutSec: 5);
    final resp = await dio.head<void>(
      kLatestReleaseWebUrl,
      options: Options(
        followRedirects: false,
        validateStatus: (s) => s != null && s >= 200 && s < 400,
      ),
    );
    final loc = resp.headers.value('location') ?? '';
    final match = RegExp(r'/releases/tag/v?([0-9]+\.[0-9]+\.[0-9]+[^\s/?#]*)')
        .firstMatch(loc);
    if (match == null) return null;

    final latest = match.group(1)!.trim();
    if (!ComicSourceManager.compareSemVer(latest, kAppVersion)) {
      return null;
    }

    var notes = '';
    String? apkUrl;
    if (fetchNotes) {
      try {
        final apiResp = await _createDio(timeoutSec: 4).get<dynamic>(
          'https://api.github.com/repos/$kGithubRepo/releases/latest',
          options: Options(
            headers: const {'Accept': 'application/vnd.github+json'},
          ),
        );
        if (apiResp.data is Map) {
          final data = apiResp.data as Map;
          notes = (data['body'] ?? '').toString().trim();
          if (data['assets'] is List) {
            for (final asset in data['assets'] as List) {
              if (asset is Map) {
                final name = (asset['name'] ?? '').toString().toLowerCase();
                if (name.endsWith('.apk')) {
                  apkUrl = asset['browser_download_url']?.toString();
                  break;
                }
              }
            }
          }
        }
      } catch (_) {
        // Best-effort only: rate limit or timeout still shows update cleanly.
      }
    }

    return AppUpdateInfo(
      latestVersion: latest,
      releaseUrl: 'https://github.com/$kGithubRepo/releases/tag/v$latest',
      apkDownloadUrl: apkUrl,
      notes: notes,
    );
  }

  /// Runs at most once per 24h in background, 4s after launch.
  /// Completely silent on network failure so offline/mainland users are never disturbed.
  static Future<void> checkSilentlyIfDue(
    BuildContext context,
    LibraryStore store,
  ) async {
    if (kShowcaseMode || _checkedThisSession || !store.autoCheckUpdate) return;
    _checkedThisSession = true;

    final now = DateTime.now().millisecondsSinceEpoch;
    if (now - store.lastUpdateCheckMs < _cooldownMs) return;

    await Future<void>.delayed(const Duration(seconds: 4));
    if (!context.mounted) return;

    await store.setLastUpdateCheckMs(now);
    try {
      final info = await checkForUpdate(fetchNotes: true);
      if (info == null) return;
      if (info.latestVersion == store.ignoredUpdateVersion) return;
      if (!context.mounted) return;
      await showUpdateSheet(context, store, info);
    } catch (_) {
      // Silent by design
    }
  }

  static Future<void> showUpdateSheet(
    BuildContext context,
    LibraryStore store,
    AppUpdateInfo info,
  ) async {
    final scheme = Theme.of(context).colorScheme;
    final hairline = ArchiveDesign.hairlineOf(context);
    final downloadTarget = info.apkDownloadUrl ?? info.releaseUrl;

    await showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: scheme.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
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
                const SizedBox(height: 16),
                Text('UPDATE / RELEASE', style: ArchiveDesign.codeStyle(ctx)),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Text(
                      '发现新版本',
                      style: ArchiveDesign.headingStyle(ctx, size: 19),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: scheme.surfaceContainerHigh,
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(
                        'v$kAppVersion → v${info.latestVersion}',
                        style: TextStyle(
                          fontFamily: 'ReadingDisplay',
                          fontSize: 11.5,
                          fontWeight: FontWeight.w600,
                          color: scheme.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Container(height: 0.7, color: hairline),
                const SizedBox(height: 12),
                ConstrainedBox(
                  constraints: const BoxConstraints(maxHeight: 220),
                  child: SingleChildScrollView(
                    child: Text(
                      info.notes.isNotEmpty
                          ? info.notes
                          : 'RyeYomi v${info.latestVersion} 已在 GitHub Releases 发布，前往查看更新说明并下载安装包。',
                      style: TextStyle(
                        fontSize: 13.5,
                        height: 1.55,
                        color: scheme.onSurface.withValues(alpha: 0.86),
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 18),
                Row(
                  children: [
                    TextButton(
                      onPressed: () async {
                        await store.setIgnoredUpdateVersion(info.latestVersion);
                        if (ctx.mounted) Navigator.pop(ctx);
                      },
                      child: Text(
                        '忽略此版本',
                        style: TextStyle(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    const Spacer(),
                    OutlinedButton(
                      onPressed: () async {
                        await Clipboard.setData(
                          ClipboardData(text: downloadTarget),
                        );
                        if (ctx.mounted) {
                          ScaffoldMessenger.of(ctx).showSnackBar(
                            const SnackBar(content: Text('已复制下载链接')),
                          );
                        }
                      },
                      child: const Text('复制链接'),
                    ),
                    const SizedBox(width: 10),
                    FilledButton(
                      onPressed: () async {
                        Navigator.pop(ctx);
                        await launchUrl(
                          Uri.parse(info.releaseUrl),
                          mode: LaunchMode.externalApplication,
                        );
                      },
                      child: const Text('前往下载'),
                    ),
                  ],
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}
