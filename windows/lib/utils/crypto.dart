import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:acg_diary/utils/bangumi_mirror_credentials.dart';

String generateBangumiMirrorSearchSignature({
  required String method,
  required String path,
  required String body,
  required int timestamp,
}) {
  final id = bangumiMirrorCredentials['id']!;
  final value = bangumiMirrorCredentials['value']!;
  final bodyDigest = sha256.convert(utf8.encode(body)).toString();
  final data = id + timestamp.toString() + method + path + bodyDigest + value;
  final digest = sha256.convert(utf8.encode(data));
  return base64Encode(digest.bytes);
}

Future<String> calculateFileHash(File file) async {
  final bytes = await file.readAsBytes();
  final digest = sha256.convert(bytes);
  return digest.toString();
}
