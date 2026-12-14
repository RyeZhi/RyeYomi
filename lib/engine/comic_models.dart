enum ComicReadingMode {
  webtoon('条漫（从上至下）'),
  rtl('日漫（从右至左）'),
  ltr('普通（从左至右）');

  const ComicReadingMode(this.label);
  final String label;
}

enum NovelPaperTheme {
  warmPaper('暖纸', 0xFFF4F3EF, 0xFF181818, 0xFF6E736C),
  parchment('羊皮纸', 0xFFF3EAD8, 0xFF2B241A, 0xFF7D6F5B),
  charcoal('暖炭', 0xFF191919, 0xFFF2F2F2, 0xFFA8A8A8),
  pureBlack('纯黑', 0xFF000000, 0xFFE6E6E6, 0xFF8E8E8E);

  const NovelPaperTheme(this.label, this.bgHex, this.fgHex, this.mutedHex);
  final String label;
  final int bgHex;
  final int fgHex;
  final int mutedHex;

  bool get isDark => this == charcoal || this == pureBlack;
}

enum ReaderOrientationMode {
  system('跟随系统'),
  portrait('竖屏'),
  landscape('横屏');

  const ReaderOrientationMode(this.label);
  final String label;
}

enum ReaderScaleMode {
  fitWidth('匹配宽度'),
  fitScreen('匹配屏幕'),
  fitHeight('匹配高度');

  const ReaderScaleMode(this.label);
  final String label;
}

enum ReaderStartPosition {
  topLeft('左上角'),
  center('居中'),
  topRight('右上角');

  const ReaderStartPosition(this.label);
  final String label;
}

class ComicBookmark {
  const ComicBookmark({
    required this.id,
    required this.comic,
    required this.chapterId,
    required this.chapterTitle,
    required this.chapterIndex,
    required this.pageIndex,
    required this.totalPages,
    required this.createdAtMs,
    this.localArchivePath = '',
  });

  final String id;
  final ComicSummary comic;
  final String chapterId;
  final String chapterTitle;
  final int chapterIndex;
  final int pageIndex;
  final int totalPages;
  final int createdAtMs;
  final String localArchivePath;

  Map<String, dynamic> toJson() => {
        'id': id,
        'comic': comic.toJson(),
        'chapterId': chapterId,
        'chapterTitle': chapterTitle,
        'chapterIndex': chapterIndex,
        'pageIndex': pageIndex,
        'totalPages': totalPages,
        'createdAtMs': createdAtMs,
        'localArchivePath': localArchivePath,
      };

  factory ComicBookmark.fromJson(Map<String, dynamic> json) => ComicBookmark(
        id: json['id']?.toString() ?? '',
        comic: ComicSummary.fromJson(
          Map<String, dynamic>.from(json['comic'] as Map? ?? const {}),
        ),
        chapterId: json['chapterId']?.toString() ?? '',
        chapterTitle: json['chapterTitle']?.toString() ?? '',
        chapterIndex: (json['chapterIndex'] as num?)?.toInt() ?? 0,
        pageIndex: (json['pageIndex'] as num?)?.toInt() ?? 0,
        totalPages: (json['totalPages'] as num?)?.toInt() ?? 0,
        createdAtMs: (json['createdAtMs'] as num?)?.toInt() ?? 0,
        localArchivePath: json['localArchivePath']?.toString() ?? '',
      );
}

class ComicSummary {
  const ComicSummary({
    required this.id,
    required this.sourceKey,
    required this.title,
    required this.cover,
    this.subtitle = '',
    this.description = '',
    this.tags = const [],
    this.isLocal = false,
  });

  final String id;
  final String sourceKey;
  final String title;
  final String cover;
  final String subtitle;
  final String description;
  final List<String> tags;
  final bool isLocal;

  String get uniqueKey => '$sourceKey::$id';
  bool get isNovel => sourceKey == 'local_novel';

  Map<String, dynamic> toJson() => {
        'id': id,
        'sourceKey': sourceKey,
        'title': title,
        'cover': cover,
        'subtitle': subtitle,
        'description': description,
        'tags': tags,
        'isLocal': isLocal,
      };

  factory ComicSummary.fromJson(Map<String, dynamic> json) => ComicSummary(
        id: json['id']?.toString() ?? '',
        sourceKey: json['sourceKey']?.toString() ?? '',
        title: json['title']?.toString() ?? '未命名漫画',
        cover: json['cover']?.toString() ?? '',
        subtitle: json['subtitle']?.toString() ?? '',
        description: json['description']?.toString() ?? '',
        tags: (json['tags'] as List?)?.map((e) => e.toString()).toList() ??
            const [],
        isLocal: json['isLocal'] == true,
      );
}

class ComicChapter {
  const ComicChapter({
    required this.id,
    required this.title,
    this.group = '',
  });

  final String id;
  final String title;
  final String group;
}

class ComicDetail {
  const ComicDetail({
    required this.id,
    required this.sourceKey,
    required this.title,
    required this.cover,
    this.subtitle = '',
    this.description = '',
    this.tags = const {},
    this.chapters = const [],
    this.updateTime = '',
    this.isLocal = false,
  });

  final String id;
  final String sourceKey;
  final String title;
  final String cover;
  final String subtitle;
  final String description;
  final Map<String, List<String>> tags;
  final List<ComicChapter> chapters;
  final String updateTime;
  final bool isLocal;

  ComicSummary toSummary() => ComicSummary(
        id: id,
        sourceKey: sourceKey,
        title: title,
        cover: cover,
        subtitle: subtitle,
        description: description,
        tags: tags.values.expand((e) => e).take(6).toList(),
        isLocal: isLocal,
      );
}

