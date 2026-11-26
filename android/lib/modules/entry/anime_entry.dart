import 'package:hive_ce/hive.dart';
import 'package:acg_diary/modules/bangumi/bangumi_item.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/services/storage/cover_paths.dart';
import 'package:acg_diary/utils/kf_date.dart';
import 'package:acg_diary/modules/entry/review_bubble.dart';

part 'anime_entry.g.dart';

/// 番剧档案：一条记录 = 一部番。
///
/// 客观字段来自 Bangumi（或镜像）抓取，允许手动修正；主观字段由用户填写。
/// [updatedAt] 任何改动都会刷新，[statusUpdatedAt] **仅状态变更时**刷新，
/// 供番剧页「最近修改」排序使用。
@HiveType(typeId: 100)
class AnimeEntry {
  AnimeEntry({
    required this.key,
    required this.bangumiId,
    required this.titleCn,
    required this.titleOriginal,
    this.coverUrl = '',
    this.coverLocalPath = '',
    this.airDate = '',
    this.airWeekday = 0,
    this.score = 0,
    this.votes = 0,
    this.votesCount = const [],
    this.rank = 0,
    this.summary = '',
    this.tags = const [],
    this.personalTags = const [],
    this.aliases = const [],
    this.info = '',
    AnimeStatus status = AnimeStatus.wantToWatch,
    this.startDate = '',
    this.finishDate = '',
    this.favorite = false,
    this.memory = '',
    this.shortReview = '',
    List<ReviewBubble> reviews = const [],
    this.personalRating = -1,
    this.approxYear = 0,
    this.approxMonth = 0,
    this.approxDay = 0,
    this.finishApproxYear = 0,
    this.finishApproxMonth = 0,
    this.finishApproxDay = 0,
    this.customSortValue = 0,
    this.source = 'bangumi',
    this.createdAt = 0,
    this.updatedAt = 0,
    this.statusUpdatedAt = 0,
  }) : statusValue = status.value,
       reviews = List<ReviewBubble>.of(reviews);

  /// 本地主键。Bangumi 条目为 `bgm-<id>`，本地手建为 `local-<时间戳>`。
  @HiveField(0)
  String key;

  /// Bangumi subject id，本地手建为 0。
  @HiveField(1)
  int bangumiId;

  // ---------- 客观信息（抓取缓存，可手动修正） ----------

  @HiveField(2)
  String titleCn;

  @HiveField(3)
  String titleOriginal;

  @HiveField(4)
  String coverUrl;

  /// 封面本地缓存文件路径（空表示直接用 [coverUrl]）。
  @HiveField(5)
  String coverLocalPath;

  /// 放送日期，`yyyy-MM-dd`，未知为空。
  @HiveField(6)
  String airDate;

  /// 放送星期，1 = 周一 … 7 = 周日，0 = 未知。
  @HiveField(7)
  int airWeekday;

  @HiveField(8)
  double score;

  @HiveField(9)
  int votes;

  /// 10 个分档的评分人数。
  @HiveField(10)
  List<int> votesCount;

  @HiveField(11)
  int rank;

  @HiveField(12)
  String summary;

  @HiveField(13)
  List<String> tags;

  /// 用户自己加的主观标签，默认为空，每部番最多 10 个。
  ///
  /// 与 Bangumi 抓下来的客观 [tags] 完全分开存，互不影响。
  @HiveField(32)
  List<String> personalTags;

  @HiveField(14)
  List<String> aliases;

  /// 制作人员等 infobox 文本（换行分隔）。
  @HiveField(15)
  String info;

  // ---------- 主观信息 ----------

  @HiveField(16)
  int statusValue;

  /// 开始看的日期，`yyyy-MM-dd`。
  @HiveField(17)
  String startDate;

  /// 看完的日期，`yyyy-MM-dd`。
  @HiveField(18)
  String finishDate;

  @HiveField(19)
  bool favorite;

  /// 回忆（长文本）。
  @HiveField(20)
  String memory;

  /// 简评（短文本）。旧字段：只在老数据里存在，启动时迁移成第一条气泡。
  @HiveField(21)
  String shortReview;

  /// 简评气泡（新 → 旧）。
  @HiveField(26)
  List<ReviewBubble> reviews;

