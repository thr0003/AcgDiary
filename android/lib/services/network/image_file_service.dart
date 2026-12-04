import 'dart:io' show HttpClientResponseCompressionState;

import 'package:ech_http/ech_http.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:acg_diary/request/core/ech_transport.dart';
import 'package:acg_diary/request/core/network_config.dart';
import 'package:acg_diary/services/network/bangumi_image_url_rewriter.dart';
import 'package:acg_diary/services/network/image_acceleration.dart';
import 'package:acg_diary/services/network/image_file_response.dart';
import 'package:acg_diary/services/network/network_health.dart';
import 'package:acg_diary/utils/constants.dart' show bangumiHTTPHeader;

class ImageFileService extends FileService {
  final _clients = <http.Client>{};
  bool _closed = false;

  void close() {
    _closed = true;
    for (final client in _clients) {
      client.close();
    }
    _clients.clear();
  }

  @override
  Future<FileServiceResponse> get(
    String url, {
    Map<String, String>? headers,
  }) async {
    if (_closed) throw StateError('Image file service is closed');
    final uri = Uri.parse(url);
    Object? lastError;
    StackTrace? lastStack;
    // 自动档会有两条候选，第一条失败就换第二条再试一次。
    for (final mode in ImageAcceleration.plan(uri)) {
      try {
        final response = await _fetch(uri, mode, headers);
        if (mode == ImageAcceleration.ech) NetworkHealth.reportEchSuccess();
        return response;
      } catch (error, stackTrace) {
        lastError = error;
        lastStack = stackTrace;
        if (mode == ImageAcceleration.ech) NetworkHealth.reportEchFailure();
      }
    }
    Error.throwWithStackTrace(lastError!, lastStack!);
  }

  Future<FileServiceResponse> _fetch(
    Uri source,
    ImageAcceleration mode,
    Map<String, String>? headers,
  ) async {
    var uri = source;
    final bangumiImage = BangumiImageUrlRewriter.isBangumiImage(source);
    final ech = mode == ImageAcceleration.ech && bangumiImage;
    if (ech) {
      uri = uri.replace(scheme: 'https');
    } else if (mode == ImageAcceleration.mirror) {
      uri = BangumiImageUrlRewriter.rewrite(uri);
    }

    final request = http.Request('GET', uri);
    final Future<http.StreamedResponse> Function(http.BaseRequest) send;
    final void Function() release;
    if (ech) {
      final lease = EchTransport.lease(uri);
      send = lease.send;
      release = lease.release;
      request.headers['user-agent'] = bangumiHTTPHeader['user-agent']!;
    } else {
      final client = IOClient(NetworkConfig.fromSettings().createHttpClient());
      _clients.add(client);
      send = client.send;
      release = () => _release(client);
    }
    if (headers != null) request.headers.addAll(headers);

    final http.StreamedResponse response;
    try {
      response = await send(request);
    } catch (_) {
      release();
      rethrow;
    }
    return createImageFileResponse(
      response,
      // ECH preserves wire lengths after decompression; decoded size is unknown.
      contentLength:
          response is EchResponse &&
              response.compressionState ==
                  HttpClientResponseCompressionState.decompressed
          ? null
          : response.contentLength,
      onComplete: release,
    );
  }

  void _release(http.Client client) {
    if (_clients.remove(client)) client.close();
  }
}
