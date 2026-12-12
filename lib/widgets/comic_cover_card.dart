import 'package:flutter/material.dart';

import '../engine/comic_models.dart';
import '../theme/archive_motion.dart';
import '../theme/archive_theme.dart';
import 'comic_image.dart';

/// Wenku8-styled archival cover card with tactile press bounce and Hero tag.
class ComicCoverCard extends StatelessWidget {
  const ComicCoverCard({
    super.key,
    required this.comic,
    required this.onTap,
    this.onLongPress,
    this.badge,
    this.progressText,
    this.heroPrefix = 'cover',
  });

  final ComicSummary comic;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;
  final String? badge;
  final String? progressText;
  final String heroPrefix;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    return ArchivePressScale(
      onTap: onTap,
      onLongPress: onLongPress,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Hero(
              tag: '$heroPrefix::${comic.uniqueKey}',
              child: Container(
                decoration: BoxDecoration(
                  borderRadius:
                      BorderRadius.circular(ArchiveDesign.coverRadius),
                  border: Border.all(
                    color: ArchiveDesign.hairlineOf(context),
                    width: 0.7,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withValues(alpha: dark ? 0.28 : 0.08),
                      blurRadius: 10,
                      offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: ClipRRect(
                  borderRadius:
                      BorderRadius.circular(ArchiveDesign.coverRadius),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      ComicImage(
                        sourceKey: comic.sourceKey,
                        urlOrPath: comic.cover,
                        comicId: comic.id,
                        isLocal: comic.isLocal,
                        isThumbnail: true,
                        fit: BoxFit.cover,
                      ),
                      if (badge != null && badge!.isNotEmpty)
                        Positioned(
                          top: 6,
                          left: 6,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.65),
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Text(
                              badge!,
                              style: const TextStyle(
                                fontSize: 9,
                                fontWeight: FontWeight.w600,
                                color: Colors.white,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ),
                      if (progressText != null && progressText!.isNotEmpty)
                        Positioned(
                          left: 0,
                          right: 0,
                          bottom: 0,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.bottomCenter,
                                end: Alignment.topCenter,
                                colors: [
                                  Colors.black.withValues(alpha: 0.72),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                            child: Text(
                              progressText!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                fontSize: 10,
                                color: Colors.white,
                                fontWeight: FontWeight.w500,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 7),
          Text(
            comic.title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 12.5,
              height: 1.25,
              fontWeight: FontWeight.w600,
              color: scheme.onSurface,
            ),
          ),
          if (comic.subtitle.isNotEmpty) ...[
            const SizedBox(height: 2),
            Text(
              comic.subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 10.5,
                color: scheme.onSurfaceVariant,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
