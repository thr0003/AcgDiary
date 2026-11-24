import 'dart:convert';

import 'package:hive_ce/hive.dart';

/// 最佳盘点里的一个奖项。
///
/// 奖项是独立列表，行 / 列只决定排布；封面同样按「持久作品」铁律缓存到私有目录。
class AwardItem {
  const AwardItem({
    required this.id,
    required this.title,
    this.animeTitle = '',
    this.coverPath = '',
    this.coverUrl = '',
    this.bangumiId = 0,
  });

  final String id;

  /// 奖项名（年度最佳番剧 / 最佳 OP / 意难平 …）。
  final String title;

  final String animeTitle;
  final String coverPath;
  final String coverUrl;
  final int bangumiId;

  bool get hasWinner => animeTitle.trim().isNotEmpty || coverPath.isNotEmpty;

  AwardItem copyWith({
    String? title,
    String? animeTitle,
    String? coverPath,
    String? coverUrl,
    int? bangumiId,
  }) {
    return AwardItem(
      id: id,
      title: title ?? this.title,
      animeTitle: animeTitle ?? this.animeTitle,
      coverPath: coverPath ?? this.coverPath,
      coverUrl: coverUrl ?? this.coverUrl,
      bangumiId: bangumiId ?? this.bangumiId,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'animeTitle': animeTitle,
        'coverPath': coverPath,
        'coverUrl': coverUrl,
        'bangumiId': bangumiId,
      };

  factory AwardItem.fromJson(Map<String, dynamic> json) {
    return AwardItem(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      animeTitle: '${json['animeTitle'] ?? ''}',
      coverPath: '${json['coverPath'] ?? ''}',
      coverUrl: '${json['coverUrl'] ?? ''}',
      bangumiId: json['bangumiId'] is num
          ? (json['bangumiId'] as num).toInt()
          : int.tryParse('${json['bangumiId']}') ?? 0,
    );
  }
}

/// 新建项目预置的奖项名（每行一个，顺序即海报顺序）。
const List<String> awardPresetTitles = <String>[
  '最佳动画',
  '最佳原创',
  '最佳改编',
  '最佳画面',
  '最佳音乐',
  '最想安利',
  '最意难平',
  '最被低估',
  '最被过誉',
  '最欢乐',
  '最抽象',
  '最炒作',
];

/// 一份「最佳盘点」项目。
@HiveType(typeId: 105)
class AwardProject {
  AwardProject({
    required this.id,
    required this.name,
    this.rows = 2,
    this.cols = 4,
    this.fontScale = 1.0,
    this.awardsJson = '[]',
    this.createdAt = 0,
    this.updatedAt = 0,
    this.sortOrder = 0,
  });

  @HiveField(0)
  final String id;

  @HiveField(1)
  final String name;

  /// 网格行数（1–4）。
  @HiveField(2)
  final int rows;

  /// 网格列数（2–6）。
  @HiveField(3)
  final int cols;

  /// `List<AwardItem>` 的 JSON。
  @HiveField(4)
  final String awardsJson;

  @HiveField(5)
  final int createdAt;

  @HiveField(6)
  final int updatedAt;

  @HiveField(7)
  final int sortOrder;

  /// 海报字号缩放，1.0 = 100%。只影响文字，不影响格子高度。
  @HiveField(8)
  final double fontScale;

  List<AwardItem> get awards {
    if (awardsJson.isEmpty) return const [];
    try {
      final decoded = jsonDecode(awardsJson);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((item) => AwardItem.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 已填番剧的奖项数，列表页副标题用。
  int get filledCount => awards.where((award) => award.hasWinner).length;

  AwardProject copyWith({
    String? name,
    int? rows,
    int? cols,
    double? fontScale,
    List<AwardItem>? awards,
    int? updatedAt,
    int? sortOrder,
  }) {
    return AwardProject(
      id: id,
      name: name ?? this.name,
      rows: rows ?? this.rows,
      cols: cols ?? this.cols,
      fontScale: fontScale ?? this.fontScale,
      awardsJson: awards == null
          ? awardsJson
          : jsonEncode(awards.map((award) => award.toJson()).toList()),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  Map<String, dynamic> toBackupJson() => {
        'id': id,
        'name': name,
        'rows': rows,
        'cols': cols,
        'fontScale': fontScale,
        'awards': awards.map((award) => award.toJson()).toList(),
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'sortOrder': sortOrder,
      };

  factory AwardProject.fromBackupJson(Map<String, dynamic> json) {
    final rawAwards = json['awards'];
    final awards = rawAwards is List
        ? rawAwards
            .whereType<Map>()
            .map((item) => AwardItem.fromJson(Map<String, dynamic>.from(item)))
            .toList()
        : <AwardItem>[];
    return AwardProject(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      rows: json['rows'] is num ? (json['rows'] as num).toInt() : 2,
      cols: json['cols'] is num ? (json['cols'] as num).toInt() : 4,
      fontScale: json['fontScale'] is num
          ? (json['fontScale'] as num).toDouble()
          : 1.0,
      awardsJson: jsonEncode(awards.map((award) => award.toJson()).toList()),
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

  factory AwardProject.fresh({
    required String id,
    required String name,
    required int now,
    required int sortOrder,
  }) {
    final awards = <AwardItem>[
      for (var i = 0; i < awardPresetTitles.length; i++)
        AwardItem(id: 'award-$now-$i', title: awardPresetTitles[i]),
    ];
    return AwardProject(
      id: id,
      name: name,
      awardsJson: jsonEncode(awards.map((award) => award.toJson()).toList()),
      createdAt: now,
      updatedAt: now,
      sortOrder: sortOrder,
    );
  }
}

class AwardProjectAdapter extends TypeAdapter<AwardProject> {
  @override
  final typeId = 105;

  @override
  AwardProject read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return AwardProject(
      id: fields[0] == null ? '' : fields[0] as String,
      name: fields[1] == null ? '' : fields[1] as String,
      rows: fields[2] == null ? 2 : (fields[2] as num).toInt(),
      cols: fields[3] == null ? 4 : (fields[3] as num).toInt(),
      awardsJson: fields[4] == null ? '[]' : fields[4] as String,
      createdAt: fields[5] == null ? 0 : (fields[5] as num).toInt(),
      updatedAt: fields[6] == null ? 0 : (fields[6] as num).toInt(),
      sortOrder: fields[7] == null ? 0 : (fields[7] as num).toInt(),
      fontScale: fields[8] == null ? 1.0 : (fields[8] as num).toDouble(),
    );
  }

  @override
  void write(BinaryWriter writer, AwardProject obj) {
    writer
      ..writeByte(9)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.rows)
      ..writeByte(3)
      ..write(obj.cols)
      ..writeByte(4)
      ..write(obj.awardsJson)
      ..writeByte(5)
      ..write(obj.createdAt)
      ..writeByte(6)
      ..write(obj.updatedAt)
      ..writeByte(7)
      ..write(obj.sortOrder)
      ..writeByte(8)
      ..write(obj.fontScale);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is AwardProjectAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
