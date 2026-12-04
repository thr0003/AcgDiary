import 'package:acg_diary/services/storage/storage.dart';

/// 「自动」档先试哪条通道。
///
/// ECH 拿到的是官方实时数据，镜像可能滞后（实测时间表缓存到过 31 小时），所以
/// 默认 ECH 优先；代价是封锁窗口期要先等一次快速失败再降级。镜像优先适合
/// 「宁可看旧数据也不要空页」的场景。
enum AutomaticPriority {
  echFirst,
  mirrorFirst;

  static AutomaticPriority get current =>
      values.asNameMap()[GStorage.getSetting(
        SettingsKeys.automaticPriority,
      )] ??
      echFirst;

  String get label => switch (this) {
    echFirst => 'ECH 优先',
    mirrorFirst => '镜像优先',
  };

  bool get isEchFirst => this == echFirst;
}
