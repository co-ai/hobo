---
name: hobo-android-release
description: >-
  Use this skill when the user asks to publish, tag, cut, or release a new
  Android APK version of Hobo (e.g. "发布", "release", "发版").
---

# Hobo Android-Only Release Workflow

Follow this runbook to bump version, run CI-equivalent checks, publish a signed
Android arm64 APK via GitHub Actions, and verify the GitHub Release assets.

## Steps

1. **Sync with `origin/main` first**
   - Run `git fetch origin` and check `git log --oneline main..origin/main` and
     the latest `v*` tag so version numbers never collide with upstream sync or
     parallel releases. Rebase if needed.

2. **Bump version in BOTH required locations**
   - Inspect current `version:` in `pubspec.yaml` (format `X.Y.Z-fix.N+B`).
   - Increment both patch/fix number (`N+1`) and build number (`B+1`) in:
     - `pubspec.yaml` (`version: X.Y.Z-fix.<N+1>+<B+1>`)
     - `lib/data/update.dart` (`_fallbackDisplayVersion` and `_fallbackBuildNumber`)
   - These two files must stay in sync (`test/version_code_test.dart` enforces this).

3. **Run local CI-equivalent verification**
   ```bash
   flutter analyze --no-fatal-infos \
     lib/data/store.dart lib/data/repo.dart lib/data/update.dart \
     lib/ui/pages/feed_page.dart lib/ui/pages/search_page.dart \
     test/feed_group_startup_test.dart test/search_keyboard_perf_test.dart \
     test/version_code_test.dart
   flutter analyze packages/prism_ui/lib
   flutter test \
     test/feed_group_startup_test.dart \
     test/feed_snapshot_test.dart \
     test/feed_tab_layout_and_status_style_test.dart \
     test/search_back_test.dart \
     test/discover_redesign_test.dart \
     test/search_keyboard_perf_test.dart \
     test/version_code_test.dart
   ```
   Also run any new tests added for the release.

4. **Commit, tag, and push**
   ```bash
   git add pubspec.yaml lib/data/update.dart
   git commit -m "chore: release v<display_version>"
   git tag -a v<display_version> -m "Hobo Fix v<display_version>"
   git push origin main v<display_version>
   ```

5. **Monitor Android build (and ensure no iOS build runs)**
   - Wait ~5s and run:
     ```bash
     gh run list -L 4 --json databaseId,workflowName,headBranch,status,conclusion,url
     ```
   - If an `iOS IPA` run was triggered, cancel it immediately with `gh run cancel <iosRunId>`.
   - Watch the `Android arm64 APK` run with `gh run watch <androidRunId> --exit-status`.
   - If CI fails, inspect `gh run view <androidRunId> --log-failed | tail -200`, fix on `main`, and re-tag if no release was published yet.

6. **Verify Release assets**
   - Run:
     ```bash
     gh release view v<display_version> --json tagName,name,url,assets
     ```
   - Confirm both `hobo-<display_version>-arm64.apk` and `hobo-<display_version>-arm64.apk.sha256` are uploaded.
   - Bookmark the Release URL artifact and report the link, commit SHA, and asset sizes to the user.
