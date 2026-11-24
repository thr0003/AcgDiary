import 'package:hive_ce/hive.dart';

part 'diary_entry.g.dart';

/// 一篇日记。
///
/// [startedAt] = 点「新建日记」的时刻，[finishedAt] = 点「完成」的时刻，
/// 两者都精确到分钟，平时不显示，仅在编辑页可见。
@HiveType(typeId: 101)
class DiaryEntry {
  DiaryEntry({
    required this.id,
    required this.title,
    required this.content,
    required this.date,
    this.animeKey = '',
    List<String> animeKeys = const [],
    List<String> images = const [],
    this.createdAt = 0,
    this.updatedAt = 0,
    this.startedAt = 0,
    this.finishedAt = 0,
  }) : animeKeys = List<String>.of(animeKeys),
       images = List<String>.of(images);

  @HiveField(0)
  String id;

  @HiveField(1)
  String title;

  @HiveField(2)
  String content;

  /// 日记所属日期，`yyyy-MM-dd`。
  @HiveField(3)
  String date;

  /// 关联的 [AnimeEntry.key]，空表示不关联。
  @HiveField(4)
  String animeKey;

  @HiveField(5)
  int createdAt;

  @HiveField(6)
  int updatedAt;

  @HiveField(7)
  int startedAt;

  @HiveField(8)
  int finishedAt;

  /// 关联的多部番剧 [AnimeEntry.key]。
  ///
  /// 老数据只有 [animeKey]，启动时会迁到这里的第一个位置。
  @HiveField(9)
  List<String> animeKeys;

  /// 本地图片路径（%APPDATA%\\AcgDiary\\diary_images 下的副本）。
  @HiveField(10)
  List<String> images;

  /// 兼容老字段：优先返回多选列表。
  List<String> get linkedAnimeKeys {
    if (animeKeys.isNotEmpty) return animeKeys;
    if (animeKey.isEmpty) return const [];
    return [animeKey];
  }

  DateTime get dateTime => DateTime.tryParse(date) ?? DateTime(1970);

  DateTime? get startedAtTime =>
      startedAt == 0 ? null : DateTime.fromMillisecondsSinceEpoch(startedAt);

  DateTime? get finishedAtTime =>
      finishedAt == 0 ? null : DateTime.fromMillisecondsSinceEpoch(finishedAt);

  bool get isFinished => finishedAt != 0;

  /// 标题为空时用「日期 日记」兜底，例如「2026-11-02 日记」。
  /// 列表、编辑器、回忆卡、导出都走这里，保持一致。
  String get displayTitle {
    final trimmed = title.trim();
    if (trimmed.isNotEmpty) return trimmed;
    final day = date.trim();
    return day.isEmpty ? '日记' : '$day 日记';
  }

  /// 正文摘要（去掉换行，截断）。
  String get excerpt {
    final flat = content.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (flat.length <= 120) return flat;
    return '${flat.substring(0, 120)}…';
  }

  String get yearMonth {
    final dt = dateTime;
    return '${dt.year}-${dt.month.toString().padLeft(2, '0')}';
  }

  bool matches(String keyword) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return true;
    return title.toLowerCase().contains(query) ||
        content.toLowerCase().contains(query);
  }

  DiaryEntry copyWith({
    String? id,
    String? title,
    String? content,
    String? date,
    String? animeKey,
    List<String>? animeKeys,
    List<String>? images,
    int? createdAt,
    int? updatedAt,
    int? startedAt,
    int? finishedAt,
  }) {
    return DiaryEntry(
      id: id ?? this.id,
      title: title ?? this.title,
      content: content ?? this.content,
      date: date ?? this.date,
      animeKey: animeKey ?? this.animeKey,
      animeKeys: animeKeys ?? this.animeKeys,
      images: images ?? this.images,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      startedAt: startedAt ?? this.startedAt,
      finishedAt: finishedAt ?? this.finishedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'id': id,
    'title': title,
    'content': content,
    'date': date,
    'animeKey': animeKey,
    'animeKeys': animeKeys,
    'images': images,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'startedAt': startedAt,
    'finishedAt': finishedAt,
  };

  factory DiaryEntry.fromJson(Map<String, dynamic> json) {
    T pick<T>(String key, T fallback) {
      final value = json[key];
      return value is T ? value : fallback;
    }

    List<String> stringList(String key) {
      final value = json[key];
      if (value is List) {
        return value.map((item) => item.toString()).toList();
      }
      return const [];
    }

    return DiaryEntry(
      id: pick('id', ''),
      title: pick('title', ''),
      content: pick('content', ''),
      date: pick('date', '1970-01-01'),
      animeKey: pick('animeKey', ''),
      animeKeys: stringList('animeKeys'),
      images: stringList('images'),
      createdAt: pick('createdAt', 0),
      updatedAt: pick('updatedAt', 0),
      startedAt: pick('startedAt', 0),
      finishedAt: pick('finishedAt', 0),
    );
  }
}
