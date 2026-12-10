import 'pu_models.dart';

/// 使用当前用户已认证的 PU 会话查询个人指标和活动。
class PuApi {
  const PuApi(this._get, this._post);

  final Future<Map<String, dynamic>> Function(Uri uri) _get;

  final Future<Map<String, dynamic>> Function(Uri uri, Map<String, int> body)
  _post;

  Future<Map<String, dynamic>> _data(String path, Map<String, int> body) async {
    final response = await _post(Uri.https('apis.pocketuni.net', path), body);
    return _unwrap(response);
  }

  Map<String, dynamic> _unwrap(Map<String, dynamic> response) {
    if (response['code'] == null) throw const FormatException('PU 响应缺少状态码');
    if (response['code'].toString() != '0') {
      throw StateError('PU 查询失败（${response['code']}）');
    }
    final data = response['data'];
    if (data is! Map<String, dynamic>) throw const FormatException('PU 响应缺少数据');
    return data;
  }

  /// 查询当前账号的个人中心。
  Future<PuSummary> summary() async =>
      PuSummary.fromJson(await _data('/apis/user/pc-info', {}));

  /// 网页端全类型、全年份汇总的 PU 总学时。
  Future<num?> totalHours() async {
    final uri = Uri.https('apis.pocketuni.net', '/apis/credit/index', {
      'puType': '0',
      'year': '0',
    });
    final value = _unwrap(await _get(uri))['totalCredit'];
    if (value == null) return null;
    return value is num ? value : num.parse(value.toString());
  }

  /// 按网页默认顺序读取活动大厅。
  Future<PuActivityPage> catalog(int page) async {
    if (page < 1) throw RangeError.value(page, 'page');
    final data = await _data('/apis/activity/list', {
      'sort': 0,
      'page': page,
      'limit': 10,
    });
    return PuActivityPage.fromJson(data, page);
  }

  /// 按活动状态分页查询，页码从一开始。
  Future<PuActivityPage> activities(PuActivityStatus status, int page) async {
    if (page < 1) throw RangeError.value(page, 'page');
    final data = await _data('/apis/activity/myList', {
      'type': status.value,
      'page': page,
      'limit': 8,
    });
    return PuActivityPage.fromJson(data, page);
  }
}
