import 'package:hive_ce/hive.dart';

part 'review_bubble.g.dart';

/// 一条简评气泡：生成当天自动记下日期，新日期在上、旧日期在下。
@HiveType(typeId: 102)
class ReviewBubble {
  ReviewBubble({
    required this.id,
    required this.date,
    this.text = '',
  });

  /// 气泡 id，取创建时的毫秒时间戳字符串，同一天多条也能稳定排序。
  @HiveField(0)
  String id;

  /// 生成日期，`yyyy-MM-dd`。
  @HiveField(1)
  String date;

  @HiveField(2)
  String text;

  ReviewBubble copyWith({String? id, String? date, String? text}) {
    return ReviewBubble(
      id: id ?? this.id,
      date: date ?? this.date,
      text: text ?? this.text,
    );
  }

  /// 新 → 旧排序：先比日期，日期相同再比 id。
  static int compareNewestFirst(ReviewBubble a, ReviewBubble b) {
    final byDate = b.date.compareTo(a.date);
    if (byDate != 0) return byDate;
    return b.id.compareTo(a.id);
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'date': date,
        'text': text,
      };

  factory ReviewBubble.fromJson(Map<String, dynamic> json) {
    String pick(String key) {
      final value = json[key];
      return value == null ? '' : value.toString();
    }

    return ReviewBubble(
      id: pick('id'),
      date: pick('date'),
      text: pick('text'),
    );
  }
}
