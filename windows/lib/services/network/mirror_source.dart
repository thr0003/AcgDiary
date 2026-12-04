import 'package:acg_diary/services/storage/storage.dart';

/// 可选的第三方 Bangumi 反代服务。
///
/// 两家镜像覆盖范围不同，路径适配写在 [adaptApiPath] 里：
///
/// - [kazumi] 反代官方 `api.bgm.tv`，路径原样转发（`/p1/*`、`/v0/*` 都有）；
///   图片走通用代理 `wsrv.nl`。
/// - [anibt] 只反代 `/v0/*`，`/p1/*` 一律 404，所以 `/p1/subjects/{id}` 要改写成
///   `/v0/subjects/{id}`，其余 `p1` 路径返回 null 表示「这家不提供」；图片用自己的
///   `bgmimg.anibt.net`，同路径直取。
///
/// 这里刻意只有两家、不做自定义域名：软件的能力边界锁在「访问 Bangumi 数据」
/// 上，不给它变成通用反代客户端的机会。
enum MirrorSource {
  kazumi,
  anibt;

  static MirrorSource get current =>
      values.asNameMap()[GStorage.getSetting(SettingsKeys.mirrorSource)] ??
      anibt;

  String get label => switch (this) {
    kazumi => 'Kazumi',
    anibt => 'anibt',
  };

  /// 接口镜像的根地址。
  String get apiDomain => switch (this) {
    kazumi => 'https://api.kazumi.fyi',
    anibt => 'https://bgmapi.anibt.net',
  };

  /// 把官方接口路径翻译成镜像侧路径；`null` 表示这家镜像不提供该接口。
  String? adaptApiPath(String path) {
    switch (this) {
      case kazumi:
        return path;
      case anibt:
        if (!path.startsWith('/p1/')) return path;
        // /p1/subjects/{id} 与 /v0/subjects/{id} 结构相同，可以直接换前缀。
        final segments = path.split('/');
        if (segments.length == 4 &&
            segments[1] == 'p1' &&
            segments[2] == 'subjects' &&
            segments[3].isNotEmpty) {
          return '/v0/subjects/${segments[3]}';
        }
        return null;
    }
  }

  /// 把番剧图片地址改写到镜像。调用方需先用
  /// [BangumiImageUrlRewriter.isBangumiImage] 判断是不是番剧图。
  Uri mirrorImage(Uri uri) => switch (this) {
    kazumi => Uri.https('wsrv.nl', '/', {
      'url': uri.host + uri.path + (uri.hasQuery ? '?${uri.query}' : ''),
      if (uri.path.toLowerCase().endsWith('.gif')) 'n': '-1',
    }),
    anibt => Uri.https('bgmimg.anibt.net', uri.path),
  };
}
