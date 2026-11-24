import 'package:acg_diary/modules/entry/anime_entry.dart';
import 'package:acg_diary/modules/entry/anime_status.dart';
import 'package:acg_diary/utils/kf_date.dart';

/// 状态变化时的日期自动填充。
///
/// 规则：
/// - 变成「在看」且开始看为空 → 填今天
/// - 变成「看过」且看完为空 → 填今天
/// - 已有值的日期一律不动；填过「记不清了？」（模糊日期）也算已有值
/// - 两边各算各的：开始看是模糊日期，不影响看完是否要填今天
/// - 其余状态不填任何日期
({String startDate, String finishDate}) autoFillDatesOnStatusChange({
  required String startDate,
  required String finishDate,
  bool startApprox = false,
  bool finishApprox = false,
  required AnimeStatus next,
}) {
  var start = startDate;
  var finish = finishDate;
  final today = formatYmd(DateTime.now());
  if (start.trim().isEmpty && !startApprox && next == AnimeStatus.watching) {
    start = today;
  }
  if (finish.trim().isEmpty && !finishApprox && next == AnimeStatus.watched) {
    finish = today;
  }
  return (startDate: start, finishDate: finish);
}

/// [autoFillDatesOnStatusChange] 的条目版本。
({String startDate, String finishDate}) autoFillEntryDatesOnStatusChange(
  AnimeEntry entry,
  AnimeStatus next,
) => autoFillDatesOnStatusChange(
  startDate: entry.startDate,
  finishDate: entry.finishDate,
  startApprox: entry.hasStartApprox,
  finishApprox: entry.hasFinishApprox,
  next: next,
);
