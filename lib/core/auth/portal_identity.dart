import 'passkey_store.dart';

/// 门户身份只公开业务所需的绑定状态和学号，凭据留在认证层。
abstract final class PortalIdentity {
  /// 同一次读取获取绑定状态和学号，复用安全存储的内存缓存与在途读取。
  static Future<({bool bound, String? studentId})> read() async {
    final bundle = await PasskeyStore.read();
    return (bound: bundle != null, studentId: bundle?.studentId);
  }

  /// 只判断是否已绑定时无需解码学号。
  static Future<bool> isBound() async => await PasskeyStore.read() != null;

  /// 获取当前绑定账号的学号。
  static Future<String?> studentId() async => (await read()).studentId;
}
