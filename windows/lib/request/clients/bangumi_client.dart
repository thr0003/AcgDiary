import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:acg_diary/request/config/api_endpoints.dart';
import 'package:acg_diary/request/core/dio_factory.dart';
import 'package:acg_diary/request/core/ech_adapter.dart';
import 'package:acg_diary/request/core/network_error_mapper.dart';
import 'package:acg_diary/services/network/automatic_priority.dart';
import 'package:acg_diary/services/network/bangumi_acceleration.dart';
import 'package:acg_diary/services/network/mirror_source.dart';
import 'package:acg_diary/services/network/network_health.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/utils/bangumi_mirror_credentials.dart';
import 'package:acg_diary/utils/constants.dart';
import 'package:acg_diary/utils/crypto.dart';

/// 一次尝试：走哪条通道、要不要用快速失败。
///
/// [fastFail] 只对自动档的 ECH 生效：把超时压到几秒，否则降级前每个请求都要
/// 先罚站十几秒，降级就失去意义了。
typedef _Hop = ({BangumiAcceleration route, bool fastFail});

class BangumiClient {
  BangumiClient._();

  static final BangumiClient instance = BangumiClient._();

  static const _fastConnectTimeout = Duration(seconds: 3);
  static const _fastReceiveTimeout = Duration(seconds: 4);

  Future<dynamic> get(
    String url, {
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = false,
    String? accessToken,
    CancelToken? cancelToken,
  }) => _request(
    'GET',
    url,
    queryParameters: queryParameters,
    requiresAuth: requiresAuth,
    accessToken: accessToken,
    cancelToken: cancelToken,
  );

