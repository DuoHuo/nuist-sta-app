part of '../licenses_page.dart';

/// Windows 开源许可页。
class WindowsLicensesPage extends _LicensesPageInput {
  const WindowsLicensesPage({super.key});

  @override
  Widget build(BuildContext context) {
    return WindowsDetail.reading(
      context,
      const LicensePage(applicationName: kAppName),
    );
  }
}
