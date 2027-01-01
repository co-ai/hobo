/// 发现页点热搜要能退回来。
///
/// 发现页是底栏的一级页面，自己没有路由可退。以前点热搜是**原地**把发现页切成
/// 搜索结果，于是系统返回键没有路由可弹，直接把 App 退掉；现在点热搜另起一页，
/// 返回先回发现页。
library;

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
import 'package:hobo/ui/pages/hot_search_page.dart';
import 'package:hobo/ui/pages/search_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/common.dart';
import 'package:hobo/ui/widgets/status_card.dart';
import 'package:hobo/ui/widgets/user_list.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeRepo extends Repo {
  _FakeRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  List<Status> searchItems = const [];
  List<User> userItems = const [];
  List<TopicItem> topicItems = const [];

  @override
  Future<List<HotItem>> hot({
    HotBoard board = HotBoard.realtime,
    bool force = false,
  }) async => const [
    HotItem(title: '测试热搜一号', rank: 1),
    HotItem(title: '测试热搜二号', rank: 2),
  ];

  @override
  Future<List<String>> suggest(String keyword) async => const [];

  @override
  Future<List<User>> warmFollowedUsers({bool force = false}) async => const [];

  @override
  Future<FeedPage> search(
    String query, {
    int page = 1,
    bool force = true,
    SearchSort sort = SearchSort.comprehensive,
    SearchFilter filter = SearchFilter.empty,
  }) async => FeedPage(page == 1 ? searchItems : const [], null, hasMore: false);

  @override
  Future<List<User>> searchUsers(
    String query, {
    int page = 1,
    bool force = false,
  }) async => page == 1 ? userItems : const [];

  @override
  Future<List<TopicItem>> searchTopics(
    String query, {
    int page = 1,
    bool force = false,
  }) async => topicItems;

  @override
  Future<FeedPage> topicChannelFeed(
    String query,
    TopicChannel channel, {
    String? cursor,
    bool force = false,
  }) async => FeedPage(cursor == null ? searchItems : const [], null, hasMore: false);
}