  /// 个人评分，0.0–10.0；-1 表示未评分。
  @HiveField(27)
  double personalRating;

  /// 「记不清了？」填的大致年份，0 表示没有用模糊日期。
  ///
  /// 此时 [startDate] / [finishDate] 里是同年补齐的具体日期（缺的月 / 日补 1），
  /// 只用于排序，界面上显示 [approxDateLabel]，不展示具体日期。
  @HiveField(28)
  int approxYear;

  /// 「记不清了？」填的大致月份，0 表示只记得年。
  @HiveField(30)
  int approxMonth;

  /// 「记不清了？」填的大致日，0 表示只记得年月。
  @HiveField(31)
  int approxDay;

  /// 「看完」单独的一套模糊日期（开始看用上面那组）。
  ///
  /// 两边各填各的，互不影响：可以「开始看」精确、「看完」只记得年份。
  @HiveField(33)
  int finishApproxYear;

  @HiveField(34)
  int finishApproxMonth;

  @HiveField(35)
  int finishApproxDay;

  /// 早期的「自定义排序」隐藏值，功能已移除，仅为兼容旧数据保留，不参与排序。
  @HiveField(29)
  int customSortValue;

  // ---------- 来源与时间戳 ----------

  /// search / bangumi / local。
  @HiveField(22)
  String source;

  @HiveField(23)
  int createdAt;

  @HiveField(24)
  int updatedAt;

  @HiveField(25)
  int statusUpdatedAt;

  AnimeStatus get status => AnimeStatus.fromValue(statusValue);

  set status(AnimeStatus value) => statusValue = value.value;

  String get displayTitle {
    if (titleCn.trim().isNotEmpty) return titleCn.trim();
    if (titleOriginal.trim().isNotEmpty) return titleOriginal.trim();
    return '未命名';
  }

  /// 封面来源：本地副本优先，否则用网络地址。
  ///
  /// `coverLocalPath` 存的是**文件名**（`cover_bgm-123.jpg`），不是绝对路径：
  /// 绝对路径带机器信息，同步 / 换机后必然失效。这里交给 [CoverPaths] 解析成
  /// 本机的绝对路径，解析不到（文件没带过来、被清了缓存）就直接退回网络地址，
  /// 不会再出现「路径失效 → 一片灰块」。
  String get coverSource {
    final local = CoverPaths.resolve(coverLocalPath);
    if (local != null) return local;
    return coverUrl.trim();
  }

  String get subtitle {
    final parts = <String>[];
    if (titleCn.trim().isNotEmpty && titleOriginal.trim().isNotEmpty) {
      parts.add(titleOriginal.trim());
    }
    return parts.join(' · ');
  }

  /// 放送年份，未知返回 0。
  int get airYear {
    final parsed = DateTime.tryParse(airDate);
    return parsed?.year ?? 0;
  }

  /// 放送季度首月（1 / 4 / 7 / 10），未知返回 0。
  int get airQuarterMonth {
    final parsed = DateTime.tryParse(airDate);
    if (parsed == null) return 0;
    return ((parsed.month - 1) ~/ 3) * 3 + 1;
  }

  /// 放送季度文案，如「2024年1月」。
  String get airQuarterLabel {
    final year = airYear;
    final month = airQuarterMonth;
    if (year == 0 || month == 0) return '—';
    return '$year年$month月';
  }

  String get airDateLabel => airDate.isEmpty ? '—' : airDate;

  /// 「开始看」用了模糊日期。
  bool get hasStartApprox => approxYear > 0;

  /// 「看完」用了模糊日期。
  bool get hasFinishApprox => finishApproxYear > 0;

  /// 任意一侧是模糊日期。
  bool get hasApproxDate => hasStartApprox || hasFinishApprox;

  /// 记不清具体日期时的展示文案：填到哪一级就说到哪一级。
  String get approxDateLabel => startApproxLabel;

  String get startApproxLabel => approxLabelFor(approxYear, approxMonth, approxDay);

  String get finishApproxLabel =>
      approxLabelFor(finishApproxYear, finishApproxMonth, finishApproxDay);

