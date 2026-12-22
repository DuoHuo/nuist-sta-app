import 'package:flutter/material.dart';

import '../../core/app_manifest.dart';
import 'library_page.dart';

/// 图书馆小程序的首页入口。
const libraryManifest = AppManifest(
  windowsTile: (
    order: 20,
    icon: Icons.menu_book_outlined,
    color: Color(0xff11bcb2),
  ),
  id: 'library',
  label: '图书馆',
  color: Color(0xFF26776D),
  icon: Icons.local_library_outlined,
  entry: _entry,
  windowsBuilder: _windowsEntry,
);

Widget _entry(BuildContext context) => const LibraryPage();

Widget _windowsEntry(BuildContext context) => const WindowsLibraryPage();
