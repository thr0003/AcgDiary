/// 日期工具：项目里统一用 `yyyy-MM-dd` 字符串存日期。
library;

String pad2(int value) => value.toString().padLeft(2, '0');

String formatYmd(DateTime date) =>
    '${date.year}-${pad2(date.month)}-${pad2(date.day)}';

String formatHm(DateTime time) => '${pad2(time.hour)}:${pad2(time.minute)}';

String formatDateTimeMinute(DateTime time) =>
    '${formatYmd(time)} ${formatHm(time)}';

DateTime? parseYmd(String value) => DateTime.tryParse(value);

/// 「2021-01-01」→「2021.1.1」；空或非日期返回空串。
String formatDotDate(String ymd) {
  final parsed = DateTime.tryParse(ymd);
  if (parsed == null) return '';
  return '${parsed.year}.${parsed.month}.${parsed.day}';
}

/// 宽松解析手输日期：2022.1.1 / 2022-1-1 / 2022/1/1 / 2022年1月1日 / 20220101。
///
/// 只认真实存在的日期（2 月 30 日这类会被判为非法），非法返回 null。
DateTime? parseLooseDate(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  int? year;
  int? month;
  int? day;
  final loose = RegExp(
    r'^(\d{4})\s*[.\-/年]\s*(\d{1,2})\s*[.\-/月]\s*(\d{1,2})\s*日?$',
  ).firstMatch(text);
  if (loose != null) {
    year = int.tryParse(loose.group(1)!);
    month = int.tryParse(loose.group(2)!);
    day = int.tryParse(loose.group(3)!);
  } else {
    final compact = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(text);
    if (compact == null) return null;
    year = int.tryParse(compact.group(1)!);
    month = int.tryParse(compact.group(2)!);
    day = int.tryParse(compact.group(3)!);
  }
  if (year == null || month == null || day == null) return null;
  if (month < 1 || month > 12 || day < 1 || day > 31) return null;
  final parsed = DateTime(year, month, day);
  if (parsed.year != year || parsed.month != month || parsed.day != day) {
    return null;
  }
  return parsed;
}

String yearMonthKey(DateTime date) => '${date.year}-${pad2(date.month)}';

/// 「2026年11月」
String monthTitle(DateTime date) => '${date.year}年${date.month}月';

/// 「11月20日」
String dayMonthLabel(DateTime date) => '${date.month}月${date.day}日';

/// 「2026年11月20日」——带年份的完整日期，日记卡片右上角用。
/// 跨年翻旧日记时只显示月日会分不清年份，所以这里单独给一个带年的。
String fullDateLabel(DateTime date) =>
    '${date.year}年${date.month}月${date.day}日';

/// 「今天」「昨天」「3 天前」这类相对描述，超过 7 天返回月日。
String relativeDayLabel(DateTime date) {
  final now = DateTime.now();
  final today = DateTime(now.year, now.month, now.day);
  final target = DateTime(date.year, date.month, date.day);
  final diff = today.difference(target).inDays;
  if (diff == 0) return '今天';
  if (diff == 1) return '昨天';
  if (diff > 1 && diff < 7) return '$diff 天前';
  return dayMonthLabel(date);
}

/// 把「2024-10-03」这类日期转成季度首月文案「2024年10月」。
String quarterLabelFromAirDate(String airDate) {
  final parsed = DateTime.tryParse(airDate);
  if (parsed == null) return '—';
  final quarterMonth = ((parsed.month - 1) ~/ 3) * 3 + 1;
  return '${parsed.year}年$quarterMonth月';
}

/// 「10-08」这种紧凑日期，用于表格列。
String compactDate(String ymd) {
  final parsed = DateTime.tryParse(ymd);
  if (parsed == null) return '—';
  return '${pad2(parsed.month)}-${pad2(parsed.day)}';
}

const List<String> weekdayShort = ['一', '二', '三', '四', '五', '六', '日'];

/// 1 = 周一 … 7 = 周日。
String weekdayLabel(int weekday) {
  if (weekday < 1 || weekday > 7) return '';
  return '周${weekdayShort[weekday - 1]}';
}
