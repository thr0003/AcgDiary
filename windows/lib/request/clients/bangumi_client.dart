import 'package:dio/dio.dart';
import 'package:acg_diary/request/config/api_endpoints.dart';
import 'package:acg_diary/request/core/dio_factory.dart';
import 'package:acg_diary/request/core/ech_adapter.dart';
import 'package:acg_diary/request/core/network_error_mapper.dart';
import 'package:acg_diary/services/storage/storage.dart';
import 'package:acg_diary/utils/constants.dart';

/// 请求走哪条路。
///
/// 条目类公开接口固定优先 Kazumi 镜像；镜像连不上时退回官方接口的 ECH 通道，
/// 所以镜像挂掉只影响速度，不影响能不能用。
enum _Route { direct, ech, mirror }

class BangumiClient {
  BangumiClient._();

  static final BangumiClient instance = BangumiClient._();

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
    final route = _route(uri, method, requiresAuth);

    if (route == _Route.mirror) {
      try {
        return await _send(
          method,
          ApiEndpoints.bangumiMirrorDomain +
              uri.path +
              (uri.hasQuery ? '?${uri.query}' : ''),
          route: _Route.mirror,
          data: data,
          queryParameters: queryParameters,
          requiresAuth: requiresAuth,
          accessToken: accessToken,
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        // 镜像只在「连不上」时退回官方；4xx/5xx 说明镜像确实是这个答复，
        // 再打一次官方只会把错误藏起来。
        if (!_isTransportFailure(e)) {
          throw await NetworkErrorMapper.mapException(e);
        }
      }
    }

    try {
      return await _send(
        method,
        url,
        route: route == _Route.mirror ? _Route.ech : route,
        data: data,
        queryParameters: queryParameters,
        requiresAuth: requiresAuth,
        accessToken: accessToken,
        cancelToken: cancelToken,
      );
    } on DioException catch (e) {
      throw await NetworkErrorMapper.mapException(e);
    }
  }

  Future<dynamic> _send(
    String method,
    String target, {
    required _Route route,
    required Object? data,
    required Map<String, dynamic>? queryParameters,
    required bool requiresAuth,
    required String? accessToken,
    required CancelToken? cancelToken,
  }) async {
    final response = await DioFactory.bangumiDio.request(
      target,
      data: data,
      queryParameters: queryParameters,
      options: Options(
        method: method,
        headers: _headers(
          requiresAuth: requiresAuth,
          accessToken: accessToken,
        ),
        extra: route == _Route.ech ? echExtra : null,
      ),
      cancelToken: cancelToken,
    );
    return response.data;
  }

  _Route _route(Uri uri, String method, bool requiresAuth) {
    if (!ApiEndpoints.bangumiPublicApiHosts.contains(uri.host)) {
      return _Route.direct;
    }
    // 账号相关的请求只打官方接口，不经过任何第三方。
    if (requiresAuth) return _Route.ech;
    // 镜像对这些接口要 X-Signature，签名密钥由 CI 注入，本地构建是空字符串，
    // 走镜像只会拿回 401。搜索与评论统一走 ECH 直连官方。
    if (_isProtectedMirrorPath(method, uri.path)) {
      return _Route.ech;
    }
    return _Route.mirror;
  }

  Map<String, dynamic> _headers({
    required bool requiresAuth,
    String? accessToken,
  }) {
    final headers = <String, dynamic>{...bangumiHTTPHeader};
    final bangumiSyncEnable = GStorage.getSetting(
      SettingsKeys.bangumiSyncEnable,
    );
    final token =
        (accessToken ??
                GStorage.getSetting<String>(SettingsKeys.bangumiAccessToken))
            .trim();
    if ((requiresAuth || bangumiSyncEnable) && token.isNotEmpty) {
      headers['Authorization'] = 'Bearer $token';
    }
    return headers;
  }

  /// 连不上（DNS、超时、证书）才值得换一条路重试。
  bool _isTransportFailure(DioException e) => switch (e.type) {
    DioExceptionType.connectionTimeout ||
    DioExceptionType.sendTimeout ||
    DioExceptionType.receiveTimeout ||
    DioExceptionType.connectionError ||
    DioExceptionType.badCertificate ||
    DioExceptionType.unknown => true,
    _ => false,
  };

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
