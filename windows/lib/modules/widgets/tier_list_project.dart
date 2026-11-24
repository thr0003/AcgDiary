import 'dart:convert';

import 'package:hive_ce/hive.dart';

/// 备选池 / 档位里的一张卡片来自哪里。
enum TierItemKind {
  /// Bangumi 搜索选来的番剧（不写数据库档案，只留封面缓存）。
  anime,

  /// 用户本地选的图片，已复制进私有目录。
  local,
}

/// 从夯到拉里的一张卡片。
///
/// [imagePath] 是应用私有目录里的封面副本（持久化，离线也能显示）；
/// [imageUrl] 留着做兜底：缓存文件被清掉时还能回网络取一次。
class TierItem {
  const TierItem({
    required this.id,
    required this.title,
    this.imagePath = '',
    this.imageUrl = '',
    this.bangumiId = 0,
    this.kind = TierItemKind.anime,
  });

  final String id;
  final String title;
  final String imagePath;
  final String imageUrl;
  final int bangumiId;
  final TierItemKind kind;

  bool get isLocal => kind == TierItemKind.local;

  TierItem copyWith({String? title, String? imagePath, String? imageUrl}) {
    return TierItem(
      id: id,
      title: title ?? this.title,
      imagePath: imagePath ?? this.imagePath,
      imageUrl: imageUrl ?? this.imageUrl,
      bangumiId: bangumiId,
      kind: kind,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'imagePath': imagePath,
        'imageUrl': imageUrl,
        'bangumiId': bangumiId,
        'kind': kind.name,
      };

  factory TierItem.fromJson(Map<String, dynamic> json) {
    return TierItem(
      id: '${json['id'] ?? ''}',
      title: '${json['title'] ?? ''}',
      imagePath: '${json['imagePath'] ?? ''}',
      imageUrl: '${json['imageUrl'] ?? ''}',
      bangumiId: json['bangumiId'] is num
          ? (json['bangumiId'] as num).toInt()
          : int.tryParse('${json['bangumiId']}') ?? 0,
      kind: json['kind'] == TierItemKind.local.name
          ? TierItemKind.local
          : TierItemKind.anime,
    );
  }
}

/// 一个档位（夯 / 顶级 / 人上人 / NPC / 拉完了 或用户自建）。
class TierGroup {
  TierGroup({
    required this.id,
    required this.name,
    required this.colorValue,
    List<TierItem> items = const [],
  }) : items = List<TierItem>.of(items);

  final String id;
  final String name;

  /// ARGB 颜色值（`0xFFE24B4A` 这种），存 int 免得依赖 Color。
  final int colorValue;

  final List<TierItem> items;

  TierGroup copyWith({
    String? name,
    int? colorValue,
    List<TierItem>? items,
  }) {
    return TierGroup(
      id: id,
      name: name ?? this.name,
      colorValue: colorValue ?? this.colorValue,
      items: items ?? this.items,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'colorValue': colorValue,
        'items': items.map((item) => item.toJson()).toList(),
      };

  factory TierGroup.fromJson(Map<String, dynamic> json) {
    final rawItems = json['items'];
    return TierGroup(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      colorValue: json['colorValue'] is num
          ? (json['colorValue'] as num).toInt()
          : int.tryParse('${json['colorValue']}') ?? 0xFF888780,
      items: rawItems is List
          ? rawItems
              .whereType<Map>()
              .map((item) => TierItem.fromJson(Map<String, dynamic>.from(item)))
              .toList()
          : const [],
    );
  }
}

/// 档位可选颜色（前五个就是新建项目预置的配色）。
const List<int> tierColorPalette = <int>[
  0xFFE24B4A,
  0xFFEF9F27,
  0xFF97C459,
  0xFF85B7EB,
  0xFF888780,
  0xFF7F77DD,
  0xFFD4537E,
  0xFF1D9E75,
  0xFF378ADD,
  0xFFBA7517,
];

/// 新建项目预置的五档：名称 + 配色。
const List<(String, int)> tierPresetGroups = <(String, int)>[
  ('夯', 0xFFE24B4A),
  ('顶级', 0xFFEF9F27),
  ('人上人', 0xFF97C459),
  ('NPC', 0xFF85B7EB),
  ('拉完了', 0xFF888780),
];

/// 一份「从夯到拉」项目。
///
/// 档位与备选池用 JSON 字符串存（[tiersJson] / [poolJson]），
/// 这样只需要一个 Hive 适配器，不用给每个嵌套类各开一个 typeId。
@HiveType(typeId: 104)
class TierListProject {
  TierListProject({
    required this.id,
    required this.name,
    this.tiersJson = '[]',
    this.poolJson = '[]',
    this.createdAt = 0,
    this.updatedAt = 0,
    this.sortOrder = 0,
  });

  @HiveField(0)
  final String id;

  @HiveField(1)
  final String name;

  /// `List<TierGroup>` 的 JSON。
  @HiveField(2)
  final String tiersJson;

  /// 备选池 `List<TierItem>` 的 JSON。
  @HiveField(3)
  final String poolJson;

