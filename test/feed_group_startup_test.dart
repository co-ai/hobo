import 'dart:async';
import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart' as models show FeedPage;
import 'package:hobo/data/models.dart' show FollowGroup, Status;
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:hobo/ui/chrome.dart';
import 'package:hobo/ui/localizations.dart';
import 'package:hobo/ui/pages/feed_page.dart';
import 'package:hobo/ui/theme.dart';
import 'package:hobo/ui/widgets/pager.dart';
import 'package:prism_ui/prism_ui.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeGroupRepo extends Repo {
  _FakeGroupRepo({
    required super.store,
    required super.settings,
    required super.followTags,
    required this.groupsCompleter,
  });

  final Completer<List<FollowGroup>> groupsCompleter;
  int friendsCalls = 0;
  final List<String> groupFeedCalls = [];

  @override
  Future<List<FollowGroup>> followGroups({bool force = false}) async {
    final groups = await groupsCompleter.future;
    store.saveFollowGroups(session?.uid ?? '', groups);
    return groups;
  }

  @override
  Future<models.FeedPage> friends({String? maxId, bool force = false}) async {
    friendsCalls++;
    return const models.FeedPage([], null);
  }

  @override
  Future<models.FeedPage> groupFeed(String gid, {String? maxId}) async {
    groupFeedCalls.add(gid);
    return models.FeedPage([
      Status(
        id: 'g-$gid-1',
        mid: 'g-$gid-1',
        textHtml: '分组 $gid 内容',
        createdAt: '2026-12-31 12:00:00',
        source: '',
      ),
    ], null);
  }
}

Widget _host(
  Settings settings,
  Store store,
  FollowTags tags,
  Repo repo,
  Widget home,
) {
  return MultiProvider(
    providers: [
      ChangeNotifierProvider.value(value: settings),
      Provider.value(value: store),
      ChangeNotifierProvider.value(value: tags),
      ChangeNotifierProvider<Repo>.value(value: repo),
      ChangeNotifierProvider.value(value: ChromeController()),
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
}

void main() {
  late Directory tmp;
  late Settings settings;
  late Store store;
  late FollowTags tags;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    final prefs = await SharedPreferences.getInstance();
    settings = Settings(prefs);
    tmp = Directory.systemTemp.createTempSync('hobo_group_startup_test_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
  });

  tearDown(() {
    if (tmp.existsSync()) {
      try {
        tmp.deleteSync(recursive: true);
      } on FileSystemException {
        // 异步落盘尚未结束时忽略临时目录清理竞争。
      }
    }
  });

  test('Store 按账号持久化关注分组并支持重新打开与清空', () async {
    store.saveFollowGroups('42', const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
    ]);
    store.saveFollowGroups('99', const [FollowGroup('g9', '摄影')]);
    await store.flushWrites();

    final reopened = await Store.open(tmp);
    expect(reopened.followGroups('42').map((g) => '${g.gid}:${g.title}'), [
      'g1:日常',
      'g2:数码',
    ]);
    expect(reopened.followGroups('99').map((g) => '${g.gid}:${g.title}'), [
      'g9:摄影',
    ]);
    expect(reopened.followGroups('unknown'), isEmpty);

    reopened.clearFollowGroups();
    await reopened.flushWrites();
    expect(reopened.followGroups('42'), isEmpty);
  });

  testWidgets('冷启动有分组缓存时首帧直达上次分组，不经过关注页', (tester) async {
    store.saveSession('SUB=test-sub', uid: '42');
    store.saveFollowGroups('42', const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
    ]);
    settings
      ..applyFeedTab(
        const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
      )
      ..applyFeedTabKey('group_g2')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    final completer = Completer<List<FollowGroup>>();
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: completer,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();

    String currentLabel() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('feed-tab-current')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    // 网络分组还没返回时，首帧就必须是「数码」，且绝不拉「关注」流。
    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);
    expect(repo.groupFeedCalls, ['g2']);

    completer.complete(const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
    ]);
    await tester.pumpAndSettle();

    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);
  });

  testWidgets('冷启动尚无分组列表缓存时也用上次分组占位，网络返回后无跳转动画', (
    tester,
  ) async {
    store.saveSession('SUB=test-sub', uid: '42');
    settings
      ..applyFeedTab(
        const FeedTabSelection(FeedTabItem.group, FollowGroup('g2', '数码')),
      )
      ..applyFeedTabKey('group_g2')
      ..applyFeedTabLayout(FeedTabLayout.folded);

    final completer = Completer<List<FollowGroup>>();
    final repo = _FakeGroupRepo(
      store: store,
      settings: settings,
      followTags: tags,
      groupsCompleter: completer,
    );
    addTearDown(repo.dispose);

    await tester.pumpWidget(_host(settings, store, tags, repo, const FeedPage()));
    await tester.pump();

    String currentLabel() => tester
        .widget<Text>(
          find.descendant(
            of: find.byKey(const ValueKey('feed-tab-current')),
            matching: find.byType(Text),
          ),
        )
        .data!;

    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);

    completer.complete(const [
      FollowGroup('g1', '日常'),
      FollowGroup('g2', '数码'),
      FollowGroup('g3', '游戏'),
    ]);
    await tester.pump();
    await tester.pump();

    final pager = tester.widget<HoboPager>(find.byType(HoboPager));
    expect(pager.controller.isAnimating, isFalse);
    expect(currentLabel(), '数码');
    expect(repo.friendsCalls, 0);
  });
}