  Future<dynamic> post(
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    bool requiresAuth = false,
    CancelToken? cancelToken,
  }) => _request(
    'POST',
    url,
    data: data,
    queryParameters: queryParameters,
    requiresAuth: requiresAuth,
    cancelToken: cancelToken,
  );

  Future<dynamic> _request(
    String method,
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    required bool requiresAuth,
    String? accessToken,
    CancelToken? cancelToken,
  }) async {
    final uri = Uri.parse(url);
    final hops = _plan(uri, method, requiresAuth);
    DioException? failure;
    for (final hop in hops) {
      try {
        final result = await _send(
          hop,
          method,
          uri,
          url,
          data: data,
          queryParameters: queryParameters,
          requiresAuth: requiresAuth,
          accessToken: accessToken,
          cancelToken: cancelToken,
        );
        if (hop.route == BangumiAcceleration.ech) {
          NetworkHealth.reportEchSuccess();
        }
        return result;
      } on DioException catch (e) {
        failure = e;
        // 4xx/5xx 是业务错误，换通道只会再错一次。
        if (!_isChannelFailure(e)) break;
        if (hop.route == BangumiAcceleration.ech) {
          NetworkHealth.reportEchFailure();
        }
      }
    }
    throw await NetworkErrorMapper.mapException(failure!);
  }

  Future<dynamic> _send(
    _Hop hop,
    String method,
    Uri uri,
    String url, {
    Object? data,
    Map<String, dynamic>? queryParameters,
    required bool requiresAuth,
    String? accessToken,
    CancelToken? cancelToken,
  }) async {
    final route = hop.route;
    final fast = hop.fastFail && route == BangumiAcceleration.ech;
    final target = route == BangumiAcceleration.mirror
        ? _mirrorUrl(uri) ?? url
        : url;
    final response = await DioFactory.bangumiDio.request(
      target,
      data: data,
      queryParameters: queryParameters,
      options: Options(
        method: method,
        headers: _headers(
          route: route,
          requiresAuth: requiresAuth,
          accessToken: accessToken,
          method: method,
          path: uri.path,
          data: data,
        ),
        extra: route == BangumiAcceleration.ech ? echExtra : null,
        connectTimeout: fast ? _fastConnectTimeout : null,
        receiveTimeout: fast ? _fastReceiveTimeout : null,
      ),
      cancelToken: cancelToken,
    );
    return response.data;
  }

  /// 按当前设置把请求排成一条尝试顺序（第一条失败才走第二条）。
  List<_Hop> _plan(Uri uri, String method, bool requiresAuth) {
    // 非番剧域名（WebDAV 之类）没有备选通道。
    if (!ApiEndpoints.bangumiPublicApiHosts.contains(uri.host)) {
      return [(route: BangumiAcceleration.direct, fastFail: false)];
    }
    // 账号相关、同步开启、受保护路径：镜像拿不到（缺签名）或不该看，只能 ECH。
    if (requiresAuth ||
        GStorage.getSetting(SettingsKeys.bangumiSyncEnable) ||
        _isProtectedMirrorPath(method, uri.path)) {
      return [(route: BangumiAcceleration.ech, fastFail: false)];
    }

    final mode = BangumiAcceleration.current;
    switch (mode) {
      case BangumiAcceleration.auto:
        if (_mirrorUrl(uri) == null) {
          // 这家镜像不提供该接口（如 anibt 没有 /p1/calendar），直接走 ECH。
          return [(route: BangumiAcceleration.ech, fastFail: true)];
        }
        final echFirst =
            AutomaticPriority.current.isEchFirst &&
            !NetworkHealth.echCoolingDown;
        return echFirst
            ? [
                (route: BangumiAcceleration.ech, fastFail: true),
                (route: BangumiAcceleration.mirror, fastFail: false),
              ]
            : [
                (route: BangumiAcceleration.mirror, fastFail: false),
                (route: BangumiAcceleration.ech, fastFail: true),
              ];
      case BangumiAcceleration.mirror:
        // 镜像不提供这个接口时退回 ECH，否则只会拿到 404。
        return _mirrorUrl(uri) == null
            ? [(route: BangumiAcceleration.ech, fastFail: false)]
            : [(route: BangumiAcceleration.mirror, fastFail: false)];
      case BangumiAcceleration.direct:
      case BangumiAcceleration.ech:
        return [(route: mode, fastFail: false)];
    }
  }

  String? _mirrorUrl(Uri uri) {
    final source = MirrorSource.current;
    final path = source.adaptApiPath(uri.path);
    if (path == null) return null;
    return source.apiDomain +
        path +
        (uri.hasQuery ? '?${uri.query}' : '');
  }

  static bool _isChannelFailure(DioException error) => switch (error.type) {
    DioExceptionType.badResponse ||
    DioExceptionType.cancel ||
    DioExceptionType.transformTimeout => false,
    _ => true,
  };

  Map<String, dynamic> _headers({
    required BangumiAcceleration route,
    required bool requiresAuth,
    String? accessToken,
    required String method,
    required String path,
    Object? data,
  }) {
    final headers = <String, dynamic>{...bangumiHTTPHeader};
    final bangumiSyncEnable = GStorage.getSetting(
      SettingsKeys.bangumiSyncEnable,
    );
    final token =
        (accessToken ??
                GStorage.getSetting<String>(SettingsKeys.bangumiAccessToken))
            .trim();
    // 镜像由第三方转发，账号 token 一律不出门。
    if (route != BangumiAcceleration.mirror &&
        (requiresAuth || bangumiSyncEnable) &&
        token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    if (route == BangumiAcceleration.mirror &&
        _isProtectedMirrorPath(method, path)) {
      final timestamp = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      final body = data == null ? '' : jsonEncode(data);
      headers['X-AppId'] = bangumiMirrorCredentials['id'];
      headers['X-Timestamp'] = timestamp;
      headers['X-Signature'] = generateBangumiMirrorSearchSignature(
        method: method,
        path: path,
        body: body,
        timestamp: timestamp,
      );
    }
    return headers;
  }

  bool _isProtectedMirrorPath(String method, String path) {
    if (method == 'POST' && path == '/v0/search/subjects') {
      return true;
    }
    if (method != 'GET') {
      return false;
    }
    return path.startsWith('/p1/subjects/') && path.endsWith('/comments') ||
        path.startsWith('/p1/episodes/') && path.endsWith('/comments') ||
        path.startsWith('/p1/characters/') && path.endsWith('/comments');
  }
}
