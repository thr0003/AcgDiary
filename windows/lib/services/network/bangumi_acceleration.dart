import 'package:acg_diary/services/network/acceleration_mode.dart';
import 'package:acg_diary/services/storage/storage.dart';

enum BangumiAcceleration implements AccelerationMode {
  auto,
  direct,
  ech,
  mirror;

  static BangumiAcceleration get current {
    final stored = values.asNameMap()[GStorage.getSetting(
      SettingsKeys.bangumiAcceleration,
    )];
    if (stored != null) return stored;
    // 旧版本只有一个镜像开关：开着等价于「镜像」档，关着等价于「自动」。
    return GStorage.getSetting(SettingsKeys.enableBangumiProxy)
        ? mirror
        : auto;
  }

  @override
  String get label => switch (this) {
    auto => '自动',
    direct => '直连',
    ech => 'ECH',
    mirror => '镜像',
  };

  @override
  String? get description => switch (this) {
    auto || direct || ech => null,
    mirror => '部分联网数据可能无法获取',
  };
}