  /// [year] 必填，[month] / [day] 为 0 表示没填。
  static String approxLabelFor(int year, int month, int day) {
    if (year <= 0) return '';
    if (month <= 0) return '记不清啦，大概是 $year 年左右吧';
    if (day <= 0) return '记不清啦，大概是 $year 年 $month 月左右吧';
    return '记不清啦，大概是 $year 年 $month 月 $day 日吧';
  }

  /// 表格里的短文案，避免长句撑坏列宽（开始看）。
  String get approxShortLabel => startApproxShortLabel;

  String get startApproxShortLabel =>
      approxShortLabelFor(approxYear, approxMonth, approxDay);

  String get finishApproxShortLabel =>
      approxShortLabelFor(finishApproxYear, finishApproxMonth, finishApproxDay);

  /// 档案列表 / 导出这类「外面」的短文案：模糊日期只说到年。
  ///
  /// 当初填到了月、甚至精确到日，外面也统一显示「约 2024 年」——
  /// 既然记不清了，给个精确到日的数字反而是假精度。详情页仍用
  /// [startApproxLabel] / [finishApproxLabel]，按填到的粒度说清楚。
  static String approxShortLabelFor(int year, int month, int day) {
    if (year <= 0) return '';
    return '约 $year 年';
  }

  /// 表格「开始看」列：精确日期给年月日，模糊日期只给年。
  String get startCellLabel {
    if (hasStartApprox) return startApproxShortLabel;
    final dot = formatDotDate(startDate);
    return dot.isEmpty ? '—' : dot;
  }

  /// 表格「看完」列：精确日期给年月日，模糊日期只给年。
  String get finishCellLabel {
    if (hasFinishApprox) return finishApproxShortLabel;
    final dot = formatDotDate(finishDate);
    return dot.isEmpty ? '—' : dot;
  }

  /// 模糊日期写进 [startDate] / [finishDate] 的「占位具体日期」：缺的月 / 日补 1。
  /// 只用于排序与内部比较，界面上一律显示模糊文案。
  static String approxDateFor(int year, int month, int day) {
    if (year <= 0) return '';
    final safeMonth = month > 0 ? month : 1;
    final safeDay = day > 0 ? day : 1;
    return formatYmd(DateTime(year, safeMonth, safeDay));
  }

  String get startDateLabel {
    if (hasStartApprox) return startApproxLabel;
    final dot = formatDotDate(startDate);
    return dot.isEmpty ? '—' : dot;
  }

  String get finishDateLabel {
    if (hasFinishApprox) return finishApproxLabel;
    final dot = formatDotDate(finishDate);
    return dot.isEmpty ? '—' : dot;
  }

  /// 旧版本一条「记不清了」会把同一个日期同时写进开始看和看完。
  /// 这里把这种历史数据认出来，启动时补一份到 [finishApproxYear] 那组，
  /// 迁移后两个日期看起来都和升级前一致。
  bool get hasLegacySharedApprox =>
      hasStartApprox &&
      !hasFinishApprox &&
      finishDate.isNotEmpty &&
      finishDate == startDate &&
      finishDate == approxDateFor(approxYear, approxMonth, approxDay);

  /// 简评气泡按「新 → 旧」排好序的副本。
  List<ReviewBubble> get sortedReviews =>
      List<ReviewBubble>.of(reviews)..sort(ReviewBubble.compareNewestFirst);

  /// 老数据（只有 shortReview / memory 文本）还需要迁移成气泡。
  bool get hasLegacyReview =>
      reviews.isEmpty &&
      (shortReview.trim().isNotEmpty || memory.trim().isNotEmpty);

  DateTime get updatedAtDate =>
      DateTime.fromMillisecondsSinceEpoch(updatedAt == 0 ? 0 : updatedAt);

  DateTime get statusUpdatedAtDate => DateTime.fromMillisecondsSinceEpoch(
    statusUpdatedAt == 0 ? 0 : statusUpdatedAt,
  );

  /// 关键词命中（只匹配标题 / 原名）。
  ///
  /// 以前会连标签、别名一起匹配，搜「黑」时会把带「黑田洋介」标签的
  /// 高达也捞出来，看起来像搜索失效。数据库搜索只认标题。
  bool matches(String keyword) {
    final query = keyword.trim().toLowerCase();
    if (query.isEmpty) return true;
    return displayTitle.toLowerCase().contains(query) ||
        titleOriginal.toLowerCase().contains(query);
  }

