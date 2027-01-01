import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:hobo/data/api.dart';
import 'package:hobo/data/follow_tags.dart';
import 'package:hobo/data/models.dart';
import 'package:hobo/data/repo.dart';
import 'package:hobo/data/settings.dart';
import 'package:hobo/data/store.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _TestRepo extends Repo {
  _TestRepo({
    required super.store,
    required super.settings,
    required super.followTags,
  });

  @override
  Future<String> st({bool force = false}) async => 'mobile_st_456';
}

void main() {
  late Directory tmp;
  late Store store;
  late Settings settings;
  late FollowTags tags;
  late _TestRepo repo;
  late HttpServer server;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    settings = Settings(await SharedPreferences.getInstance());
    tmp = await Directory.systemTemp.createTemp('hobo_like_api_test_');
    store = await Store.open(tmp);
    tags = FollowTags(store);
    repo = _TestRepo(store: store, settings: settings, followTags: tags);
    repo.session = Session(
      uid: '10001',
      cookie: 'SUB=sub_token; SUBP=subp_token; XSRF-TOKEN=desktop_xsrf_123',
      savedAt: DateTime.now().millisecondsSinceEpoch,
      cookies: const {
        'weibo.com': 'SUB=sub_token\nXSRF-TOKEN=desktop_xsrf_123',
      },
    );
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  });

  tearDown(() async {
    await server.close(force: true);
    repo.dispose();
    if (tmp.existsSync()) tmp.deleteSync(recursive: true);
  });

  test('连赞多条微博优先走桌面端 setLike / cancelLike，携带 X-XSRF-TOKEN 与表单编码', () async {
    final seen = <({String path, String body, String? xsrf, String? ct})>[];
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      seen.add((
        path: req.uri.path,
        body: body,
        xsrf: req.headers.value('x-xsrf-token'),
        ct: req.headers.value('content-type'),
      ));
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write('{"ok":1}');
      await req.response.close();
    });

    final base = 'http://127.0.0.1:${server.port}';
    for (var i = 1; i <= 5; i++) {
      final ok = await repo.like(
        '500000000$i',
        liked: false,
        desktopSetLikeUrl: '$base/ajax/statuses/setLike',
        desktopCancelLikeUrl: '$base/ajax/statuses/cancelLike',
        mobileCreateUrl: '$base/api/attitudes/create',
        mobileDestroyUrl: '$base/api/attitudes/destroy',
      );
      expect(ok, isTrue);
    }

    final unliked = await repo.like(
      '5000000099',
      liked: true,
      desktopSetLikeUrl: '$base/ajax/statuses/setLike',
      desktopCancelLikeUrl: '$base/ajax/statuses/cancelLike',
      mobileCreateUrl: '$base/api/attitudes/create',
      mobileDestroyUrl: '$base/api/attitudes/destroy',
    );
    expect(unliked, isTrue);

    expect(seen.length, 6);
    for (var i = 0; i < 5; i++) {
      expect(seen[i].path, '/ajax/statuses/setLike');
      expect(seen[i].body, 'id=500000000${i + 1}');
      expect(seen[i].xsrf, 'desktop_xsrf_123');
      expect(seen[i].ct, contains('application/x-www-form-urlencoded'));
    }
    expect(seen[5].path, '/ajax/statuses/cancelLike');
    expect(seen[5].body, 'id=5000000099');
  });

  test('桌面端命中频控时不重复撞移动端，并进入 LikeGate 退避', () async {
    final paths = <String>[];
    server.listen((req) async {
      paths.add(req.uri.path);
      req.response
        ..statusCode = 200
        ..headers.contentType = ContentType.json
        ..write('{"ok":0,"msg":"操作频繁，请您稍后再试"}');
      await req.response.close();
    });

    final base = 'http://127.0.0.1:${server.port}';
    await expectLater(
      repo.like(
        '5000000100',
        liked: false,
        desktopSetLikeUrl: '$base/ajax/statuses/setLike',
        mobileCreateUrl: '$base/api/attitudes/create',
      ),
      throwsA(isA<ApiException>()),
    );
    expect(paths, ['/ajax/statuses/setLike']);
    expect(repo.likeBlocked, isTrue);
  });

  test('桌面端非频控失败时回退移动端 attitudes 接口', () async {
    final paths = <String>[];
    server.listen((req) async {
      paths.add(req.uri.path);
      if (req.uri.path == '/ajax/statuses/setLike') {
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"ok":-100,"msg":"请先登录"}');
      } else {
        req.response
          ..statusCode = 200
          ..headers.contentType = ContentType.json
          ..write('{"ok":1}');
      }
      await req.response.close();
    });

    final base = 'http://127.0.0.1:${server.port}';
    final ok = await repo.like(
      '5000000101',
      liked: false,
      desktopSetLikeUrl: '$base/ajax/statuses/setLike',
      mobileCreateUrl: '$base/api/attitudes/create',
    );
    expect(ok, isTrue);
    expect(paths, ['/ajax/statuses/setLike', '/api/attitudes/create']);
  });
}
