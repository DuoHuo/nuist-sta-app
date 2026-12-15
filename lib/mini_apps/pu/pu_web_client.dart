import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';

import '../../core/network/direct_dio.dart';
import 'pu_api.dart';
import 'pu_models.dart';

/// 仅向 PU 网页 API 发送当前账号的查询请求。
class PuWebClient {
  final _client = createPuDio();

  /// 认证请求与登录请求采用各自明确的会话范围。
  PuApi queries(PuSession session) {
    return PuApi(
      (uri) => _request(uri, session: session),
      (uri, body) => _request(uri, body: body, session: session),
    );
  }

  Future<Map<String, dynamic>> _request(
    Uri uri, {
    Map<String, dynamic>? body,
    required PuSession session,
  }) async {
    final response = await _client.requestUri<String>(
      uri,
      data: body,
      options: Options(
        method: body == null ? 'GET' : 'POST',
        headers: {HttpHeaders.authorizationHeader: session.authorization},
      ),
    );
    return jsonDecode(response.data!) as Map<String, dynamic>;
  }

  void close() => _client.close(force: true);
}
