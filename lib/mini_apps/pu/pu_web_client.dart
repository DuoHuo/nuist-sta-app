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

  /// 使用用户选择的南信大 PU 账号完成登录。
  Future<PuLoginResult> login(String account, String password) async {
    final schools = await _request(Uri.https(host, '/uc/school/list'));
    final data = _data(schools);
    final rows = data['list'] as List;
    final school = rows.whereType<Map>().singleWhere(
      (row) => row['name'] == '南京信息工程大学',
    );
    final sid = int.parse(school['id'].toString());
    final body = <String, dynamic>{
      'sid': sid,
      'device': 'pc',
      'userName': account,
      'password': password,
    };
    if (RegExp(r'^1\d{10}$').hasMatch(account)) {
      final result = await _request(
        Uri.https(host, '/uc/active/phone'),
        body: {'sid': sid, 'phone': account},
      );
      final users = _data(result)['users'] as List;
      final user = users.whereType<Map>().singleWhere(
        (row) => row['schoolName'] == school['name'],
      );
      body['userName'] = user['username'];
      body['phone'] = account;
    }
    final result = await _request(
      Uri.https(host, '/uc/user/login'),
      body: body,
    );
    return PuLoginResult.fromData(_data(result), sid);
  }

  /// 用户主动请求短信验证码。
  Future<void> sendCode(PuSmsRequired challenge) async {
    final response = await _request(
      Uri.https(host, '/uc/active/verification/code'),
      body: {'phone': challenge.phone, 'codeType': 0},
    );
    if (response['code'].toString() != '0') throw StateError('验证码发送失败');
  }

  /// 提交本次登录挑战的验证码。
  Future<PuLoginResult> verify(PuSmsRequired challenge, String code) async {
    final response = await _request(
      Uri.https(host, '/uc/user/login'),
      body: {
        'device': 'pc',
        'type': 8,
        'sid': challenge.sid,
        'userName': challenge.username,
        'phone': challenge.phone,
        'code': code,
      },
    );
    return PuLoginResult.fromData(_data(response), challenge.sid);
  }

  Map<String, dynamic> _data(Map<String, dynamic> response) {
    if (response['code'].toString() != '0') throw StateError('PU 未接受此请求');
    return response['data'] as Map<String, dynamic>;
  }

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
