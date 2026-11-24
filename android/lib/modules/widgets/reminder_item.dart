import 'package:hive_ce/hive.dart';

import 'package:acg_diary/utils/kf_date.dart';

/// 一条固定时点提醒。
///
/// [weekday] = 0 表示每天，1–7 对应周一–周日。到点只弹一条桌面通知，
/// 不自动播放、不打开页面。
@HiveType(typeId: 106)
class ReminderItem {
  ReminderItem({
    required this.id,
    required this.title,
    this.subtitle = '',
    this.weekday = 0,
    this.hour = 20,
    this.minute = 0,
    this.enabled = true,
    this.lastFiredKey = '',
    this.createdAt = 0,
    this.updatedAt = 0,
  });

  @HiveField(0)
  final String id;

  /// 提醒标题，一般就是番剧名。
  @HiveField(1)
  final String title;

  /// 副标题，如「第 12 话」。
  @HiveField(2)
  final String subtitle;

  /// 0 = 每天；1–7 = 周一…周日。
  @HiveField(3)
  final int weekday;

  @HiveField(4)
  final int hour;

  @HiveField(5)
  final int minute;

  @HiveField(6)
  final bool enabled;

  /// 上次触发的「年月日 时:分」，同一天同一分钟不重复弹。
  @HiveField(7)
  final String lastFiredKey;

  @HiveField(8)
  final int createdAt;

  @HiveField(9)
  final int updatedAt;

  String get dayLabel => weekday == 0 ? '每日' : '每${weekdayLabel(weekday)}';

  String get timeLabel => '${pad2(hour)}:${pad2(minute)}';

  /// 「每周六 20:30」「每日 08:00」。
  String get scheduleLabel => '$dayLabel $timeLabel';

  /// 这条提醒在 [now] 这个时刻是否该响。
  bool shouldFireAt(DateTime now) {
    if (!enabled) return false;
    if (hour != now.hour || minute != now.minute) return false;
    if (weekday != 0 && weekday != now.weekday) return false;
    return lastFiredKey != _firedKey(now);
  }

  /// 触发后写回的标记。
  String firedKeyFor(DateTime now) => _firedKey(now);

  String _firedKey(DateTime now) =>
      '${formatYmd(now)} ${pad2(now.hour)}:${pad2(now.minute)}';

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'subtitle': subtitle,
        'weekday': weekday,
        'hour': hour,
        'minute': minute,
        'enabled': enabled,
        'lastFiredKey': lastFiredKey,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
      };

  factory ReminderItem.fromJson(Map<String, dynamic> json) => ReminderItem(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        subtitle: '${json['subtitle'] ?? ''}',
        weekday: json['weekday'] is num
            ? (json['weekday'] as num).toInt()
            : int.tryParse('${json['weekday']}') ?? 0,
        hour: json['hour'] is num
            ? (json['hour'] as num).toInt()
            : int.tryParse('${json['hour']}') ?? 20,
        minute: json['minute'] is num
            ? (json['minute'] as num).toInt()
            : int.tryParse('${json['minute']}') ?? 0,
        enabled: json['enabled'] != false,
        lastFiredKey: '${json['lastFiredKey'] ?? ''}',
        createdAt: json['createdAt'] is num
            ? (json['createdAt'] as num).toInt()
            : int.tryParse('${json['createdAt']}') ?? 0,
        updatedAt: json['updatedAt'] is num
            ? (json['updatedAt'] as num).toInt()
            : int.tryParse('${json['updatedAt']}') ?? 0,
      );

  ReminderItem copyWith({
    String? title,
    String? subtitle,
    int? weekday,
    int? hour,
    int? minute,
    bool? enabled,
    String? lastFiredKey,
    int? updatedAt,
  }) {
    return ReminderItem(
      id: id,
      title: title ?? this.title,
      subtitle: subtitle ?? this.subtitle,
      weekday: weekday ?? this.weekday,
      hour: hour ?? this.hour,
      minute: minute ?? this.minute,
      enabled: enabled ?? this.enabled,
      lastFiredKey: lastFiredKey ?? this.lastFiredKey,
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

class ReminderItemAdapter extends TypeAdapter<ReminderItem> {
  @override
  final typeId = 106;

  @override
  ReminderItem read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return ReminderItem(
      id: fields[0] == null ? '' : fields[0] as String,
      title: fields[1] == null ? '' : fields[1] as String,
      subtitle: fields[2] == null ? '' : fields[2] as String,
      weekday: fields[3] == null ? 0 : (fields[3] as num).toInt(),
      hour: fields[4] == null ? 20 : (fields[4] as num).toInt(),
      minute: fields[5] == null ? 0 : (fields[5] as num).toInt(),
      enabled: fields[6] == null ? true : fields[6] as bool,
      lastFiredKey: fields[7] == null ? '' : fields[7] as String,
      createdAt: fields[8] == null ? 0 : (fields[8] as num).toInt(),
      updatedAt: fields[9] == null ? 0 : (fields[9] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, ReminderItem obj) {
    writer
      ..writeByte(10)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.title)
      ..writeByte(2)
      ..write(obj.subtitle)
      ..writeByte(3)
      ..write(obj.weekday)
      ..writeByte(4)
      ..write(obj.hour)
      ..writeByte(5)
      ..write(obj.minute)
      ..writeByte(6)
      ..write(obj.enabled)
      ..writeByte(7)
      ..write(obj.lastFiredKey)
      ..writeByte(8)
      ..write(obj.createdAt)
      ..writeByte(9)
      ..write(obj.updatedAt);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is ReminderItemAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
