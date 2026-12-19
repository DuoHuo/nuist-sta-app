import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:sensors_plus/sensors_plus.dart';

/// 南京一带的磁偏角（度，西偏为负）。罗盘指的是磁北，加上它才是地图上的正北。
const double kCampusMagneticDeclination = -5.6;

/// 设备朝向来源：度数，0 = 正北，顺时针增加，范围 [0, 360)。
abstract interface class HeadingSource {
  Stream<double> watch();
}

/// 由重力 [a] 与地磁 [m]（设备坐标系三轴）算出手机顶部指向的方位角（磁北为 0）。
///
/// 与 Android `SensorManager.getRotationMatrix` + `getOrientation` 相同的算法：
/// 先用 地磁 × 重力 得到「东」，再用 重力 × 东 得到「北」，手机怎么倾斜都成立。
/// 自由落体或磁场过弱时返回 null。
double? azimuthFromSensors(
  double ax,
  double ay,
  double az,
  double mx,
  double my,
  double mz,
) {
  var hx = my * az - mz * ay;
  var hy = mz * ax - mx * az;
  var hz = mx * ay - my * ax;
  final normH = sqrt(hx * hx + hy * hy + hz * hz);
  final normA = sqrt(ax * ax + ay * ay + az * az);
  if (normH < 0.1 || normA < 0.1) return null;
  hx /= normH;
  hy /= normH;
  hz /= normH;
  final gx = ax / normA, gz = az / normA;
  final my2 = gz * hx - gx * hz;
  final degrees = atan2(hy, my2) * 180 / pi;
  return (degrees + 360) % 360;
}

/// 把角度差折到 (-180, 180]，用于平滑与阈值判断。
double headingDelta(double from, double to) {
  final d = (to - from) % 360;
  return d > 180 ? d - 360 : d;
}

/// 手机传感器朝向：重力做低通滤波，方位做角度平滑、死区过滤与限频节流，再按磁偏角校正到正北。
///
/// 每次订阅 [watch] 均拥有独立状态：首帧有效读数立即发射（保障页面重进、前后台切回和
/// 权限恢复后无延迟显示朝向），后续在 [deadbandDegrees] 死区与 [minEmitInterval]
/// 节流之外仅在真实转动时推送；取消订阅时完全释放底层传感器监听。
class DeviceHeading implements HeadingSource {
  const DeviceHeading({
    this.deadbandDegrees = defaultDeadbandDegrees,
    this.minEmitInterval = defaultMinEmitInterval,
    @visibleForTesting this.accelerometerStream,
    @visibleForTesting this.magnetometerStream,
    @visibleForTesting this.now,
  });

  /// 默认角度死区：静止抖动小于 2° 时不向上游推送。
  static const double defaultDeadbandDegrees = 2.0;

  /// 默认最小发射间隔：50ms（最高约 20Hz）。
  static const Duration defaultMinEmitInterval = Duration(milliseconds: 50);

  final double deadbandDegrees;
  final Duration minEmitInterval;

  /// 仅供测试注入的加速度计事件流工厂。
  @visibleForTesting
  final Stream<AccelerometerEvent> Function()? accelerometerStream;

  /// 仅供测试注入的磁力计事件流工厂。
  @visibleForTesting
  final Stream<MagnetometerEvent> Function()? magnetometerStream;

  /// 仅供测试注入的时钟函数。
  @visibleForTesting
  final DateTime Function()? now;

  @override
  Stream<double> watch() {
    late StreamController<double> controller;
    StreamSubscription<AccelerometerEvent>? accel;
    StreamSubscription<MagnetometerEvent>? magnet;
    List<double>? gravity;
    double? smoothed;
    double? lastEmitted;
    DateTime? lastEmittedAt;

    DateTime currentTime() => (now ?? DateTime.now)();

    void onMagnet(MagnetometerEvent e) {
      final g = gravity;
      if (g == null) return;
      final azimuth = azimuthFromSensors(g[0], g[1], g[2], e.x, e.y, e.z);
      if (azimuth == null) return;
      final previous = smoothed;
      // 角度平滑：每次只朝新读数走 20%，压住磁力计的抖动。
      final next = previous == null
          ? azimuth
          : (previous + headingDelta(previous, azimuth) * 0.2 + 360) % 360;
      smoothed = next;
      final corrected = (next + kCampusMagneticDeclination + 360) % 360;
      final now = currentTime();

      // 首帧无条件立即发射，保障重进页面或从后台切回时立刻给出当前朝向。
      if (lastEmitted == null || lastEmittedAt == null) {
        lastEmitted = corrected;
        lastEmittedAt = now;
        controller.add(corrected);
        return;
      }

      if (headingDelta(lastEmitted!, corrected).abs() < deadbandDegrees) {
        return;
      }

      final elapsed = now.difference(lastEmittedAt!);
      // 时钟或时区回拨导致差值为负时放行并重置基线，防止节流卡死。
      if (elapsed >= Duration.zero && elapsed < minEmitInterval) {
        return;
      }

      lastEmitted = corrected;
      lastEmittedAt = now;
      controller.add(corrected);
    }

    controller = StreamController<double>(
      onListen: () {
        final accelSource =
            accelerometerStream?.call() ??
            accelerometerEventStream(samplingPeriod: SensorInterval.uiInterval);
        final magnetSource =
            magnetometerStream?.call() ??
            magnetometerEventStream(samplingPeriod: SensorInterval.uiInterval);
        accel = accelSource.listen((e) {
          final g = gravity;
          // 低通滤波取重力分量，去掉走路时的晃动。
          gravity = g == null
              ? [e.x, e.y, e.z]
              : [
                  g[0] * 0.8 + e.x * 0.2,
                  g[1] * 0.8 + e.y * 0.2,
                  g[2] * 0.8 + e.z * 0.2,
                ];
        }, onError: controller.addError);
        magnet = magnetSource.listen(onMagnet, onError: controller.addError);
      },
      onPause: () {
        accel?.pause();
        magnet?.pause();
      },
      onResume: () {
        accel?.resume();
        magnet?.resume();
      },
      onCancel: () async {
        final a = accel;
        final m = magnet;
        accel = null;
        magnet = null;
        await a?.cancel();
        await m?.cancel();
      },
    );
    return controller.stream;
  }
}
