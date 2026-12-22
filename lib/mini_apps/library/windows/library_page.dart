part of '../library_page.dart';

/// Windows 首页「图书馆」入口，馆藏可直接查询，借阅走统一门户。
class WindowsLibraryPage extends _LibraryPageInput {
  const WindowsLibraryPage({super.key, super.api});

  @override
  State<WindowsLibraryPage> createState() => _WindowsLibraryPageViewState();
}

class _WindowsLibraryPageViewState
    extends _LibraryPageState<WindowsLibraryPage> {
  @override
  Widget _bookPage(String id) =>
      WindowsLibraryDetailPage(api: _controller.api, bookId: id);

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
        builder: (context, child) => WindowsDetail.split(
          context,
          sidebar: WindowsDetail.summary(
            context,
            '我的借阅',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  !_loansOpened
                      ? '打开借阅页查看应还日期'
                      : _controller.loansNeedBinding
                      ? '请先绑定统一门户'
                      : _controller.loans.loading
                      ? '正在加载借阅信息…'
                      : _controller.loans.error != null
                      ? '暂时无法获取借阅信息'
                      : '当前借阅 ${_controller.loans.total} 册',
                ),
                const SizedBox(height: 8),
                TextButton.icon(
                  onPressed: () => _tabs.animateTo(1),
                  icon: const Icon(Icons.menu_book_outlined),
                  label: const Text('查看借阅'),
                ),
              ],
            ),
          ),
          body: TabBarView(
            controller: _tabs,
            children: [_buildCatalogue(context), _buildLoans(context)],
          ),
        ),
      ),
    ),
  );
}
