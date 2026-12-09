# Alpine Runtime Migration Plan

This is the concrete execution plan for replacing the downloaded Ubuntu rootfs
with a pinned Alpine minirootfs. The source brief is
`alpine_migration_guide.md`; this document records the decisions made after
checking the current tree.

## Constraints

- Pin Alpine. No `latest` or rolling URL is accepted at build or run time.
- Keep the existing `WorkspaceTools` interface unchanged.
- Do not change the human-companion modules, AI gateway, write-review flow,
  MCP, skills, or the four PTY JNI functions unless a device smoke test proves
  one of them is broken.
- Do not add a third-party dependency.
- Keep the old Ubuntu environment on disk until the user explicitly removes it.
- A real-device pass is required after the online-install phase. Without it,
  the bundled phase must not be treated as verified.

## Pinned Alpine Image

Version: `3.23.8`.

| Android ABI | Alpine release file | SHA-256 |
| --- | --- | --- |
| `arm64-v8a` | `aarch64/alpine-minirootfs-3.23.8-aarch64.tar.gz` | `3f1bd6811370264cc363bb991ff15ac67621b239ea6e25ff2eb22af3d0641473` |
| `armeabi-v7a` | `armv7/alpine-minirootfs-3.23.8-armv7.tar.gz` | `ef53a3a88f1a4d1ff7c3487b2d388ad55b192e3d59cb250e2e24731422a58c5c` |
| `x86_64` | `x86_64/alpine-minirootfs-3.23.8-x86_64.tar.gz` | `56e2810205c17a5dff78cdd7b2c2af4ccdef16f18d765d5bb0f527438b136676` |

The Android 32-bit APK uses Alpine `armv7`, not Alpine `armhf`.

## Environment Layout

The old Ubuntu installation stays at the legacy paths. Alpine gets its own
subtree so a new install can never overwrite it:

```text
docs/environment/
├── alpine/
│   ├── rootfs/
│   ├── staging/rootfs/
│   ├── previous-rootfs/
│   └── downloads/          # online-install phase only
├── rootfs/                 # legacy Ubuntu, untouched
├── previous-rootfs/
├── downloads/
├── tmp/
├── sessions/
└── skills/
```

`EnvironmentDirs` exposes both the Alpine paths and the legacy paths. The
runtime uses only the Alpine path. Legacy detection is read-only until the user
asks to remove the old environment.

## Phases

### Phase 0: isolate and prove packaging

1. Commit or stash unrelated work so each phase has its own commit.
2. Record the split-APK baseline sizes.
3. Put a dummy non-ELF `libalpine_rootfs.so` into `jniLibs` and build one split
   APK. Confirm AGP does not strip it and that it is a real file under
   `nativeLibraryDir` after install.
4. If AGP rejects the pseudo-`.so`, switch to the ABI-specific assets fallback
   before changing the installer.

### Phase 1: online Alpine install

- Replace the Ubuntu catalog entry with pinned Alpine 3.23.8.
- Add `distroName('alpine')`.
- Move the active environment to `environment/alpine/rootfs`.
- Keep the old Ubuntu paths as legacy paths.
- Teach `RootfsPatcher` to write `/etc/apk/repositories`, defaulting to a
  domestic mirror (`https://mirrors.aliyun.com/alpine`).
- Validate mirror URLs and reject newline/whitespace injection.
- Preserve resolv.conf, hosts, hostname, locale, Android GIDs, and directory
  modes.
- Make `RootfsCertificates` ensure both the Alpine CA bundle and `cert.pem`.
- Keep the existing extractor and proot launch path.
- Use BusyBox-ash-compatible command construction in `ProotCommand`.
- Update the fake channel test doubles for the generic patch arguments.

Gate: a real device must install Alpine, open a PTY, run `apk add bash`, and
complete an HTTPS `wget` before Phase 2 starts. Met on 2026-12-09; see
"Phase 1 device verification" below.

### Phase 2: bundle Alpine in the APK

- Add fixed Alpine download/checksum handling to `tool/fetch_proot.sh`.
- Add all three `libalpine_rootfs.so` entries to
  `tool/proot_checksums.txt`, `requiredWorkspaceLibs`, and the jniLibs NOTICE.
- Return the bundled archive path from the native `probe()` response and parse
  it into `RuntimeStatus`.
- Add `EnvironmentInstaller.ensureBundled()`.
- Verify the bundled archive locally with SHA-256.
- Extract, inspect, patch, mark, and atomically swap the new tree.
- Remove the HTTP download, range resume, and network checksum branches.
- Reduce the free-space requirement to about 64 MB.
- Build all three split APKs and verify each archive hash inside the APK.

### Phase 3: seamless preparation and migration

- Add idempotent `WorkspaceStack.ensureEnvironment()`.
- Trigger preparation from the terminal, the environment page, and the first
  agent use of workspace tools.
- Remove the onboarding download card and progress UI.
- Show preparation/extraction state instead of a download state.
- Detect the legacy Ubuntu environment and offer keep/remove. Do not delete it
  automatically.
- Exclude `environment/` from full backups, both when creating and restoring.
- Keep environment usage visible in the storage report.
- Update all three ARB files and regenerate localizations.

### Phase 4: model guidance

- State that the shell is Alpine with musl and BusyBox.
- State that the package manager is `apk`, not `apt`.
- Recommend `apk add --no-cache <package>` when a tool is missing.
- Mention BusyBox/GNU flag differences and bash availability.
- Update the shell tool description and all three ARB files.

## Verification

Run after each phase:

```bash
flutter analyze --no-pub --no-fatal-infos
flutter test --no-pub
```

