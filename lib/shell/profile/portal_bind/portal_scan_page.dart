import 'package:flutter/material.dart';
import 'package:flutter_zxing/flutter_zxing.dart';

import '../../../core/auth/passkey_transfer.dart';
import '../../../core/logging/app_log.dart';
import '../../../core/navigation/app_navigation.dart';

/// 扫另一台设备屏幕上的导出二维码，识别到就把文本 `pop` 回导入页。
///
/// 扫码页固定深色，不随主题切换：纯黑底 + 白字是相机取景框的固有设计。
class PortalScanPage extends StatefulWidget {
  const PortalScanPage({super.key});

  @override
  State<PortalScanPage> createState() => _PortalScanPageState();
}

class _PortalScanPageState extends State<PortalScanPage> {
  static final _log = AppLog.logger('shell.profile.portal_scan');

  late final ScannerController _controller = ScannerController(
    formats: const {BarcodeFormat.qrCode},
  );
  String? _lastErrorKey;
  bool _done = false;
  String? _hint;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    if (_done) return;
    final code = capture.barcode;
    final value = code.text;
    if (code.isValid && PasskeyTransfer.looksLikeExport(value)) {
      _done = true;
      AppNavigation.pop(context, value.trim());
      return;
    }
    // 摄像头会连续上报同一个码，提示只在内容变化时刷新，避免 setState 风暴。
    const hint = '不是通行密钥二维码';
    if (_hint != hint) setState(() => _hint = hint);
  }

  void _logCameraError(ScannerException error) {
    final key = '${error.runtimeType}:${error.message}';
    if (_lastErrorKey == key) return;
    _lastErrorKey = key;
    _log.warning(
      'camera.failed',
      error: error,
      fields: {
        'stage': 'passkey.import.scan',
        'details': {'camera_error': error.runtimeType.toString()},
      },
    );
  }

  String _errorText(ScannerException error) {
    if (error is CameraPermissionException) {
      return '没有相机权限，请到系统设置里允许 NUIST++ 使用相机';
    }
    if (error.message.isNotEmpty) {
      return '相机启动失败：${error.message}';
    }
    return '相机启动失败';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        title: const Text('扫描二维码'),
        backgroundColor: Colors.black,
        foregroundColor: Colors.white,
      ),
      body: Stack(
        fit: StackFit.expand,
        children: [
          BarcodeScanner(
            controller: _controller,
            onDetect: _onDetect,
            overlayBuilder: (_, _) => const SizedBox.shrink(),
            errorBuilder: (_, error) {
              _logCameraError(error);
              return Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    _errorText(error),
                    textAlign: TextAlign.center,
                    style: const TextStyle(color: Colors.white70, height: 1.5),
                  ),
                ),
              );
            },
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 48,
            child: Text(
              _hint ?? '对准另一台设备上的二维码',
              textAlign: TextAlign.center,
              style: const TextStyle(color: Colors.white70, fontSize: 14),
            ),
          ),
        ],
      ),
    );
  }
}
