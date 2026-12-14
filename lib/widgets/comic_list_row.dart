import 'package:flutter/material.dart';

import '../engine/comic_models.dart';
import '../engine/comic_source_manager.dart';
import '../theme/archive_icons.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import 'comic_image.dart';

/// Exact Wenku8 single-column editorial list row matching screenshot #2:
/// [64x92 Cover] | [CM-03985 / Bold Title / Subtitle] | [>] + bottom hairline.
class ComicArchiveListRow extends StatelessWidget {
  const ComicArchiveListRow({
    super.key,
    required this.comic,
    required this.onTap,
    this.onLongPress,
    this.subtitleOverride,
    this.heroPrefix = 'list',
    this.showSource = false,
  });

  final ComicSummary comic;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? subtitleOverride;
  final String heroPrefix;
  final bool showSource;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final sub = subtitleOverride ?? comic.subtitle;
    return ArchivePressScale(
      onTap: onTap,
      onLongPress: onLongPress,
      pressedScale: 0.985,
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 14),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [
                Hero(
                  tag: '$heroPrefix::${comic.uniqueKey}',
                  child: Container(
                    width: 64,
                    height: 92,
                    decoration: BoxDecoration(
                      borderRadius:
                          BorderRadius.circular(ArchiveDesign.coverRadius),
                      border: Border.all(
                        color: ArchiveDesign.hairlineOf(context),
                        width: 0.7,
                      ),
                    ),
                    child: ClipRRect(
                      borderRadius:
                          BorderRadius.circular(ArchiveDesign.coverRadius),
                      child: ComicImage(
                        sourceKey: comic.sourceKey,
                        urlOrPath: comic.cover,
                        comicId: comic.id,
                        isLocal: comic.isLocal,
                        isThumbnail: true,
                        fit: BoxFit.cover,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 16),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showSource)
                        Row(
                          children: [
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: scheme.onSurface.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(4),
                              ),
                              child: Text(
                                ComicSourceManager.instance
                                        .find(comic.sourceKey)
                                        ?.name ??
                                    (comic.isNovel
                                        ? '本地小说'
                                        : (comic.isLocal ||
                                                comic.sourceKey == 'local')
                                            ? '本地漫画'
                                            : comic.sourceKey),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: 10.5,
                                  fontWeight: FontWeight.w600,
                                  color: scheme.onSurfaceVariant,
                                ),
                              ),
                            ),
                            const SizedBox(width: 6),
                            Expanded(
                              child: Text(
                                ArchiveDesign.comicCode(comic.id),
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: ArchiveDesign.codeStyle(context),
                              ),
                            ),
                          ],
                        )
                      else
                        Text(
                          ArchiveDesign.comicCode(comic.id),
                          style: ArchiveDesign.codeStyle(context),
                        ),
                      const SizedBox(height: 4),
                      Text(
                        comic.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: ArchiveDesign.headingStyle(
                          context,
                          size: 16.5,
                          weight: FontWeight.w700,
                        ),
                      ),
                      if (sub.isNotEmpty) ...[
                        const SizedBox(height: 5),
                        Text(
                          sub,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            color: scheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(width: 10),
                ArchiveIcon.symbol(
                  ArchiveSymbol.forward,
                  size: 13,
                  color: scheme.onSurfaceVariant,
                ),
              ],
            ),
          ),
          Container(
            height: 0.65,
            color: ArchiveDesign.hairlineOf(context),
          ),
        ],
      ),
    );
  }
}
