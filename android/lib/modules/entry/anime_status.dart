import 'package:acg_diary/modules/bangumi/bangumi_collection_type.dart';

/// 番剧档案的状态。
///
/// 取值（[value]）会写进 Hive / 备份 / WebDAV，**只增不改**：
/// `0` 想看 / `2` 在看 / `3` 看过 / `4` 搁置 / `5` 抛弃。
///
/// `1` 是已退役的「新番预备」（2026-12-03 去掉，状态与 Kazumi 对齐成五档），
/// **绝不回收**：一旦把 1 分给别的状态，老库里所有值 1 的记录会被静默改写。
/// 真读到 1 时按「想看」显示（见 [fromValue] 的兜底），不批量改库。
///
/// [values] 的声明顺序就是界面顺序（tab、下拉菜单、筛选 chip 都直接用它），
/// 与 Kazumi 收藏一致：在看 / 想看 / 看过 / 搁置 / 抛弃。
enum AnimeStatus {
  /// 在看
  watching(2, '在看'),

  /// 想看
  wantToWatch(0, '想看'),

  /// 看过
  watched(3, '看过'),

  /// 搁置（2026-12-03 新增，与 Kazumi / Bangumi 对齐）
  paused(4, '搁置'),

  /// 抛弃（2026-12-03 新增，与 Kazumi / Bangumi 对齐）
  dropped(5, '抛弃');

  const AnimeStatus(this.value, this.label);

  final int value;
  final String label;

  static AnimeStatus fromValue(int? value) {
    return AnimeStatus.values.firstWhere(
      (status) => status.value == value,
      // 1 = 退役的「新番预备」，按「想看」显示（值本身不动）。
      orElse: () => AnimeStatus.wantToWatch,
    );
  }

  /// Bangumi 收藏类型 → 档案状态（给「从 Bangumi 一次性导入」用）。
  ///
  /// 注意 Bangumi 的编号（1 想看 / 2 看过 / 3 在看 / 4 搁置 / 5 抛弃）和
  /// Kazumi 旧收藏的 `CollectType`（1 在看 / 2 想看 / 3 搁置 / 4 看过 / 5 抛弃）
  /// **不是一套**，两个来源要各走各的映射，别混用。
  static AnimeStatus fromBangumi(BangumiCollectionType type) => switch (type) {
    BangumiCollectionType.watching => AnimeStatus.watching,
    BangumiCollectionType.planToWatch => AnimeStatus.wantToWatch,
    BangumiCollectionType.watched => AnimeStatus.watched,
    BangumiCollectionType.onHold => AnimeStatus.paused,
    BangumiCollectionType.abandoned => AnimeStatus.dropped,
    BangumiCollectionType.unknown => AnimeStatus.wantToWatch,
  };

  /// 番剧页状态 tab 的顺序（不含「全部」）。
  static const List<AnimeStatus> tabOrder = [
    AnimeStatus.watching,
    AnimeStatus.wantToWatch,
    AnimeStatus.watched,
    AnimeStatus.paused,
    AnimeStatus.dropped,
  ];
}
