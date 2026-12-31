import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TrackingSearchRepo extends Repo {
  _TrackingSearchRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  int discoverFeedCalls = 0;
  int warmFollowedCalls = 0;

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [
    HotItem(title: '热搜第一', rank: 1),
    HotItem(title: '热搜第二', rank: 2),
  ];

  @override
  Future<FeedPage> discoverFeed(
    DiscoverChannel channel, {
    String? sinceId,
    bool force = false,
  }) async {
    discoverFeedCalls++;
    return const FeedPage([], null);
  }

  @override
  Future<List<String>> suggest(String keyword) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async {
    warmFollowedCalls++;
    return const [];
  }

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
  }) async => FeedPage([
    Status(
      id: 'res-1',
      mid: 'res-1',
      textHtml: '搜索结果：$query',
      createdAt: '2026-12-31 23:00:00',
      source: '',
    ),
  ], null);
}

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late FollowTags tags;
  late _TrackingSearchRepo repo;

  setUp(() async {
    dir = Directory.systemTemp.createTempSync('hobo_search_kbd_perf_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    tags = FollowTags(store);
    repo = _TrackingSearchRepo(
      store: store,
      settings: settings,
      followTags: tags,
    );
  });

  tearDown(() {
    repo.dispose();
    if (dir.existsSync()) {
      try {
        dir.deleteSync(recursive: true);
      } on FileSystemException {
        // 忽略异步落盘清理竞争。
      }
    }
  });

  Widget host(Widget home) => MultiProvider(
    providers: [
      Provider<Store>.value(value: store),
      ChangeNotifierProvider<Settings>.value(value: settings),
      ChangeNotifierProvider<FollowTags>.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider<ChromeController>(
        create: (_) => ChromeController(),
      ),
    ],
    child: PrismApp(
      theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
      localizationsDelegates: HoboUiLocalizations.delegates,
      supportedLocales: const [Locale('zh', 'CN')],
      locale: const Locale('zh', 'CN'),
      builder: (context, inner) => ViewScope(
        size: MediaQuery.sizeOf(context),
        isMobile: true,
        child: inner ?? const SizedBox.shrink(),
      ),
      home: home,
    ),
  );

  testWidgets('搜索页关闭随键盘压缩，弹出键盘动画不改变正文高度且不预拉推荐博文', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(const SearchPage(expandSearch: true)));
    await tester.pump();

    // 首帧不预拉离屏的推荐博文，也不在首帧同步预热关注列表。
    expect(repo.discoverFeedCalls, 0);
    expect(repo.warmFollowedCalls, 0);

    await tester.pumpAndSettle();

    final scaffold = tester.widget<PrismScaffold>(find.byType(PrismScaffold));
    expect(scaffold.resizeToAvoidBottomInset, isFalse);
    expect(repo.discoverFeedCalls, 0);

    final listBefore = tester.getSize(
      find.byKey(const ValueKey('discover-hot-list')),
    );

    // 模拟 Android 软键盘逐帧弹起（0 -> 300）。
    for (final height in [60.0, 120.0, 180.0, 240.0, 300.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      await tester.pump();
    }

    final listAfter = tester.getSize(
      find.byKey(const ValueKey('discover-hot-list')),
    );
    expect(listAfter.height, listBefore.height);
    expect(find.byKey(const ValueKey('discover-search-field')), findsOneWidget);

    // 软键盘完全收起时仍自动收缩搜索框。
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('discover-search-field')), findsNothing);
  });

  testWidgets('顶栏推入独立搜索页时等路由转场完成后再请求键盘焦点', (tester) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      host(
        Builder(
          builder: (context) => TextButton(
            onPressed: () {
              Navigator.of(context).push(
                CardPageRoute<void>(
                  builder: (_) => const SearchPage(expandSearch: true),
                ),
              );
            },
            child: const Text('打开搜索'),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('打开搜索'));
    await tester.pump();
    // 转场进行中（50ms < 200ms）：搜索框已渲染但尚未抢焦弹键盘。
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byKey(const ValueKey('discover-search-field')), findsOneWidget);
    final during = tester.widget<EditableText>(find.byType(EditableText));
    expect(during.focusNode.hasFocus, isFalse);

    // 转场完成后自动聚焦。
    await tester.pumpAndSettle();
    final after = tester.widget<EditableText>(find.byType(EditableText));
    expect(after.focusNode.hasFocus, isTrue);
  });

  testWidgets('键盘弹起时首次点击热搜词条，软键盘收起不会把结果页退回搜索页', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(const SearchPage(expandSearch: true)));
    await tester.pumpAndSettle();

    // 模拟系统软键盘已经弹起。
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    // 首次点击热搜词条。
    await tester.tap(find.text('热搜第一'));
    await tester.pump();

    // 模拟 _focus.unfocus() 触发软键盘逐帧落下（含残余帧 -> 0）。
    for (final height in [240.0, 120.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    // 必须停留在搜索结果页，绝不能被 _collapseSearch() 退回搜索浏览页。
    expect(find.text('综合'), findsOneWidget);
    expect(find.textContaining('搜索结果：热搜第一', findRichText: true), findsOneWidget);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, '热搜第一');
  });

  testWidgets('键盘弹起时首次点击搜索历史，软键盘收起不会把结果页退回搜索页', (
    tester,
  ) async {
    settings.pushSearchHistory('历史词条');
    tester.view.physicalSize = const Size(412, 915);
    tester.view.devicePixelRatio = 1.0;
    tester.view.padding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewPadding = const FakeViewPadding(top: 44, bottom: 24);
    tester.view.viewInsets = FakeViewPadding.zero;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(host(const SearchPage(expandSearch: true)));
    await tester.pumpAndSettle();

    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pump();

    await tester.tap(find.text('历史词条'));
    await tester.pump();

    for (final height in [200.0, 80.0, 0.0]) {
      tester.view.viewInsets = FakeViewPadding(bottom: height);
      await tester.pump();
    }
    await tester.pumpAndSettle();

    expect(find.text('综合'), findsOneWidget);
    expect(find.textContaining('搜索结果：历史词条', findRichText: true), findsOneWidget);
    final editable = tester.widget<EditableText>(find.byType(EditableText));
    expect(editable.controller.text, '历史词条');
  });
}