Run when localization changes:

```bash
python3 tool/format_arb.py
flutter gen-l10n
git diff --exit-code -- lib/l10n/gen
```

Run for the bundled phase:

```bash
bash tool/fetch_proot.sh
flutter build apk --release --split-per-abi
```

For each split APK, inspect the archive entry and hash:

```bash
unzip -l app-arm64-v8a-release.apk | grep libalpine_rootfs.so
unzip -p app-arm64-v8a-release.apk lib/arm64-v8a/libalpine_rootfs.so | sha256sum
```

## Real-device checklist

Phase 1 items were checked on a Huawei `DCO-AL00` (arm64-v8a, Android 12 /
SDK 31, 1212x2616 @500dpi). Items belonging to later phases are still open and
are marked 未验证 rather than done.

- [x] Alpine online install succeeds (installed 3.23.8, environment page shows
  `已就绪 Alpine 3.23.8 · arm64`).
- [x] `/etc/os-release` identifies Alpine.
- [x] `apk update && apk add bash` succeeds (12.4 MiB / 20 packages).
- [x] BusyBox `wget https` succeeds (100% of `https://example.com` over TLS).
- [x] PTY interaction, resize, Ctrl/Alt key bar, and multiple tabs work
  (`stty size` followed the IME state; Ctrl produced `^C`; Alt+b/Alt+d edited
  the line; `+` opened a second tab).
- [x] Shell tool cancel, timeout, and large output work. Executed through the
  Dart shell tool on the device via a VM-service evaluation: exit codes,
  stderr, cwd `/workspace`, 1 s timeout, cancel, and a 1.29 MB stream all
  behaved as specified. Truncation/spill to `/chat/outputs/` is covered by
  `test/workspace_shell_test.dart`.
- [ ] A fresh offline install can open a terminal and run shell tools.
  未验证 (Phase 2).
- [x] After enabling network, `apk add git python3` succeeds
  (`OK: 66.1 MiB in 45 packages`; `git version 2.52.1`,
  `Python 3.12.16`).
- [ ] Each split APK grows by only about 4 MB. 未验证 (Phase 2).
- [ ] An old Ubuntu install is untouched and its files remain; the removal
  prompt works. 未验证 (Phase 3; no pre-existing Ubuntu tree on the test
  device).
- [ ] Workspace files survive the upgrade. 未验证 (Phase 3).
- [ ] Full backups do not contain `environment/`. 未验证 (Phase 3).
- [ ] Android 15 / 16 KB-page devices can load proot and the PTY library.
  未验证 (only Android 12 was available).

## Phase 1 device verification

Verified 2026-12-09 on `DCO-AL00`, serial `BLT0222A26018552`.

- Environment page installed the pinned Alpine 3.23.8 rootfs into
  `app_flutter/environment/alpine/rootfs` and reported it ready.
- The first install exposed a real-device bug: `bin/sh` and `bin/busybox` are
  symlinks in the Alpine rootfs, and `File.exists()` does not follow
  guest-absolute symlinks, so the runtime claimed the shell was missing.
  `AndroidProotRuntime` now resolves guest symlinks inside the rootfs
  (`guestFileExists`), covered by the `guest symlinks resolve inside the
  rootfs` test and fixed in commit `8d17e91`.
- Terminal: `apk add bash`, `echo HELLO`, `bash --version`
  (`5.3.3(1)-release (aarch64-alpine-linux-musl)`), and the HTTPS `wget` all
  succeeded in one session.
- The soft-key bar was exercised with the real UI, not by injecting bytes:
  `stty size` returned `31 49` with the IME open and `54 49` after hiding it,
  Ctrl delivered `^C`, Alt+b moved the cursor, and Alt+d deleted a word.
- No AI provider is configured on the debug install, so the agent shell-tool
  path was driven by evaluating an expression in the app isolate through the
  VM service while the app ran under `flutter run`. Temporary probe files were
  deleted and never committed.

## Rollback

- Phase 1 can be reverted without touching the legacy Ubuntu tree.
- Phase 2 can be reverted to the online installer while leaving the extracted
  Alpine tree in place.
- The old Ubuntu tree is never removed by an upgrade.
- If the pseudo-`.so` packaging fails, the fallback is ABI-specific assets with
  native AssetManager extraction; the rest of the installer contract stays the
  same.

## Status

Updated 2026-12-09.

- The pre-existing working tree was committed locally before this migration
  started.
- Phase 1 is implemented: pinned Alpine 3.23.8, the separate
  `environment/alpine` layout, generic distro/codename/mirror patch arguments,
  Alpine `/etc/apk/repositories`, certificate PEM handling, and BusyBox-ash
  compatible shell evaluation.
- Automated verification passed: targeted workspace tests (40/40), Flutter
  analysis, Kotlin debug compilation, and a release split-APK build
  (armeabi-v7a 12.6 MB, arm64-v8a 12.8 MB, x86_64 13.0 MB).
- The full Flutter test run still has two Windows-only path failures caused by
  the temporary directory's 8.3 short-name form (`ADMINI~1` versus
  `Administrator`). They are unrelated to the workspace changes.
- Phase 1 is verified on a real device: online install, `apk add bash git
  python3`, HTTPS wget, PTY interaction/resize/soft keys/tabs, and the shell
  tool's exec/timeout/cancel/large-output paths all passed. The one bug found
  on device (guest symlink probing) was fixed and committed before this status
  update.
- Phase 2 is unblocked. Everything in it is still 未验证 until the bundled
  archive is built, installed, and exercised on a device.
