import 'package:dio/dio.dart';

import '../config/api_endpoints.dart';
import '../logging/app_log.dart';
import '../network/owned_api_client.dart';
import 'weather_models.dart';

/// 默认查询校区标识。
const String kWeatherDefaultCampus = 'nuist';

/// 一次天气接口请求的结果。
class WeatherFetchResult {
  const WeatherFetchResult({
    required this.notModified,
    this.data,
    this.etag,
    this.lastModified,
  });

  /// 服务端返回 304，沿用本地缓存。
  final bool notModified;

  /// 200 时的新天气数据；304 时为 null。
  final WeatherData? data;
  final String? etag;
  final String? lastModified;
}

/// 校园天气自有服务客户端，支持 `ETag` / `If-None-Match` 条件请求与 304 复用。
class WeatherApi {
  static final _log = AppLog.logger('core.weather.api');

  WeatherApi({Dio? dio, this.campus = kWeatherDefaultCampus})
    : _ownsDio = dio == null,
      _dio =
          dio ??
          createOwnedApiDio(
            options: BaseOptions(
              connectTimeout: const Duration(seconds: 10),
              receiveTimeout: const Duration(seconds: 10),
              responseType: ResponseType.json,
            ),
          );

  final Dio _dio;
  final bool _ownsDio;

  /// 请求的校区查询参数，默认 `nuist`。
  final String campus;

  /// 拉取天气数据；传入校验头时自动附加条件请求头。
  Future<WeatherFetchResult> fetch({String? etag, String? lastModified}) async {
    final response = await _dio.get<Object?>(
      kWeatherEndpoint,
      queryParameters: {'campus': campus},
      options: Options(
        headers: {'If-None-Match': ?etag, 'If-Modified-Since': ?lastModified},
        validateStatus: (s) => s != null && (s >= 200 && s < 300 || s == 304),
      ),
    );
    _log.debug(
      'fetch.response',
      fields: {
        'campus': campus,
        'status_code': response.statusCode,
        'not_modified': response.statusCode == 304,
      },
    );
    if (response.statusCode == 304) {
      return const WeatherFetchResult(notModified: true);
    }
    return WeatherFetchResult(
      notModified: false,
      data: parseWeatherResponse(response.data),
      etag: response.headers.value('etag'),
      lastModified: response.headers.value('last-modified'),
    );
  }

  /// 释放本类创建的客户端，外部注入的客户端由调用方管理。
  void close() {
    if (_ownsDio) _dio.close(force: true);
  }
}
