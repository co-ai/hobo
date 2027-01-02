---
description: Hobo (Flutter Weibo client) engineering guardrails, CI compatibility constraints, and verified UI/API invariants.
---

# Hobo Engineering Rules

## Platform & Release Scope
- Releases target **Android arm64 APK only**; do not trigger or wait on iOS IPA builds.
- When releasing, use the `hobo-android-release` skill.

## Flutter / CI Compatibility
- GitHub Actions CI (`.github/workflows/android.yml`) builds with **Flutter 3.47.6**, even when local toolchains are newer.
- Do **not** use Flutter/Dart APIs introduced after 3.47.6.
- Preserve `// ignore: unnecessary_import` and `import 'package:flutter/rendering.dart' show ScrollCacheExtent;` in `lib/ui/widgets/feed_list.dart` (required on Flutter 3.47.6).

## UI & Scroll Invariants
- **`HoboAppBar(bottom: ...)` top inset**: Pages using `PrismScaffold` / `HoboPage` with a `bottom` widget (tab capsule, search bar, filter bar) must compute `pageTopInset(context)` from a `Builder` **inside `body`** so it reads `FloatingBarScope` (which includes `bottom`'s height), never from outer `State.context`. Shadow `State.context` with the builder parameter (`BuildContext context`) so nested `Provider` `watch`/`select` calls never fail `debugDoingBuild`.
- **Search keyboard focus**: Do not keep `SearchField(autofocus: true)` permanently enabled on `SearchPage` (remounting after collapse or returning from detail routes re-opens the IME). Request initial focus once on frame 1 when `_query.isEmpty`, and unfocus before submitting queries or navigating to detail/user/topic routes.
- **Feed scroll hot path**: Keep per-card style/remark/data-saver reads on `StatusStyleScope` (single list-level `Settings` select, retaining `context.select` fallback when absent). Isolate flat press highlight with `ValueNotifier` instead of `setState` on `StatusList`. Avoid canceling/recreating scroll-save timers on every scroll frame.

## Weibo API Invariants
- Prefer desktop AJAX write endpoints (`https://weibo.com/ajax/statuses/*` with `desktopUa`, `Origin`/`Referer: https://weibo.com`, and `X-XSRF-TOKEN`) over legacy `m.weibo.cn/api/*` H5 endpoints that enforce aggressive short-window rate limits (e.g., `setLike`/`cancelLike` via `Api.postDesktopForm` instead of `m.weibo.cn/api/attitudes/create`, keeping `m.weibo.cn` only as non-rate-limit fallback).
- Warm/refresh missing or rejected (HTTP 400/403) `XSRF-TOKEN` via `https://weibo.com/ajax/statuses/config` with desktop UA before falling back to `https://weibo.com/` HTML.
- `CookieVault` stores per-domain cookie entries separated by `\n` (one `name=value` per line), not `; `.

## Testing & Verification Guardrails
- Always run both `flutter analyze --no-fatal-infos` **and** `flutter analyze packages/prism_ui/lib` (root analysis alone can miss broken `prism_ui` transitive imports).
- Run the full suite with `TZ=Asia/Shanghai flutter test` (`test/models_test.dart` assumes `Asia/Shanghai`).
- `test/comment_pics_render_test.dart` requires an untracked local fixture (`build/hotflow-*.json`) and is a known pre-existing failure in clean checkouts.
- In widget tests (`testWidgets`), always open `Store.open(...)` in `setUp()` rather than inside `testWidgets` so real file I/O does not hang inside `FakeAsync`.