class ComicExplorePart {
  const ComicExplorePart({
    required this.title,
    required this.comics,
  });

  final String title;
  final List<ComicSummary> comics;
}

class ComicExplorePageData {
  const ComicExplorePageData({
    required this.comics,
    this.maxPage = 1,
    this.parts = const [],
    this.nextToken,
  });

  final List<ComicSummary> comics;
  final int maxPage;
  final List<ComicExplorePart> parts;
  final String? nextToken;
}

class ComicSourceMeta {
  const ComicSourceMeta({
    required this.key,
    required this.name,
    required this.version,
    required this.filePath,
    this.url = '',
    this.exploreTitles = const [],
    this.hasSearch = false,
    this.hasSettings = false,
    this.hasCategory = false,
  });

  final String key;
  final String name;
  final String version;
  final String filePath;
  final String url;
  final List<String> exploreTitles;
  final bool hasSearch;
  final bool hasSettings;
  final bool hasCategory;
}

class SourceSettingOption {
  const SourceSettingOption({
    required this.value,
    required this.text,
  });

  final String value;
  final String text;
}

class SourceSettingDef {
  const SourceSettingDef({
    required this.key,
    required this.title,
    required this.type,
    this.defaultValue,
    this.options = const [],
    this.buttonText = '',
  });

  final String key;
  final String title;

  /// One of: 'select', 'input', 'switch', 'callback'
  final String type;
  final dynamic defaultValue;
  final List<SourceSettingOption> options;
  final String buttonText;
}

class ComicCategoryItem {
  const ComicCategoryItem({
    required this.label,
    required this.action,
    this.category = '',
    this.param,
    this.keyword = '',
  });

  final String label;

  /// One of: 'category', 'search'
  final String action;
  final String category;
  final String? param;
  final String keyword;
}

class ComicCategoryPart {
  const ComicCategoryPart({
    required this.name,
    required this.items,
  });

  final String name;
  final List<ComicCategoryItem> items;
}

class ComicCategoryOptionEntry {
  const ComicCategoryOptionEntry({
    required this.value,
    required this.label,
  });

  final String value;
  final String label;
}

class ComicCategoryOptionGroup {
  const ComicCategoryOptionGroup({
    required this.label,
    required this.options,
    this.notShowWhen = const [],
    this.showWhen,
  });

  final String label;
  final List<ComicCategoryOptionEntry> options;
  final List<String> notShowWhen;
  final List<String>? showWhen;

  bool isVisibleFor(String category) {
    if (showWhen != null && !showWhen!.contains(category)) return false;
    if (notShowWhen.contains(category)) return false;
    return true;
  }
}

class ComicCategorySchema {
  const ComicCategorySchema({
    required this.title,
    required this.parts,
    this.optionList = const [],
    this.hasOptionLoader = false,
  });

  final String title;
  final List<ComicCategoryPart> parts;
  final List<ComicCategoryOptionGroup> optionList;
  final bool hasOptionLoader;
}

class ResolvedImageRequest {
  const ResolvedImageRequest({
    required this.url,
    this.headers = const {},
  });

  final String url;
  final Map<String, String> headers;
}

class ShelfRecord {
  const ShelfRecord({
    required this.comic,
    this.lastChapterId = '',
    this.lastChapterTitle = '',
    this.lastChapterIndex = 0,
    this.lastPageIndex = 0,
    this.totalPages = 0,
    this.updatedAtMs = 0,
    this.localArchivePath = '',
  });

  final ComicSummary comic;
  final String lastChapterId;
  final String lastChapterTitle;
  final int lastChapterIndex;
  final int lastPageIndex;
  final int totalPages;
  final int updatedAtMs;
  final String localArchivePath;

  ShelfRecord copyWith({
    ComicSummary? comic,
    String? lastChapterId,
    String? lastChapterTitle,
    int? lastChapterIndex,
    int? lastPageIndex,
    int? totalPages,
    int? updatedAtMs,
    String? localArchivePath,
  }) =>
      ShelfRecord(
        comic: comic ?? this.comic,
        lastChapterId: lastChapterId ?? this.lastChapterId,
        lastChapterTitle: lastChapterTitle ?? this.lastChapterTitle,
        lastChapterIndex: lastChapterIndex ?? this.lastChapterIndex,
        lastPageIndex: lastPageIndex ?? this.lastPageIndex,
        totalPages: totalPages ?? this.totalPages,
        updatedAtMs: updatedAtMs ?? this.updatedAtMs,
        localArchivePath: localArchivePath ?? this.localArchivePath,
      );

  Map<String, dynamic> toJson() => {
        'comic': comic.toJson(),
        'lastChapterId': lastChapterId,
        'lastChapterTitle': lastChapterTitle,
        'lastChapterIndex': lastChapterIndex,
        'lastPageIndex': lastPageIndex,
        'totalPages': totalPages,
        'updatedAtMs': updatedAtMs,
        'localArchivePath': localArchivePath,
      };

  factory ShelfRecord.fromJson(Map<String, dynamic> json) => ShelfRecord(
        comic: ComicSummary.fromJson(
          Map<String, dynamic>.from(json['comic'] as Map? ?? {}),
        ),
        lastChapterId: json['lastChapterId']?.toString() ?? '',
        lastChapterTitle: json['lastChapterTitle']?.toString() ?? '',
        lastChapterIndex: (json['lastChapterIndex'] as num?)?.toInt() ?? 0,
        lastPageIndex: (json['lastPageIndex'] as num?)?.toInt() ?? 0,
        totalPages: (json['totalPages'] as num?)?.toInt() ?? 0,
        updatedAtMs: (json['updatedAtMs'] as num?)?.toInt() ?? 0,
        localArchivePath: json['localArchivePath']?.toString() ?? '',
      );
}
