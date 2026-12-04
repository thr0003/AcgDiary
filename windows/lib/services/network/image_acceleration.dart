import 'package:acg_diary/services/network/acceleration_mode.dart';
import 'package:acg_diary/services/network/automatic_priority.dart';
import 'package:acg_diary/services/network/bangumi_image_url_rewriter.dart';
import 'package:acg_diary/services/network/network_health.dart';
import 'package:acg_diary/services/storage/storage.dart';

enum ImageAcceleration implements AccelerationMode {
  auto,
  direct,
  ech,
  mirror;

  static ImageAcceleration get current =>
      values.asNameMap()[GStorage.getSetting(
        SettingsKeys.imageAcceleration,
      )] ??
      auto;

  /// 按当前设置排出这条图片的尝试顺序。
  ///
  /// 非番剧图片（头像、其它站点）没有加速通道可言，直接用系统网络；否则按
  /// 「自动优先」决定先试谁，失败再换另一条。
  static List<ImageAcceleration> plan(Uri uri) {
    if (!BangumiImageUrlRewriter.isBangumiImage(uri)) {
      return const [ImageAcceleration.direct];
    }
    final mode = current;
    switch (mode) {
      case ImageAcceleration.auto:
        final echFirst =
            AutomaticPriority.current.isEchFirst &&
            !NetworkHealth.echCoolingDown;
        return echFirst
            ? const [ImageAcceleration.ech, ImageAcceleration.mirror]
            : const [ImageAcceleration.mirror, ImageAcceleration.ech];
      case ImageAcceleration.direct:
      case ImageAcceleration.ech:
      case ImageAcceleration.mirror:
        return [mode];
    }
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
