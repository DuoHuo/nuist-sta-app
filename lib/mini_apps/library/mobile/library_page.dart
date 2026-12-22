part of '../library_page.dart';

/// 首页「图书馆」入口，馆藏可直接查询，借阅走统一门户。
class LibraryPage extends _LibraryPageInput {
  const LibraryPage({super.key, super.api});

  @override
  State<LibraryPage> createState() => _LibraryPageViewState();
}

class _LibraryPageViewState extends _LibraryPageState<LibraryPage> {
  @override
  Widget _bookPage(String id) =>
      LibraryDetailPage(api: _controller.api, bookId: id);

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('图书馆'),
      bottom: TabBar(
        controller: _tabs,
        onTap: (_) => FocusScope.of(context).unfocus(),
        tabs: const [
          Tab(text: '馆藏查询'),
          Tab(text: '我的借阅'),
        ],
      ),
    ),
    backgroundColor: AppPalette.of(context).pageBg,
    body: SafeArea(
      top: false,
      // 内容画到导航栏下方，列表末尾留白里补上导航栏高度。
      bottom: false,
      child: ListenableBuilder(
        listenable: _controller,
        builder: (context, child) => TabBarView(
          controller: _tabs,
          children: [_buildCatalogue(context), _buildLoans(context)],
        ),
      ),
    ),
  );
}
