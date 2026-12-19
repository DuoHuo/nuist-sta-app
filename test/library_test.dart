import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nuist_sta_app/core/auth/campus_transport.dart';
import 'package:nuist_sta_app/core/auth/portal_cookie_manager.dart';
import 'package:nuist_sta_app/core/config/campus_config.dart';
import 'package:nuist_sta_app/core/logging/http_diagnostics.dart';
import 'package:nuist_sta_app/core/network/shared_http_pool.dart';
import 'package:nuist_sta_app/core/network/vpn_http_adapter.dart';
import 'package:nuist_sta_app/core/logging/app_log.dart';
import 'package:nuist_sta_app/core/theme.dart';
import 'package:nuist_sta_app/mini_apps/library/library_api.dart';
import 'package:nuist_sta_app/mini_apps/library/library_book_cover.dart';
import 'package:nuist_sta_app/mini_apps/library/library_book_info_card.dart';
import 'package:nuist_sta_app/mini_apps/library/library_models.dart';
import 'package:nuist_sta_app/mini_apps/library/library_page.dart';

class _CatalogueAdapter implements HttpClientAdapter {
  final requests = <RequestOptions>[];

  @override
  Future<ResponseBody> fetch(options, requestStream, cancelFuture) async {
    requests.add(options);
    await requestStream?.drain<void>();
    return ResponseBody.fromString(
      responseJson(options.uri.path),
      200,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
  }

  static String responseJson(String path) {
    final data = switch (path) {
      '/meta-local/opac/search/' => {
        'total': 2,
        'dataList': [
          {
            'bibId': 'mock-book',
            'title': '测试馆藏',
            'publisher': '测试出版社',
            'callno': ['P4/24'],
            'itemCount': 2,
            'circCount': 1,
          },
        ],
      },
      '/meta-local/opac/bibs/mock-book/holdings' => {
        'holdings': jsonEncode([
          {
            'library': '测试总馆',
            'locationName': '三楼北',
            'status': '可借',
            'callNo': 'P4/24',
          },
          {
            'library': '测试总馆',
            'locationName': '二楼南',
            'status': '借出',
            'callNo': 'P4/24',
            'shelfMark': 'A12',
          },
        ]),
      },
      '/meta-local/opac/bibs/mock-book/infos' => {
        'map': {
          'baseInfo': {
            'map': {
              'isbn': '978-7-03-022595-5',
              'title': '测试馆藏',
              'author': '甲作者, 乙作者, 丙作者编著',
            },
          },
          'detailInfo': {
            'map': {
              '出版发行项': "北京:<a style='color:#006fcc' href='{meta}/#/search?query=publisher'>测试出版社</a>,2021",
              '题名/责任者': '测试馆藏/甲作者, 乙作者, 丙作者编著',
              '个人责任者': '<a href="/author">甲作者</a> 乙作者 丙作者 编著 编著 编著',
              'ISBN及定价': '978-7-03-022595-5/CNY89.00',
              '中图法分类号': 'TP301.6',
              '载体形态项': 'xii, 318页:图，表; 26cm',
              '学科主题': ['<a href="/subject">程序设计</a>', '算法&nbsp;基础'],
              '并列正题名': 'Sample title',
              '其他题名': '隐藏的其他题名',
              '提要文摘附注': '第一&#x7AE0;<br>第二章',
              '版本说明': '三人编著，测试版',
            },
          },
        },
      },
      '/meta-local/opac/search/extend3' => {
        'mock-book': [
          {'imageUrl': 'https://example.invalid/other.jpg'},
          {'imageUrl': '//img3m2.ddimg.cn/missing.jpg'},
          {'imageUrl': '//img.hwlsp.cn/available.jpg'},
        ],
      },
      _ => throw StateError('意外的馆藏请求'),
    };
    return jsonEncode({'code': 0, 'data': data});
  }

  @override
  void close({bool force = false}) {}
}

class _LibraryApi extends LibraryApi {
  _LibraryApi({super.catalogue, super.coverImages, this.loanPage});

  final Future<LibraryResultPage<LibraryLoan>>? loanPage;

  @override
  Future<bool> hasPortalBinding() async => loanPage != null;

