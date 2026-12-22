import 'package:flutter/material.dart';

/// 一个「小程序」在注册表里的描述。
///
/// 壳按注册信息展示宫格与卡片；有入口的模块统一走 `/apps/[id]`。
/// 普通构造要求 [entry] 与 [url] 恰好二选一：
///
/// - 原生小程序：在 `lib/mini_apps/<name>/` 下写 Flutter 页面，
///   模块里导出一个 [AppManifest] 常量并在注册表登记；
/// - H5 小程序：只登记 [url]，由通用 WebView 承载页打开，
///   适合不会 Flutter 的社团用任意 Web 技术栈交付。
///
/// 没有全屏入口、只提供学习卡片的模块使用 [AppManifest.cardOnly]。
class AppManifest {
  /// 声明带原生或 H5 入口的小程序。
  const AppManifest({
    required this.id,
    required this.label,
    required Color this.color,
    this.glyph,
    this.icon,
    this.iconWidget,
    this.entry,
    this.windowsBuilder,
    this.url,
    this.desktopUrl,
    this.requiresPortal = false,
    this.useCampusVpn = false,
    this.showAppBar = true,
    this.backNavigatesWebHistory = true,
    this.entryNotice,
    this.homeCard,
    this.homeCardContribution,
    this.onHomeRefresh,
    this.showInHomeGrid = true,
    this.windowsTile,
    this.studyCard,
    this.onPortalBindingChanged,
  }) : assert(
         (entry == null) != (url == null),
         '$id 必须且只能提供 entry（原生）或 url（H5）之一',
       ),
       assert(windowsBuilder == null || entry != null, "Windows 原生入口需要提供通用入口"),
       assert(
         desktopUrl == null || url != null,
         '$id 的 desktopUrl 只对 H5 小程序有意义',
       ),
       assert(
         !requiresPortal || url != null,
         '$id 的 requiresPortal 只对 H5 小程序有意义；原生小程序请直接用 PortalSession',
       ),
       assert(
         !useCampusVpn || url != null,
         '$id 的 useCampusVpn 只对 H5 小程序有意义；原生小程序请直接用 CampusTransport',
       ),
       assert(
         showAppBar || url != null,
         '$id 的 showAppBar 只对 H5 小程序有意义；原生小程序自己决定页面结构',
       ),
       assert(
         backNavigatesWebHistory || url != null,
         '$id 的 backNavigatesWebHistory 只对 H5 小程序有意义；原生小程序自己处理返回',
       );

  /// 声明只有学习卡片的模块，不提供全屏入口或首页宫格图标。
  const AppManifest.cardOnly({
    required this.id,
    required this.label,
    required StudyCardContribution this.studyCard,
    this.onPortalBindingChanged,
  }) : windowsTile = null,
       color = null,
       glyph = null,
       icon = null,
       iconWidget = null,
       entry = null,
       windowsBuilder = null,
       url = null,
       desktopUrl = null,
       requiresPortal = false,
       useCampusVpn = false,
       showAppBar = true,
       backNavigatesWebHistory = true,
       entryNotice = null,
       homeCard = null,
       homeCardContribution = null,
       onHomeRefresh = null,
       showInHomeGrid = false;

  /// 全注册表唯一的标识；有入口时对应 `/apps/$id`。
  final String id;

  /// 模块名称；有宫格或全屏入口时也是对应的显示名称。
  final String label;

  /// 宫格图标底色；仅卡片模块没有宫格配色。
  final Color? color;

  /// 图标底色上的单字，如「图」。
  ///
  /// 没有 [iconWidget] 时才会用到，仍优先于 [icon]。
  final String? glyph;

  /// 备选：Material 图标。优先级最低。
  final IconData? icon;

  /// 可选：自定义图形图标，优先级最高（如按设计稿 SVG 绘制的图案）。
  ///
  /// 壳把它放进色块内 **24×24** 的方框里居中，图形自己负责填满这个方框；
  /// 图案应当自带颜色，壳不做着色。用了它就把 [glyph] 清空，避免双显。
  final WidgetBuilder? iconWidget;

  /// 原生小程序的入口页面。
  final WidgetBuilder? entry;

  /// 原生小程序的 Windows 页面。未适配的第三方模块仍可使用通用入口。
  final WidgetBuilder? windowsBuilder;

  /// 路由只在进入页面时选择视图；改变窗口宽度不切换平台。
  WidgetBuilder? pageBuilder({required bool windows}) =>
      windows ? windowsBuilder ?? entry : entry;