  AnimeEntry copyWith({
    String? key,
    int? bangumiId,
    String? titleCn,
    String? titleOriginal,
    String? coverUrl,
    String? coverLocalPath,
    String? airDate,
    int? airWeekday,
    double? score,
    int? votes,
    List<int>? votesCount,
    int? rank,
    String? summary,
    List<String>? tags,
    List<String>? personalTags,
    List<String>? aliases,
    String? info,
    AnimeStatus? status,
    String? startDate,
    String? finishDate,
    bool? favorite,
    String? memory,
    String? shortReview,
    List<ReviewBubble>? reviews,
    double? personalRating,
    int? approxYear,
    int? approxMonth,
    int? approxDay,
    int? finishApproxYear,
    int? finishApproxMonth,
    int? finishApproxDay,
    int? customSortValue,
    String? source,
    int? createdAt,
    int? updatedAt,
    int? statusUpdatedAt,
  }) {
    return AnimeEntry(
      key: key ?? this.key,
      bangumiId: bangumiId ?? this.bangumiId,
      titleCn: titleCn ?? this.titleCn,
      titleOriginal: titleOriginal ?? this.titleOriginal,
      coverUrl: coverUrl ?? this.coverUrl,
      coverLocalPath: coverLocalPath ?? this.coverLocalPath,
      airDate: airDate ?? this.airDate,
      airWeekday: airWeekday ?? this.airWeekday,
      score: score ?? this.score,
      votes: votes ?? this.votes,
      votesCount: votesCount ?? this.votesCount,
      rank: rank ?? this.rank,
      summary: summary ?? this.summary,
      tags: tags ?? this.tags,
      personalTags: personalTags ?? this.personalTags,
      aliases: aliases ?? this.aliases,
      info: info ?? this.info,
      status: status ?? this.status,
      startDate: startDate ?? this.startDate,
      finishDate: finishDate ?? this.finishDate,
      favorite: favorite ?? this.favorite,
      memory: memory ?? this.memory,
      shortReview: shortReview ?? this.shortReview,
      reviews: reviews ?? this.reviews,
      personalRating: personalRating ?? this.personalRating,
      approxYear: approxYear ?? this.approxYear,
      approxMonth: approxMonth ?? this.approxMonth,
      approxDay: approxDay ?? this.approxDay,
      finishApproxYear: finishApproxYear ?? this.finishApproxYear,
      finishApproxMonth: finishApproxMonth ?? this.finishApproxMonth,
      finishApproxDay: finishApproxDay ?? this.finishApproxDay,
      customSortValue: customSortValue ?? this.customSortValue,
      source: source ?? this.source,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      statusUpdatedAt: statusUpdatedAt ?? this.statusUpdatedAt,
    );
  }

  /// 从 Bangumi 搜索结果 / 详情创建档案。
  factory AnimeEntry.fromBangumi(
    BangumiItem item, {
    AnimeStatus status = AnimeStatus.wantToWatch,
    String source = 'bangumi',
    String startDate = '',
    String finishDate = '',
    int statusUpdatedAt = 0,
  }) {
    final now = DateTime.now().millisecondsSinceEpoch;
    return AnimeEntry(
      key: 'bgm-${item.id}',
      bangumiId: item.id,
      titleCn: item.nameCn.trim().isEmpty ? item.name : item.nameCn,
      titleOriginal: item.name,
      coverUrl: item.images['large'] ?? item.images['common'] ?? '',
      airDate: item.airDate,
      airWeekday: item.airWeekday,
      score: item.ratingScore,
      votes: item.votes,
      votesCount: List<int>.from(item.votesCount),
      rank: item.rank,
      summary: item.summary,
      tags: item.tags.map((tag) => tag.name).toList(),
      aliases: List<String>.from(item.alias),
      info: item.info,
      status: status,
      startDate: startDate,
      finishDate: finishDate,
      source: source,
      createdAt: now,
      updatedAt: now,
      statusUpdatedAt: statusUpdatedAt == 0 ? now : statusUpdatedAt,
    );
  }

