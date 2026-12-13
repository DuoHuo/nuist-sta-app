import 'dart:convert';
import 'dart:io';

import 'pu_api.dart';
import 'pu_models.dart';

/// 仅向 PU 网页 API 发送当前账号的查询请求。
class PuWebClient {
  PuWebClient({HttpClient? client}) : _client = client ?? HttpClient();

  final HttpClient _client;
  static const host = 'apis.pocketuni.net';

  /// 认证请求与登录请求采用各自明确的会话范围。
  PuApi queries(PuSession session) => PuApi(
    (uri) => _request(uri, session: session),
    (uri, body) => _request(uri, body: body, session: session),
  );

  Future<Map<String, dynamic>> _request(
    Uri uri, {
    Map<String, dynamic>? body,
    PuSession? session,
  }) async {
    if (uri.origin != 'https://$host' || uri.userInfo.isNotEmpty) {
      throw ArgumentError('PU 请求地址无效');
    }
    final request = await _client
        .openUrl(body == null ? 'GET' : 'POST', uri)
        .timeout(const Duration(seconds: 15));
    request.followRedirects = false;
    if (session != null) {
      request.headers.set(
        HttpHeaders.authorizationHeader,
        session.authorization,
      );
    }
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.add(utf8.encode(jsonEncode(body)));
    }
    final response = await request.close().timeout(const Duration(seconds: 20));
    final content = await utf8.decoder
        .bind(response)
        .timeout(const Duration(seconds: 20))
        .join();
    if (response.statusCode != 200) {
      throw HttpException('PU HTTP ${response.statusCode}');
    }
    return jsonDecode(content) as Map<String, dynamic>;
  }

  void close() => _client.close(force: true);
}