  /// H5 小程序的地址。
  final String? url;

  /// 可选：H5 小程序在桌面端使用的官方入口地址；未提供时回退到 [url]。
  ///
  /// 所有 WebView 均按原样提供，禁止注入 CSS 或脚本改写第三方网页外观；
  /// 若目标站点同时提供桌面端页面地址，通过该字段声明。
  final String? desktopUrl;

  /// H5 小程序是否需要统一门户登录态。
  ///
  /// 为 true 时，承载页会先确保门户已登录、把会话 Cookie 灌进 WebView，再加载
  /// 页面，于是 H5 打开即是登录状态，不用自己再登一次。未绑定门户时会提示用户
  /// 先去「我的 → 绑定统一门户」。
  ///
  /// 原生小程序不需要这个开关，直接用 `PortalSession.instance` 取会话即可。
  final bool requiresPortal;

  /// H5 小程序的网页是否经内置校园 VPN 访问网络，默认否。
  ///
  /// 为 true 时，承载页会先建立校园 VPN 隧道、把 WebView 代理指向本机 SOCKS5
  /// 入口，再加载页面；页面内的全部请求（含第三方资源）都经隧道发出。VPN 不可用时
  /// 显示错误页和「重试」。Android WebView 的代理对整个进程生效，以最后打开的
  /// WebView 页面为准，见 `core/network/campus_web_vpn.dart`。
  final bool useCampusVpn;

  /// H5 承载页是否显示顶栏，默认显示。
  ///
  /// 为 false 时页面不显示标题栏，网页从状态栏下方开始铺满，只靠系统返回
  /// 退出，返回方式由 [backNavigatesWebHistory] 决定。
  final bool showAppBar;

  /// H5 承载页的系统返回是否先回退网页历史，默认是。
  ///
  /// 为 true 时网页有历史记录就先后退，没有时才退出小程序；为 false 时
  /// 返回直接退出小程序，不经过网页历史。
  final bool backNavigatesWebHistory;

  /// 可选：从首页宫格进入前弹出的确认提示，默认不弹。
  ///
  /// 默认每次点击宫格都会弹出，也可由 [EntryNotice.shouldShow] 决定。
  /// 点「继续」才进入，点「取消」或关闭弹窗则留在首页。
  /// 适合「只能查看本学期」「初始密码是什么」这类进入前就该知道的说明。
  final EntryNotice? entryNotice;

  /// 可选：在首页宫格上方额外展示的信息卡片（如电费余额）。
  ///
  /// 壳只负责把它摆出来，卡片内部的数据与跳转由小程序自己处理，壳不感知。
  final WidgetBuilder? homeCard;

  /// 可选：支持尺寸切换、排序与显隐配置的首页卡片声明。
  final HomeCardContribution? homeCardContribution;

  /// 可选：首页下拉刷新时调用，用来刷新 [homeCard] 的数据。
  ///
  /// 壳并发执行各模块回调，等待全部完成后统一展示结果。模块只上报结果。
  final Future<void> Function()? onHomeRefresh;

  /// 是否在首页宫格展示入口；不影响首页卡片或全屏路由。
  final bool showInHomeGrid;

  /// 桌面服务宫格的默认位置及线性图标；手动排序后仅使用图标和配色。
  final ({int order, IconData icon, Color color})? windowsTile;

  /// 可选：学习页常驻卡片及其排序、刷新行为。
  final StudyCardContribution? studyCard;

  /// 可选：本机门户绑定变化后的处理，优先于卡片的默认刷新。
  ///
  /// `bound` 为 true 表示注册、重新绑定或导入凭据成功，为 false 表示解绑；
  /// 普通会话续期不会触发。未提供时，注册表会刷新已有的首页卡片与学习卡片，
  /// 由各模块重新检查绑定状态；需要清理缓存等特殊处理时提供此回调。
  final Future<void> Function(bool bound)? onPortalBindingChanged;

  /// 是否提供首页信息卡片（兼容旧版 [homeCard] 与新版 [homeCardContribution]）。
  bool get hasHomeCard => homeCardContribution != null || homeCard != null;

  /// 统一的首页卡片声明；仅声明旧版 [homeCard] 时包装为默认整行卡片。
  HomeCardContribution? get effectiveHomeCard {
    if (homeCardContribution case final contribution?) return contribution;
    final legacy = homeCard;
    if (legacy == null) return null;
    return HomeCardContribution(
      builder: (context, _) => legacy(context),
      onRefresh: onHomeRefresh,
    );
  }