  Map<String, dynamic> toJson() => {
    'key': key,
    'bangumiId': bangumiId,
    'titleCn': titleCn,
    'titleOriginal': titleOriginal,
    'coverUrl': coverUrl,
    // 只存文件名，不存绝对路径：绝对路径跨机器无效，还会让同步互相比对不上。
    'coverLocalPath': coverLocalPath,
    'airDate': airDate,
    'airWeekday': airWeekday,
    'score': score,
    'votes': votes,
    'votesCount': votesCount,
    'rank': rank,
    'summary': summary,
    'tags': tags,
    'personalTags': personalTags,
    'aliases': aliases,
    'info': info,
    'status': statusValue,
    'startDate': startDate,
    'finishDate': finishDate,
    'favorite': favorite,
    'memory': memory,
    'shortReview': shortReview,
    'reviews': reviews.map((review) => review.toJson()).toList(),
    'personalRating': personalRating,
    'approxYear': approxYear,
    'approxMonth': approxMonth,
    'approxDay': approxDay,
    'finishApproxYear': finishApproxYear,
    'finishApproxMonth': finishApproxMonth,
    'finishApproxDay': finishApproxDay,
    'customSortValue': customSortValue,
    'source': source,
    'createdAt': createdAt,
    'updatedAt': updatedAt,
    'statusUpdatedAt': statusUpdatedAt,
  };

  factory AnimeEntry.fromJson(Map<String, dynamic> json) {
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

    List<int> intList(String key) {
      final value = json[key];
      if (value is List) {
        return value
            .map(
              (item) => item is num ? item.toInt() : int.tryParse('$item') ?? 0,
            )
            .toList();
      }
      return const [];
    }

    List<ReviewBubble> reviewList(String key) {
      final value = json[key];
      if (value is List) {
        return value
            .whereType<Map>()
            .map(
              (item) => ReviewBubble.fromJson(Map<String, dynamic>.from(item)),
            )
            .where((review) => review.date.isNotEmpty || review.text.isNotEmpty)
            .toList();
      }
      return const [];
    }

    return AnimeEntry(
      key: pick('key', ''),
      bangumiId: pick('bangumiId', 0),
      titleCn: pick('titleCn', ''),
      titleOriginal: pick('titleOriginal', ''),
      coverUrl: pick('coverUrl', ''),
      // 旧备份里可能是绝对路径；[CoverPaths] 按 basename 解析，两种都能用。
      coverLocalPath: pick('coverLocalPath', ''),
      airDate: pick('airDate', ''),
      airWeekday: pick('airWeekday', 0),
      score: (json['score'] is num) ? (json['score'] as num).toDouble() : 0,
      votes: pick('votes', 0),
      votesCount: intList('votesCount'),
      rank: pick('rank', 0),
      summary: pick('summary', ''),
      tags: stringList('tags'),
      personalTags: stringList('personalTags'),
      aliases: stringList('aliases'),
      info: pick('info', ''),
      status: AnimeStatus.fromValue(pick('status', 0)),
      startDate: pick('startDate', ''),
      finishDate: pick('finishDate', ''),
      favorite: pick('favorite', false),
      memory: pick('memory', ''),
      shortReview: pick('shortReview', ''),
      reviews: reviewList('reviews'),
      personalRating: (json['personalRating'] is num)
          ? (json['personalRating'] as num).toDouble()
          : -1,
      approxYear: pick('approxYear', 0),
      approxMonth: pick('approxMonth', 0),
      approxDay: pick('approxDay', 0),
      // 老备份没有分组字段：沿用「一条记不清同时管两个日期」的旧语义。
      finishApproxYear: json.containsKey('finishApproxYear')
          ? pick('finishApproxYear', 0)
          : pick('approxYear', 0),
      finishApproxMonth: json.containsKey('finishApproxMonth')
          ? pick('finishApproxMonth', 0)
          : pick('approxMonth', 0),
      finishApproxDay: json.containsKey('finishApproxDay')
          ? pick('finishApproxDay', 0)
          : pick('approxDay', 0),
      customSortValue: pick('customSortValue', 0),
      source: pick('source', 'local'),
      createdAt: pick('createdAt', 0),
      updatedAt: pick('updatedAt', 0),
      statusUpdatedAt: pick('statusUpdatedAt', 0),
    );
  }
}
