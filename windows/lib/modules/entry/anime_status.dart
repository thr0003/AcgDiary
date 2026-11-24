/// 番剧档案的状态。
///
/// 取值顺序只影响内部存储，界面上的 tab 顺序由 [AnimeStatus.tabOrder] 决定：
/// 在看 / 想看 / 看过 / 新番预备。
enum AnimeStatus {
  /// 想看
  wantToWatch(0, '想看'),

  /// 新番预备（本季准备追的新番）
  upcoming(1, '新番预备'),

  /// 在看
  watching(2, '在看'),

  /// 看过
  watched(3, '看过');

  const AnimeStatus(this.value, this.label);

  final int value;
  final String label;

  static AnimeStatus fromValue(int? value) {
    return AnimeStatus.values.firstWhere(
      (status) => status.value == value,
      orElse: () => AnimeStatus.wantToWatch,
    );
  }

  /// 番剧页状态 tab 的顺序（不含「全部」）。
  static const List<AnimeStatus> tabOrder = [
    AnimeStatus.watching,
    AnimeStatus.wantToWatch,
    AnimeStatus.watched,
    AnimeStatus.upcoming,
  ];
}
