import 'package:dio/dio.dart';

import '../../core/config/api_endpoints.dart';
import '../../core/network/owned_api_client.dart';
import 'timetable_import_models.dart';

/// 仅调用社团服务器解析 WakeUp 分享口令，独立客户端不携带门户 Cookie 或凭据。
///
/// 调试服务器只提供示例数据，统一拦截器会在请求发出前移除输入的口令。
class TimetableImportApi {
  TimetableImportApi({Dio? dio})
    : _ownsDio = dio == null,
      _dio =
          dio ??
          createOwnedApiDio(
            options: BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              sendTimeout: const Duration(seconds: 20),
              receiveTimeout: const Duration(seconds: 30),
            ),
          );

  final Dio _dio;
  final bool _ownsDio;

  /// 仅在 Debug 构建启用调试服务器时展示，示例也通过网络请求解析。
  static const String demoShareKey = 'DEBUG-TEST';
  static const String demoShareText = '调试课表分享口令为「$demoShareKey」';

  /// 示例入口和手动输入共用同一条件，调试服务未就绪时都不开放。
  static bool get canUseExample => providesWakeupExample;

  // 调试服务器签发的示例和旧版本示例都不能发送给真实服务。
  static const _exampleKeys = {
    demoShareKey,
    '00000000000000000000000000000001',
    '11111111111111111111111111111111',
    'MOCK',
    'DEMO',
  };

  /// 提取并校验口令。页面在隐私确认前检查，API 也保护直接调用。
  static String validateShareText(String rawInput) {
    final key = extractWakeupShareKey(rawInput);
    if (!canUseExample && _exampleKeys.contains(key.toUpperCase())) {
      throw const TimetableImportException(
        '示例口令仅可在调试服务器环境使用，请输入有效的分享口令',
        code: 'import_example_unavailable',
      );
    }
    return key;
  }

  /// 根据粘贴文本提取口令并拉取解析后的课表结构。
  Future<WakeupImportResult> fetchByShareText(
    String rawInput, {
    CancelToken? cancelToken,
  }) async {
    final shareKey = validateShareText(rawInput);
    try {
      final response = await _dio.post<Object?>(
        kTimetableWakeupImportEndpoint,
        data: {'code': shareKey},
        cancelToken: cancelToken,
      );
      final body = response.data;
      if (body is Map && body['code'] == 0 && body['data'] is Map) {
        final data = Map<String, dynamic>.from(body['data'] as Map);
        return WakeupImportParser.parsePayload(data, isMock: canUseExample);
      }
      if (body is Map && body['message'] is String) {
        throw TimetableImportException(
          body['message'] as String,
          code: 'import_server_rejected',
        );
      }
      throw const TimetableImportException(
        '解析口令失败，服务器返回了无效数据',
        code: 'import_invalid_response',
      );
    } on DioException catch (error, stackTrace) {
      if (CancelToken.isCancel(error)) rethrow;
      final status = error.response?.statusCode;
      final body = error.response?.data;
      if (body is Map && body['message'] is String) {
        throw TimetableImportException(
          body['message'] as String,
          code: 'import_request_failed',
          cause: error,
          causeStackTrace: stackTrace,
        );
      }
      if (status == 404 || status == 501) {
        throw TimetableImportException(
          '服务端分享口令解析接口暂不可用，请稍后重试',
          code: 'import_endpoint_not_implemented',
          cause: error,
          causeStackTrace: stackTrace,
        );
      }
      throw TimetableImportException(
        '无法解析口令，请检查网络或稍后重试',
        code: 'import_request_failed',
        cause: error,
        causeStackTrace: stackTrace,
      );
    }
  }

  /// 释放本类创建的网络客户端。
  void close() {
    if (_ownsDio) _dio.close(force: true);
  }
}
