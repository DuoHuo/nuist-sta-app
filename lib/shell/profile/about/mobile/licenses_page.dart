part of '../licenses_page.dart';

/// 移动端开源许可页。
class LicensesPage extends _LicensesPageInput {
  const LicensesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return const LicensePage(applicationName: kAppName);
  }
}