  /// 是否提供可通过 `/apps/$id` 访问的全屏入口。
  bool get hasEntry => entry != null || url != null;

  /// 是否为 H5 形态。
  bool get isWeb => url != null;

  /// 按当前平台返回 H5 入口地址；桌面端未单独配置 [desktopUrl] 时回退 [url]。
  String? resolveUrl({required bool desktop}) =>
      desktop ? (desktopUrl ?? url) : url;
}

/// 进入小程序前的确认提示，见 [AppManifest.entryNotice]。
class EntryNotice {
  /// [message] 可用空行分段。
  const EntryNotice({
    required this.title,
    required this.message,
    this.shouldShow,
  });

  /// 提示标题。
  final String title;

  /// 提示正文。
  final String message;

  /// 可选：进入前判断是否需要提示；未提供时每次显示。
  final Future<bool> Function()? shouldShow;
}

/// 学习页卡片的声明式语义分组，用于桌面端合理编排而不硬编码小程序 ID。
enum StudyCardGroup {
  /// 顶部档案/身份卡片（如学生信息）。
  header,

  /// 学业概览紧凑组合卡片（如学业进度、成绩、双创学分、劳动积分）。
  academicSummary,

  /// 标准独立卡片。
  standard,
}

/// 小程序贡献的学习卡片，展示与刷新始终使用同一份注册配置。
class StudyCardContribution {
  /// [order] 越小越靠前；相同时按模块 id 排序。
  const StudyCardContribution({
    required this.builder,
    required this.order,
    this.windowsBuilder,
    this.group = StudyCardGroup.standard,
    this.onRefresh,
  });

  /// 构建卡片；数据启动、状态展示和点击行为由卡片自身负责。
  final WidgetBuilder builder;

  /// Windows 专属视图，未提供时沿用通用卡片。
  final WidgetBuilder? windowsBuilder;

  /// 学习页展示顺序，独立于首页宫格顺序。
  final int order;

  /// 卡片语义分组，决定桌面端的视觉归组方式。
  final StudyCardGroup group;

  /// 可选的下拉刷新操作。
  ///
  /// 壳并发调用所有回调并等待完成，汇总结果后统一展示一次提示。
  /// 静态卡片可以不提供刷新操作。
  final Future<void> Function()? onRefresh;
}

/// 首页信息卡片的尺寸档位。
enum HomeCardSize {
  /// 50% 半宽正方形卡片：两张可并排为一行；单独一行时仍保持 1:1 半宽并留出另一侧空位。
  compact,

  /// 100% 整行卡片：独占一整行宽度。
  full,
}

/// Windows 未整理首页时的卡片分区。
enum WindowsCardPosition { agenda, normal, sidebar }

/// 小程序贡献的首页卡片，统一声明尺寸能力、默认顺序、显隐与刷新行为。
class HomeCardContribution {
  const HomeCardContribution({
    required this.builder,
    this.windowsBuilder,
    this.windowsPosition = WindowsCardPosition.normal,
    this.windowsQuarter = false,
    this.supportedSizes = const {HomeCardSize.full},
    this.defaultSize = HomeCardSize.full,
    this.defaultOrder = 100,
    this.defaultVisible = true,
    this.onRefresh,
  });

  /// 构建指定尺寸的首页卡片。
  final Widget Function(BuildContext context, HomeCardSize size) builder;

  /// Windows 卡片和通用卡片共享尺寸、显隐与刷新配置。
  final Widget Function(BuildContext, HomeCardSize)? windowsBuilder;

  /// 仅影响默认桌面布局，用户保存的顺序优先。
  final WindowsCardPosition windowsPosition;

  /// 卡片内容能在窄列中自然换行时允许四分之一宽度。
  final bool windowsQuarter;

  /// 该卡片支持的尺寸集合。
  final Set<HomeCardSize> supportedSizes;

  /// 默认尺寸。
  final HomeCardSize defaultSize;

  /// 默认排序权重，越小越靠前；相同时保持注册顺序。
  final int defaultOrder;

  /// 默认是否在首页显示。
  final bool defaultVisible;

  /// 可选的首页下拉刷新回调。
  final Future<void> Function()? onRefresh;

  /// 将请求尺寸收敛到 [supportedSizes] 允许的范围内。
  HomeCardSize resolveSize(HomeCardSize requested) =>
      supportedSizes.contains(requested) ? requested : defaultSize;
}