void main() {
  late Directory dir;
  late Store store;
  late Settings settings;
  late FollowTags tags;
  late _FakeRepo repo;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('hobo_search_back_');
    store = await Store.open(dir);
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    tags = FollowTags(store);
    repo = _FakeRepo(store: store, settings: settings, followTags: tags);
  });

  tearDown(() {
    repo.dispose();
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  });

  Widget host(Widget child) => MultiProvider(
    providers: [
      Provider<Store>.value(value: store),
      ChangeNotifierProvider<Settings>.value(value: settings),
      ChangeNotifierProvider<FollowTags>.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider<ChromeController>(create: (_) => ChromeController()),
    ],
    child: MediaQuery(
      data: const MediaQueryData(
        size: Size(412, 915),
        padding: EdgeInsets.only(top: 44, bottom: 24),
        viewPadding: EdgeInsets.only(top: 44, bottom: 24),
      ),
      child: PrismApp(
        theme: hoboTheme(brightness: Brightness.light, accentArgb: 0),
        localizationsDelegates: HoboUiLocalizations.delegates,
        supportedLocales: const [Locale('zh', 'CN')],
        locale: const Locale('zh', 'CN'),
        builder: (context, inner) => ViewScope(
          size: const Size(412, 915),
          isMobile: true,
          child: inner ?? const SizedBox.shrink(),
        ),
        home: child,
      ),
    ),
  );

  testWidgets('点热搜另起一页，系统返回回得掉发现页', (tester) async {
    await tester.pumpWidget(host(const SearchPage(showBack: false)));
    await tester.pumpAndSettle();

    await tester.tap(find.textContaining('测试热搜一号'));
    await tester.pumpAndSettle();

    // 发现页还在栈里（被搜索页盖住，默认 finder 会跳过 offstage），搜索页压在它上面。
    expect(find.byType(SearchPage, skipOffstage: false), findsNWidgets(2));

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();

    expect(handled, isTrue, reason: '系统返回应该被搜索页吃掉，而不是交给系统退出 App');
    expect(find.byType(SearchPage), findsOneWidget);
    // 发现页热搜直接复用榜单行：名次单独成格，标题不再拼 "1. " 前缀。
    // 同一标题还会出现在返回后新增的搜索历史胶囊里，这里只看榜单行。
    expect(
      find.descendant(
        of: find.byType(HotRankRow),
        matching: find.text('测试热搜一号'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('顶栏搜索直达：打开即展开并聚焦搜索框，不显示热搜 / 推荐博文胶囊', (
    tester,
  ) async {
    await tester.pumpWidget(host(const SearchPage(expandSearch: true)));
    await tester.pump(const Duration(milliseconds: 400));
    await tester.pumpAndSettle();

    expect(find.byKey(const ValueKey('discover-search-field')), findsOneWidget);
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsNothing);
    final field = tester.widget<EditableText>(find.byType(EditableText));
    expect(field.focusNode.hasFocus, isTrue);
  });

  testWidgets('提交热搜后系统返回先回到搜索浏览页，不直接退出搜索页（#54）', (
    tester,
  ) async {
    await tester.pumpWidget(
      host(const SearchPage(initialQuery: '测试热搜一号')),
    );
    await tester.pumpAndSettle();

    final handled = await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(handled, isTrue);
    expect(find.byType(SearchPage), findsOneWidget, reason: '搜索页不能被直接弹掉');
    expect(find.byKey(const ValueKey('discover-tab-capsule')), findsOneWidget);
    expect(
      find.descendant(
        of: find.byType(HotRankRow),
        matching: find.text('测试热搜一号'),
      ),
      findsOneWidget,
    );
  });

  testWidgets('热搜结果页的综合/用户/话题三个 tab 都不遮挡顶部筛选条与首条内容', (
    tester,
  ) async {
    repo
      ..searchItems = const [
        Status(
          id: 's1',
          mid: 's1',
          textHtml: '测试热搜微博正文',
          createdAt: '2026-12-31 12:00:00',
          source: 'iPhone',
          user: User(id: 'u1', name: '测试博主'),
        ),
      ]
      ..userItems = const [
        User(id: 'u2', name: '相关用户甲', description: '简介文字'),
      ]
      ..topicItems = const [
        TopicItem(title: '测试话题甲', desc1: '10万讨论', desc2: '1亿阅读'),
      ];

    await tester.pumpWidget(
      host(const SearchPage(initialQuery: '测试热搜一号')),
    );
    await tester.pumpAndSettle();

    final barBottom = tester.getRect(find.byType(HoboAppBar)).bottom;
    final filterTop = tester.getRect(find.text('筛选')).top;
    final cardTop = tester.getRect(find.byType(StatusCard).first).top;
    expect(
      filterTop,
      greaterThanOrEqualTo(barBottom),
      reason: '综合 tab 下的排序/筛选条不能被「综合/用户/话题」顶栏遮挡',
    );
    expect(cardTop, greaterThan(filterTop));

    await tester.tap(find.text('用户'));
    await tester.pumpAndSettle();
    final userTop = tester.getRect(find.byType(UserTile).first).top;
    expect(
      userTop,
      greaterThanOrEqualTo(barBottom),
      reason: '用户 tab 首条卡片不能被顶栏遮挡',
    );

    await tester.tap(find.text('话题'));
    await tester.pumpAndSettle();
    final topicTop = tester.getRect(find.text('#测试话题甲#')).top;
    expect(
      topicTop,
      greaterThanOrEqualTo(barBottom),
      reason: '话题 tab 首条卡片不能被顶栏遮挡',
    );
  });

  testWidgets('话题详情页顶栏胶囊不遮挡首条微博', (tester) async {
    repo.searchItems = const [
      Status(
        id: 'ts1',
        mid: 'ts1',
        textHtml: '话题内首条微博',
        createdAt: '2026-12-31 12:00:00',
        source: 'iPhone',
        user: User(id: 'u1', name: '话题博主'),
      ),
    ];

    await tester.pumpWidget(host(const TopicPage(query: '测试热搜一号')));
    await tester.pumpAndSettle();

    final barBottom = tester.getRect(find.byType(HoboAppBar)).bottom;
    final cardTop = tester.getRect(find.byType(StatusCard).first).top;
    expect(
      cardTop,
      greaterThanOrEqualTo(barBottom),
      reason: 'TopicPage 首条微博不能被顶栏频道胶囊遮挡',
    );
  });
}