  @override
  Future<LibraryResultPage<LibraryLoan>> fetchLoans(
    int page, {
    CancelToken? cancelToken,
  }) => loanPage ?? super.fetchLoans(page, cancelToken: cancelToken);
}

final _fakeCover = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mNgYAAAAAMAAWgmWQ0AAAAASUVORK5CYII=',
);

void _mockImages(Dio dio, List<RequestOptions> requests) {
  dio.interceptors.add(
    InterceptorsWrapper(
      onRequest: (options, handler) {
        requests.add(options);
        if (options.path.endsWith('missing.jpg')) {
          handler.reject(
            DioException.badResponse(
              statusCode: 404,
              requestOptions: options,
              response: Response<void>(
                requestOptions: options,
                statusCode: 404,
              ),
            ),
          );
          return;
        }
        handler.resolve(
          Response<ResponseBody>(
            requestOptions: options,
            statusCode: 200,
            data: ResponseBody.fromBytes(_fakeCover, 200),
            headers: Headers.fromMap({
              Headers.contentTypeHeader: ['image/png'],
            }),
          ),
        );
      },
    ),
  );
}

void main() {
  late Dio dio;
  late Dio images;
  late _CatalogueAdapter adapter;
  setUp(() {
    adapter = _CatalogueAdapter();
    dio = Dio()..httpClientAdapter = adapter;
    images = Dio();
  });
  tearDown(() {
    AppLog.recordListenerForTesting = null;
    dio.close(force: true);
    images.close(force: true);
  });

  test('公开检索传递字段和页码，日志遮蔽检索词', () async {
    final records = <Map<String, Object?>>[];
    AppLog.recordListenerForTesting = records.add;
    final result = await LibraryApi(catalogue: dio)
        .search('私人检索测试词', LibrarySearchField.isbn, 2);
    final request = adapter.requests.single;
    expect(request.uri.host, CampusHosts.library);
    expect(request.method, 'POST');
    expect(request.headers.containsKey('cookie'), isFalse);
    expect(request.data['page'], 2);
    expect(request.data['queryFieldList'], [
      {
        'logic': 0,
        'field': 'isbns',
        'values': ['私人检索测试词'],
        'operator': '=',
      },
    ]);
    expect(result.items.single.availableCount, 1);
    final diagnostics = jsonEncode(records);
    expect(diagnostics, contains('REDACTED_PERSONAL'));
    expect(diagnostics, contains('测试馆藏'));
    expect(diagnostics, isNot(contains('私人检索测试词')));
  });

  test('借阅接口报错或缺失列表时不会展示为无借阅', () {
    expect(
      () => libraryResponseData({'code': 410, 'data': {}}),
      throwsFormatException,
    );
    expect(
      () => libraryResultPage({'total': 0}, 'items', LibraryLoan.fromJson),
      throwsFormatException,
    );
    final empty = libraryResultPage(
      {'total': 0, 'items': []},
      'items',
      LibraryLoan.fromJson,
    );
    expect(empty.items, isEmpty);
  });

  test('从编目字段提取纯文本，并按 ISBN 查询安全的可用封面', () async {
    final imageRequests = <RequestOptions>[];
    _mockImages(images, imageRequests);
    final api = LibraryApi(catalogue: dio, coverImages: images);
    final token = CancelToken();
    final book = await api.fetchBookInfo('mock-book', token);
    expect(book.fields['出版发行项'], '北京:测试出版社,2021');
    expect(book.fields['学科主题'], '程序设计、算法 基础');
    expect(book.fields['提要文摘附注'], '第一章\n第二章');
    expect(book.author, '甲作者, 乙作者, 丙作者');
    expect(book.fields.values, everyElement(isNot(contains('编著'))));
    expect(book.price, '¥ 89.00');
    expect(book.pageCount, '318页');
    final cover = await api.fetchCover('mock-book', book.isbns, token);
    expect(adapter.requests.last.uri.queryParameters, {'coversOnly': 'true'});
    expect(adapter.requests.last.data, {
      'isbns': ['978-7-03-022595-5'],
      'bibIds': ['mock-book'],
    });
    expect(imageRequests.map((request) => request.uri.host), [
      'img3m2.ddimg.cn',
      'img.hwlsp.cn',
    ]);
    for (final request in imageRequests) {
      expect(request.uri.scheme, 'https');
      expect(request.followRedirects, isFalse);
      expect(request.headers['Cookie'], isNull);
    }
    expect(cover, _fakeCover);
  });

  test('页数只取明确的页码标注，略过没有页数的载体描述', () {
    for (final (fields, expected) in [
      ({'载体形态项': '1册:彩色插图; 26cm'}, null),
      ({'载体形态项': '12页图版'}, null),
      ({'载体形态项': 'xii, 380 p. : ill. ; 24 cm'}, '380页'),
      ({'载体形态': '１０４５ 頁'}, '1045页'),
      ({'载体形态项': '1册', '页数': '230'}, '230页'),
    ]) {
      final book = LibraryBookInfo.fromJson({
        'map': {
          'detailInfo': {'map': fields},
        },
      });
      expect(book.pageCount, expected);
    }
  });

  test('校方返回空封面时不请求图片', () async {
    final imageRequests = <RequestOptions>[];
    _mockImages(images, imageRequests);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) => handler.resolve(
          Response<String>(
            requestOptions: options,
            statusCode: 200,
            data: '{"code":0,"data":null}',
          ),
        ),
      ),
    );
    final cover = await LibraryApi(
      catalogue: dio,
      coverImages: images,
    ).fetchCover('mock-book', ['978-7-03-022595-5'], CancelToken());
    expect(cover, isNull);
    expect(imageRequests, isEmpty);
  });

  test('方形封面只裁对称的左右白边，保留完整上下边缘', () {
    const side = 100;
    final pixels = ByteData(side * side * 4);
    void fill({required bool fullHeight, int rightMargin = 20}) {
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          final inside =
              x >= 20 &&
              x < side - rightMargin &&
              (fullHeight || (y >= 10 && y < 90));
          pixels.setUint32(
            (y * side + x) * 4,
            inside ? 0x203040ff : 0xffffffff,
          );
        }
      }
    }

    fill(fullHeight: true);
    expect(
      paddedCoverSourceRect(pixels, side),
      const Rect.fromLTRB(18, 0, 82, 100),
    );
    fill(fullHeight: false);
    expect(paddedCoverSourceRect(pixels, side), isNull);
    fill(fullHeight: true, rightMargin: 5);
    expect(paddedCoverSourceRect(pixels, side), isNull);
  });

  test('封面裁剪缓存按字节内容指纹隔离，换图立即失效并支持负缓存、并发去重与 LRU 淘汰', () async {
    final cache = LibraryCoverCropCache(maxEntries: 2);
    final coverV1 = Uint8List.fromList(List<int>.generate(64, (i) => i));
    final coverV1Copy = Uint8List.fromList(List<int>.generate(64, (i) => i));
    // 模拟同一 ISBN 封面换图：仅改动 1 个字节。
    final coverV2 = Uint8List.fromList(List<int>.generate(64, (i) => i))
      ..[63] = 255;
    final coverNoCrop = Uint8List.fromList(List<int>.filled(64, 7));

    expect(
      coverContentFingerprint(coverV1),
      coverContentFingerprint(coverV1Copy),
    );
    expect(
      coverContentFingerprint(coverV1),
      isNot(coverContentFingerprint(coverV2)),
    );

    var probeCalls = 0;
    const rectV1 = Rect.fromLTRB(46, 0, 434, 480);
    const rectV2 = Rect.fromLTRB(60, 0, 420, 480);

    // 1) 同内容不同字节数组命中缓存，probe 仅调用 1 次。
    final first = await cache.resolve(
      bytes: coverV1,
      width: 480,
      height: 480,
      probe: () async {
        probeCalls++;
        return (cacheable: true, sourceRect: rectV1);
      },
    );
    final second = await cache.resolve(
      bytes: coverV1Copy,
      width: 480,
      height: 480,
      probe: () async {
        probeCalls++;
        return (cacheable: true, sourceRect: rectV2);
      },
    );
    expect(first, rectV1);
    expect(second, rectV1);
    expect(probeCalls, 1);

    // 2) 换图后指纹变化立即重新探测，绝不误复用旧图裁剪结果。
    final updated = await cache.resolve(
      bytes: coverV2,
      width: 480,
      height: 480,
      probe: () async {
        probeCalls++;
        return (cacheable: true, sourceRect: rectV2);
      },
    );
    expect(updated, rectV2);
    expect(probeCalls, 2);

    // 3) 刷新 coverV1 活跃度后写入第 3 项（负缓存 null），LRU 淘汰最久未用的 coverV2。
    await cache.resolve(
      bytes: coverV1,
      width: 480,
      height: 480,
      probe: () async {
        probeCalls++;
        return (cacheable: true, sourceRect: rectV1);
      },
    );
    expect(probeCalls, 2);

    final noCrop1 = await cache.resolve(
      bytes: coverNoCrop,
      width: 480,
      height: 480,
      probe: () async {
        probeCalls++;
        return (cacheable: true, sourceRect: null);
      },
    );
    final noCrop2 = await cache.resolve(
      bytes: coverNoCrop,
      width: 480,
      height: 480,
      probe: () async {
        probeCalls++;
        return (cacheable: true, sourceRect: rectV1);
      },
    );
    expect(noCrop1, isNull);
    expect(noCrop2, isNull);
    expect(cache.length, 2);
    expect(probeCalls, 3);

    // coverV2 已被淘汰，再次请求会触发重新探测；同时验证并发去重与不可缓存失败不污染缓存。
    final gate = Completer<CoverCropProbeResult>();
    var concurrentProbes = 0;
    final pendingA = cache.resolve(
      bytes: coverV2,
      width: 480,
      height: 480,
      probe: () {
        concurrentProbes++;
        return gate.future;
      },
    );
    final pendingB = cache.resolve(
      bytes: coverV2,
      width: 480,
      height: 480,
      probe: () {
        concurrentProbes++;
        return gate.future;
      },
    );
    gate.complete((cacheable: false, sourceRect: null));
    expect(await Future.wait([pendingA, pendingB]), [null, null]);
    expect(concurrentProbes, 1);

    // cacheable: false 不应写入缓存，下次会重试探测。
    final retried = await cache.resolve(
      bytes: coverV2,
      width: 480,
      height: 480,
      probe: () async {
        concurrentProbes++;
        return (cacheable: true, sourceRect: rectV2);
      },
    );
    expect(retried, rectV2);
    expect(concurrentProbes, 2);
  });

  test('封面裁剪缓存同步抛异常后同 key 可恢复，且 clear 并发竞态不污染新代次或误删新任务', () async {
    final cache = LibraryCoverCropCache(maxEntries: 4);
    final coverA = Uint8List.fromList(List<int>.generate(48, (i) => i + 1));
    final coverB = Uint8List.fromList(List<int>.generate(48, (i) => i + 10));
    const rectA = Rect.fromLTRB(40, 0, 440, 480);
    const rectOld = Rect.fromLTRB(50, 0, 430, 480);
    const rectNew = Rect.fromLTRB(64, 0, 416, 480);

    // 1) probe 同步抛异常后，不得永久滞留在 _inFlight 中，同 key 后续应可重新成功解析。
    await expectLater(
      cache.resolve(
        bytes: coverA,
        width: 480,
        height: 480,
        probe: () => throw StateError('sync probe failure'),
      ),
      throwsStateError,
    );
    expect(cache.length, 0);

    var recoveryCalls = 0;
    final recovered = await cache.resolve(
      bytes: coverA,
      width: 480,
      height: 480,
      probe: () async {
        recoveryCalls++;
        return (cacheable: true, sourceRect: rectA);
      },
    );
    expect(recovered, rectA);
    expect(recoveryCalls, 1);
    expect(cache.length, 1);

    // 2) 在途探测遇到 clear() 后完成：不得把旧代次结果写回已清空缓存。
    final staleGate = Completer<CoverCropProbeResult>();
    final staleTask = cache.resolve(
      bytes: coverB,
      width: 480,
      height: 480,
      probe: () => staleGate.future,
    );
    cache.clear();
    staleGate.complete((cacheable: true, sourceRect: rectOld));
    expect(await staleTask, rectOld);
    expect(cache.length, 0);

    // 3) clear() 后同 key 启动新任务，旧任务先完成不得误删新任务的 _inFlight 也不得覆写缓存。
    final oldGate = Completer<CoverCropProbeResult>();
    final newGate = Completer<CoverCropProbeResult>();
    final oldTask = cache.resolve(
      bytes: coverB,
      width: 480,
      height: 480,
      probe: () => oldGate.future,
    );
    cache.clear();

    var newProbeCalls = 0;
    final newTask1 = cache.resolve(
      bytes: coverB,
      width: 480,
      height: 480,
      probe: () {
        newProbeCalls++;
        return newGate.future;
      },
    );

    oldGate.complete((cacheable: true, sourceRect: rectOld));
    expect(await oldTask, rectOld);
    expect(cache.length, 0);

    // 新任务仍在 _inFlight 中，再次请求同 key 必须复用新任务而非重复触发 probe。
    final newTask2 = cache.resolve(
      bytes: coverB,
      width: 480,
      height: 480,
      probe: () {
        newProbeCalls++;
        return Future.value((cacheable: true, sourceRect: rectOld));
      },
    );
    expect(newProbeCalls, 1);

    newGate.complete((cacheable: true, sourceRect: rectNew));
    expect(await Future.wait([newTask1, newTask2]), [rectNew, rectNew]);
    expect(cache.length, 1);

    // 最终缓存保留新代次结果。
    final cached = await cache.resolve(
      bytes: coverB,
      width: 480,
      height: 480,
      probe: () {
        newProbeCalls++;
        return Future.value((cacheable: true, sourceRect: rectOld));
      },
    );
    expect(cached, rectNew);
    expect(newProbeCalls, 1);
  });

  test('优化版白边裁剪算法在所有边界场景下与原逐像素算法完全一致', () {
    // 参考原算法实现，用于逐像素核验优化版早退逻辑零精度偏差。
    Rect? referencePaddedCoverSourceRect(ByteData pixels, int side) {
      bool isBlank(int x, int y) {
        final index = (y * side + x) * 4;
        return pixels.getUint8(index + 3) < 8 ||
            (pixels.getUint8(index) >= 248 &&
                pixels.getUint8(index + 1) >= 248 &&
                pixels.getUint8(index + 2) >= 248);
      }

      int blankColumns({required bool fromLeft}) {
        for (var inset = 0; inset < side ~/ 4; inset++) {
          final x = fromLeft ? inset : side - inset - 1;
          for (var y = 0; y < side; y++) {
            if (!isBlank(x, y)) return inset;
          }
        }
        return side ~/ 4;
      }

      final left = blankColumns(fromLeft: true);
      final right = blankColumns(fromLeft: false);
      if (left < side / 10 ||
          right < side / 10 ||
          (left - right).abs() > side / 20) {
        return null;
      }

      bool hasArtworkAtEdge(int y) {
        var content = 0;
        for (var x = left; x < side - right; x++) {
          if (!isBlank(x, y)) content++;
        }
        return content >= (side - left - right) / 2;
      }

      if (!hasArtworkAtEdge(0) || !hasArtworkAtEdge(side - 1)) return null;
      return Rect.fromLTRB(
        (left - 2).toDouble(),
        0,
        (side - right + 2).toDouble(),
        side.toDouble(),
      );
    }

    ByteData buildSquare(int side, int Function(int x, int y) rgbaAt) {
      final pixels = ByteData(side * side * 4);
      for (var y = 0; y < side; y++) {
        for (var x = 0; x < side; x++) {
          pixels.setUint32((y * side + x) * 4, rgbaAt(x, y));
        }
      }
      return pixels;
    }

    final fixtures = <(String, int, ByteData)>[
      (
        '480 精确 10% 对称白边边界',
        480,
        buildSquare(
          480,
          (x, y) => x >= 48 && x < 432 ? 0x102030ff : 0xffffffff,
        ),
      ),
      (
        '480 略低于 10% 白边拒绝',
        480,
        buildSquare(
          480,
          (x, y) => x >= 47 && x < 433 ? 0x102030ff : 0xffffffff,
        ),
      ),
      (
        '100 精确不对称上限 (left=15, right=20)',
        100,
        buildSquare(100, (x, y) => x >= 15 && x < 80 ? 0x102030ff : 0xffffffff),
      ),
      (
        '100 超出不对称上限 (left=14, right=20)',
        100,
        buildSquare(100, (x, y) => x >= 14 && x < 80 ? 0x102030ff : 0xffffffff),
      ),
      (
        '100 中间行噪点收缩左边界',
        100,
        buildSquare(100, (x, y) {
          if (x == 16 && y == 50) return 0x000000ff;
          return x >= 20 && x < 80 ? 0x203040ff : 0xffffffff;
        }),
      ),
      (
        '100 临界灰度 247(内容) 与 248(空白) 以及 alpha 7/8',
        100,
        buildSquare(100, (x, y) {
          if (x < 18) return 0xf8f8f8ff; // 空白
          if (x >= 82) return 0x00000007; // 透明空白
          return 0xf7f8f808; // 恰好判定为内容
        }),
      ),
      (
        '33 奇数尺寸边界',
        33,
        buildSquare(33, (x, y) => x >= 5 && x < 28 ? 0x334455ff : 0xffffffff),
      ),
      (
        '100 顶边覆盖率恰等于一半(30/60)通过',
        100,
        buildSquare(100, (x, y) {
          if (x < 20 || x >= 80) return 0xffffffff;
          if (y == 0) return x < 50 ? 0x203040ff : 0xffffffff;
          return 0x203040ff;
        }),
      ),
      (
        '100 顶边覆盖率少 1 像素(29/60)拒绝',
        100,
        buildSquare(100, (x, y) {
          if (x < 20 || x >= 80) return 0xffffffff;
          if (y == 0) return x < 49 ? 0x203040ff : 0xffffffff;
          return 0x203040ff;
        }),
      ),
      ('100 全白空图', 100, buildSquare(100, (x, y) => 0xffffffff)),
    ];

    for (final (label, side, pixels) in fixtures) {
      expect(
        paddedCoverSourceRect(pixels, side),
        referencePaddedCoverSourceRect(pixels, side),
        reason: label,
      );
    }

    // 确认 480 精确 10% 白边用例实际返回了精确裁剪框。
    expect(
      paddedCoverSourceRect(fixtures.first.$3, 480),
      const Rect.fromLTRB(46, 0, 434, 480),
    );
    expect(paddedCoverSourceRect(ByteData(0), 100), isNull);
    expect(paddedCoverSourceRect(ByteData(16), 0), isNull);
  });

  testWidgets('能打开馆藏详情，未绑定时只请求公开馆藏且复制原始 ISBN', (tester) async {
    tester.view.physicalSize = const Size(800, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final paths = <String>[];
    final detailReady = Completer<void>();
    final copiedIsbns = <Object?>[];
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData') copiedIsbns.add(call.arguments);
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
    _mockImages(images, []);
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          paths.add(options.uri.path);
          if (options.uri.path.contains('/bibs/')) {
            await detailReady.future;
          }
          handler.resolve(
            Response<String>(
              requestOptions: options,
              statusCode: 200,
              data: _CatalogueAdapter.responseJson(options.uri.path),
            ),
          );
        },
      ),
    );
    await tester.pumpWidget(
      MaterialApp(
        home: LibraryPage(
          api: _LibraryApi(catalogue: dio, coverImages: images),
        ),
      ),
    );
    await tester.enterText(find.byType(TextField), '测试');
    await tester.tap(find.byTooltip('搜索'));
    await tester.pumpAndSettle();
    expect(find.text('共 2 条书目'), findsOneWidget);
    expect(find.text('可借 1 册'), findsOneWidget);

    await tester.tap(find.text('测试馆藏'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byType(CircularProgressIndicator), findsNWidgets(2));
    detailReady.complete();
    await tester.pumpAndSettle();
    expect(find.text('馆藏详情'), findsOneWidget);
    expect(find.text('测试馆藏'), findsOneWidget);
    expect(find.text('测试总馆 · 三楼北'), findsOneWidget);
    expect(find.text('可借'), findsOneWidget);

    await tester.tap(find.byTooltip('复制 ISBN'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(find.text('ISBN 已复制'), findsOneWidget);
    expect(copiedIsbns, [
      {'text': '978-7-03-022595-5'},
    ]);
    await tester.pageBack();
    await tester.pumpAndSettle();

    await tester.tap(find.text('我的借阅'));
    await tester.pumpAndSettle();
    expect(find.text('前往门户绑定'), findsOneWidget);
    expect(paths, hasLength(4));
    expect(tester.takeException(), isNull);
  });

  testWidgets('窄屏大字与深色模式下正常渲染借阅卡片并复制多段 ISBN', (tester) async {
    tester.view.physicalSize = const Size(350, 690);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    final copiedIsbns = <String>[];
    const firstIsbn = '978-7-03-083819-3';
    const secondIsbn = '9787030225955';
    final book = LibraryBookInfo.fromJson({
      'map': {
        'baseInfo': {
          'map': {
            'title': '测试书目',
            'author': '甲作者、乙作者编著',
            'isbn': [firstIsbn, secondIsbn],
          },
        },
        'detailInfo': {
          'map': {
            '中图法分类号': 'TP301.6',
            'ISBN及定价': '$firstIsbn 精装/CNY78.00',
            '载体形态项': '318页',
          },
        },
      },
    });
    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: const TextScaler.linear(1.5)),
          child: child!,
        ),
        home: Scaffold(
          body: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              LibraryBookInfoCard(
                book: book,
                cover: _fakeCover,
                onCopyIsbn: copiedIsbns.add,
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('复制 ISBN'));
    await tester.pumpAndSettle();
    expect(copiedIsbns.single, '$firstIsbn\n$secondIsbn');
    expect(tester.takeException(), isNull);

    final loans = Completer<LibraryResultPage<LibraryLoan>>();
    await tester.pumpWidget(
      MaterialApp(
        theme: appDarkTheme(),
        home: LibraryPage(
          api: _LibraryApi(catalogue: dio, loanPage: loans.future),
        ),
      ),
    );
    await tester.tap(find.text('我的借阅'));
    await tester.pump();
    loans.complete(
      LibraryResultPage(
        items: [
          LibraryLoan.fromJson({
            'bibId': 'mock-book',
            'bibAttrs': {'title': '测试借阅书目', 'author': '测试作者'},
            'loanDate': '2026-10-20',
            'dueDate': '2026-11-20',
            'loanStatus': 'soon',
            'location': '测试总馆三楼',
          }),
        ],
        total: 1,
      ),
    );
    await tester.pumpAndSettle();
    for (final text in [
      '测试借阅书目',
      '测试作者',
      '测试总馆三楼',
      '借出 2026-10-20',
      '应还 2026-11-20',
      '即将到期',
    ]) {
      expect(find.text(text), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
  });

  test('默认 LibraryApi 公开馆藏与校内封面走无状态校园传输，第三方封面走公网直连池', () {
    final api = LibraryApi();
    final catalogue = api.debugCatalogueDio;
    expect(
      catalogue.interceptors.any((i) => i is VpnPreparationInterceptor),
      isTrue,
    );
    expect(catalogue.interceptors.any((i) => i is AiaTrustInterceptor), isTrue);
    expect(
      catalogue.interceptors.any((i) => i is PortalCookieManager),
      isFalse,
    );
    final catalogueAdapter = unwrapHttpDiagnostics(catalogue.httpClientAdapter);
    expect(catalogueAdapter, isA<VpnHttpClientAdapter>());
    expect(
      (catalogueAdapter as VpnHttpClientAdapter).pool,
      same(CoreHttpPools.campusVpnTrusted),
    );

    final campusCover = api.debugCoverDioFor(
      Uri.https(CampusHosts.library, '/meta-local/opac/bibs/1/cover.png'),
    );
    expect(campusCover, same(catalogue));

    final hwlspCover = api.debugCoverDioFor(
      Uri.https('img.hwlsp.cn', '/cover.jpg'),
    );
    final ddimgCover = api.debugCoverDioFor(
      Uri.https('img3m0.ddimg.cn', '/cover.jpg'),
    );
    expect(hwlspCover, same(ddimgCover));
    expect(hwlspCover, isNot(same(catalogue)));
    expect(
      hwlspCover.interceptors.any((i) => i is VpnPreparationInterceptor),
      isFalse,
    );
    final publicAdapter = unwrapHttpDiagnostics(hwlspCover.httpClientAdapter);
    expect(publicAdapter, isA<SharedHttpClientAdapter>());
    expect(
      (publicAdapter as SharedHttpClientAdapter).pool,
      same(CoreHttpPools.directPublic),
    );
  });

  test(
    'LibraryApi 接入 CampusTransport.stateless 后不跟随 302 且封面按宿主分流并保留降级',
    () async {
      var redirectHits = 0;
      final rawCatalogue =
          Dio(
              BaseOptions(
                followRedirects: false,
                extra: const {'followRedirects': false},
              ),
            )
            ..httpClientAdapter = _RedirectOrDataAdapter((options) {
              if (options.uri.path == '/meta-local/opac/search/') {
                redirectHits++;
                return ResponseBody.fromString(
                  '',
                  302,
                  headers: {
                    'location': ['https://example.invalid/redirected'],
                  },
                );
              }
              if (options.uri.path == '/meta-local/opac/search/extend3') {
                return ResponseBody.fromString(
                  jsonEncode({
                    'code': 0,
                    'data': {
                      'mock-book': [
                        {
                          'imageUrl':
                              'https://${CampusHosts.library}/campus-302.jpg',
                        },
                        {'imageUrl': 'https://img3m0.ddimg.cn/missing.jpg'},
                        {'imageUrl': 'https://img.hwlsp.cn/ok.jpg'},
                      ],
                    },
                  }),
                  200,
                  headers: {
                    Headers.contentTypeHeader: [Headers.jsonContentType],
                  },
                );
              }
              throw StateError('意外路径: ${options.uri}');
            });
      final statelessCatalogue = CampusTransport.stateless(dio: rawCatalogue);
      addTearDown(() => statelessCatalogue.close(force: true));

      final campusHits = <Uri>[];
      final campusCoverDio = Dio()
        ..httpClientAdapter = _RedirectOrDataAdapter((options) {
          campusHits.add(options.uri);
          return ResponseBody.fromString(
            '',
            302,
            headers: {
              'location': ['https://example.invalid/cover-hop'],
            },
          );
        });
      final statelessCampusCover = CampusTransport.stateless(
        dio: campusCoverDio,
      );
      addTearDown(() => statelessCampusCover.close(force: true));

      final publicHits = <Uri>[];
      final publicCoverDio = Dio()
        ..httpClientAdapter = _RedirectOrDataAdapter((options) {
          publicHits.add(options.uri);
          if (options.uri.path.endsWith('missing.jpg')) {
            return ResponseBody.fromString('not found', 404);
          }
          return ResponseBody.fromBytes(
            _fakeCover,
            200,
            headers: {
              Headers.contentTypeHeader: ['image/png'],
            },
          );
        });
      addTearDown(() => publicCoverDio.close(force: true));

      final api = LibraryApi(
        catalogue: statelessCatalogue.dio,
        campusCoverImages: statelessCampusCover.dio,
        publicCoverImages: publicCoverDio,
      );

      // 1. 公开馆藏 302 不被自动跟随且抛出 DioException。
      await expectLater(
        api.search('算法', LibrarySearchField.title, 1),
        throwsA(
          isA<DioException>().having(
            (e) => e.response?.statusCode,
            'statusCode',
            302,
          ),
        ),
      );
      expect(redirectHits, 1);

      // 2. 校内封面 302 不跟随并抛 DioException 触发降级，继续尝试第三方公网封面通道。
      final cover = await api.fetchCover('mock-book', const [
        '978-7-03-022595-5',
      ], CancelToken());
      expect(cover, _fakeCover);
      expect(campusHits.map((u) => u.host).toList(), [
        CampusHosts.library,
      ], reason: '校内封面 302 仅发 1 次请求，不跟随跳转');
      expect(publicHits.map((u) => u.host).toList(), [
        'img3m0.ddimg.cn',
        'img.hwlsp.cn',
      ], reason: '第三方封面走公网直连客户端并保留失败降级');
    },
  );
}

class _RedirectOrDataAdapter implements HttpClientAdapter {
  _RedirectOrDataAdapter(this.respond);
  final ResponseBody Function(RequestOptions) respond;
  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    return respond(options);
  }

  @override
  void close({bool force = false}) {}
}