  @HiveField(4)
  final int createdAt;

  @HiveField(5)
  final int updatedAt;

  @HiveField(6)
  final int sortOrder;

  List<TierGroup> get tiers => _decodeGroups(tiersJson);

  List<TierItem> get pool => _decodeItems(poolJson);

  int get tierCount => tiers.length;

  int get itemCount =>
      tiers.fold<int>(0, (sum, group) => sum + group.items.length) +
      pool.length;

  TierListProject copyWith({
    String? name,
    List<TierGroup>? tiers,
    List<TierItem>? pool,
    int? updatedAt,
    int? sortOrder,
  }) {
    return TierListProject(
      id: id,
      name: name ?? this.name,
      tiersJson: tiers == null ? tiersJson : encodeTiers(tiers),
      poolJson: pool == null ? poolJson : encodeItems(pool),
      createdAt: createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      sortOrder: sortOrder ?? this.sortOrder,
    );
  }

  /// 备份用的完整序列化（档位/备选池展开成 JSON 数组，不再套字符串）。
  Map<String, dynamic> toBackupJson() => {
        'id': id,
        'name': name,
        'tiers': tiers.map((group) => group.toJson()).toList(),
        'pool': pool.map((item) => item.toJson()).toList(),
        'createdAt': createdAt,
        'updatedAt': updatedAt,
        'sortOrder': sortOrder,
      };

  factory TierListProject.fromBackupJson(Map<String, dynamic> json) {
    final rawTiers = json['tiers'];
    final rawPool = json['pool'];
    return TierListProject(
      id: '${json['id'] ?? ''}',
      name: '${json['name'] ?? ''}',
      tiersJson: rawTiers is List
          ? encodeTiers(_decodeJsonList(rawTiers)
              .map(TierGroup.fromJson)
              .toList())
          : '[]',
      poolJson: rawPool is List
          ? encodeItems(_decodeJsonList(rawPool)
              .map(TierItem.fromJson)
              .toList())
          : '[]',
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

  static List<Map<String, dynamic>> _decodeJsonList(List raw) => raw
      .whereType<Map>()
      .map((item) => Map<String, dynamic>.from(item))
      .toList();

  static String encodeTiers(List<TierGroup> groups) =>
      jsonEncode(groups.map((group) => group.toJson()).toList());

  static String encodeItems(List<TierItem> items) =>
      jsonEncode(items.map((item) => item.toJson()).toList());

  static List<TierGroup> _decodeGroups(String raw) {
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((item) => TierGroup.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  static List<TierItem> _decodeItems(String raw) {
    if (raw.isEmpty) return const [];
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return decoded
          .whereType<Map>()
          .map((item) => TierItem.fromJson(Map<String, dynamic>.from(item)))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  /// 新建项目：预置五档空档位、备选池为空。
  factory TierListProject.fresh({
    required String id,
    required String name,
    required int now,
    required int sortOrder,
  }) {
    final groups = <TierGroup>[
      for (var i = 0; i < tierPresetGroups.length; i++)
        TierGroup(
          id: 'tier-$now-$i',
          name: tierPresetGroups[i].$1,
          colorValue: tierPresetGroups[i].$2,
        ),
    ];
    return TierListProject(
      id: id,
      name: name,
      tiersJson: encodeTiers(groups),
      poolJson: encodeItems(const []),
      createdAt: now,
      updatedAt: now,
      sortOrder: sortOrder,
    );
  }
}

class TierListProjectAdapter extends TypeAdapter<TierListProject> {
  @override
  final typeId = 104;

  @override
  TierListProject read(BinaryReader reader) {
    final numOfFields = reader.readByte();
    final fields = <int, dynamic>{
      for (int i = 0; i < numOfFields; i++) reader.readByte(): reader.read(),
    };
    return TierListProject(
      id: fields[0] == null ? '' : fields[0] as String,
      name: fields[1] == null ? '' : fields[1] as String,
      tiersJson: fields[2] == null ? '[]' : fields[2] as String,
      poolJson: fields[3] == null ? '[]' : fields[3] as String,
      createdAt: fields[4] == null ? 0 : (fields[4] as num).toInt(),
      updatedAt: fields[5] == null ? 0 : (fields[5] as num).toInt(),
      sortOrder: fields[6] == null ? 0 : (fields[6] as num).toInt(),
    );
  }

  @override
  void write(BinaryWriter writer, TierListProject obj) {
    writer
      ..writeByte(7)
      ..writeByte(0)
      ..write(obj.id)
      ..writeByte(1)
      ..write(obj.name)
      ..writeByte(2)
      ..write(obj.tiersJson)
      ..writeByte(3)
      ..write(obj.poolJson)
      ..writeByte(4)
      ..write(obj.createdAt)
      ..writeByte(5)
      ..write(obj.updatedAt)
      ..writeByte(6)
      ..write(obj.sortOrder);
  }

  @override
  int get hashCode => typeId.hashCode;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TierListProjectAdapter &&
          runtimeType == other.runtimeType &&
          typeId == other.typeId;
}
