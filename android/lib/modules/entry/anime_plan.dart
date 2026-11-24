import 'package:hive_ce/hive.dart';

/// 用户自建的番剧计划（一份有序的档案 key 列表）。
///
/// 只存 [AnimeEntry.key] 引用，不复制档案内容：数据库里改评分、状态、
/// 主观标签，计划里会同步看到；数据库删档时计划里的对应项也会被清掉。
@HiveType(typeId: 103)
class AnimePlan {
  AnimePlan({
    required this.id,
    required this.name,
    List<String> entryKeys = const [],
    this.createdAt = 0,
    this.updatedAt = 0,
    this.sortOrder = 0,
  }) : entryKeys = List<String>.of(entryKeys);

  @HiveField(0)
  String id;

  @HiveField(1)
  String name;

  /// 计划内的番剧，顺序即用户拖动 / 添加后的顺序。
  @HiveField(2)
  List<String> entryKeys;

  @HiveField(3)
  int createdAt;

  @HiveField(4)
  int updatedAt;

  /// 计划列表里的显示顺序，越大越靠前；新建计划取当前最大值 + 1。
  @HiveField(5)
  int sortOrder;

  int get count => entryKeys.length;

  bool contains(String entryKey) => entryKeys.contains(entryKey);

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'entryKeys': entryKeys,
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'sortOrder': sortOrder,
      };

  factory AnimePlan.fromJson(Map<String, dynamic> json) {
    final rawKeys = json['entryKeys'];
    return AnimePlan(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      entryKeys: rawKeys is List ? rawKeys.map((e) => '$e').toList() : const [],
      createdAt: json['createdAt'] is num
          ? (json['createdAt'] as num).toInt()
          : int.tryParse('${json['createdAt']}') ?? 0,
      updatedAt: json['updatedAt'] is num
          ? (json['updatedAt'] as num).toInt()
          : int.tryParse('${json['updatedAt']}') ?? 0,
      sortOrder: json['sortOrder'] is num
          ? (json['sortOrder'] as num).toInt()
          : int.tryParse('${json['sortOrder']}') ?? 0,
    );
  }

  AnimePlan copyWith({
    String? id,
    String? name,
    List<String>? entryKeys,
    int? createdAt,
    int? updatedAt,
    int? sortOrder,
  }) {
    return AnimePlan(
      id: id ?? this.id,
      name: name ?? this.name,
      entryKeys: entryKeys ?? this.entryKeys,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }
}

class AnimePlanAdapter extends TypeAdapter<AnimePlan> {
  @override
  final typeId = 103;

  @override
  AnimePlan read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return AnimePlan(
      id: fields[0] == null ? '' : fields[0] as String,
      name: fields[1] == null ? '' : fields[1] as String,
      entryKeys: fields[2] == null
          ? const []
          : (fields[2] as List).cast<String>(),
      createdAt: fields[3] == null ? 0 : (fields[3] as num).toInt(),
      updatedAt: fields[4] == null ? 0 : (fields[4] as num).toInt(),
      sortOrder: fields[5] == null ? 0 : (fields[5] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, AnimePlan obj) {
    writer
      ..writeByte(6)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.entryKeys)
      ..writeByte(3)
      ..write(obj.createdAt)
      ..writeByte(4)
      ..write(obj.updatedAt)
      ..writeByte(5)
      ..write(obj.sortOrder);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AnimePlanAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
