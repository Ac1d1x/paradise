# Alpine Runtime Migration Plan

This is the concrete execution plan for replacing the downloaded Ubuntu rootfs
with a pinned Alpine minirootfs. This document records the decisions made after
checking the current tree, and it is the whole record: the earlier brief it was
written against lived in `docs/codex/*_guide.md`, which `.git/info/exclude`
keeps out of the repository on purpose. Pointing a committed document at an
uncommitted one only ever produced a dead link, so the decisions that mattered
are restated below instead of referenced.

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

Implemented and verified on 2026-12-09; see "Phase 2 device verification".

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

Implemented and verified on 2026-12-09; see "Phase 3 device verification".

### Phase 4: model guidance

- State that the shell is Alpine with musl and BusyBox.
- State that the package manager is `apk`, not `apt`.
- Recommend `apk add --no-cache <package>` when a tool is missing.
- Mention BusyBox/GNU flag differences and bash availability.
- Update the shell tool description and all three ARB files.

Implemented and covered by automated tests on 2026-12-09; see
"Phase 4 verification".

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
- [x] A fresh offline install can open a terminal. The release APK installed
  with Wi-Fi and mobile data disabled, then the debug build's terminal ran
  `uname -a`, `apk --version`, and `apk add --no-cache bash`.
- [ ] The shell tool (not the PTY) runs against the bundled tree. 未验证
  (Phase 2). The shell-tool path is unchanged and was verified in Phase 1, but
  it was not re-run after the offline install.
- [x] After enabling network, `apk add git python3` succeeds
  (`OK: 66.1 MiB in 45 packages`; `git version 2.52.1`,
  `Python 3.12.16`).
- [x] Each split APK grows by only about 4 MB. Measured growth is the archive
  size: armeabi-v7a +3.0 MiB, arm64-v8a +3.8 MiB, x86_64 +3.5 MiB.
- [x] An old Ubuntu install is untouched and its files remain; the removal
  prompt works. Verified with a synthetic legacy `environment/downloads`
  directory, because the test device had no pre-existing Ubuntu tree: the
  "旧版 Ubuntu 环境" card appeared, the delete action required typing
  `delete`, and only the legacy directory was removed while
  `environment/alpine/rootfs` stayed intact.
- [ ] Workspace files survive the upgrade. 未验证 (Phase 3).
- [ ] Full backups do not contain `environment/`. Covered by
  `test/full_backup_test.dart`, but not exercised with a device-side backup.
  未验证.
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

## Phase 2 device verification

Verified 2026-12-09 on the same `DCO-AL00`, serial `BLT0222A26018552`.

- Automated checks: `flutter analyze --no-pub --no-fatal-infos` reported no
  errors or warnings (only pre-existing info-level lints elsewhere),
  `test/workspace_environment_test.dart` passed 13/13, and the environment plus
  shell suites passed 41/41.
- Release split APKs were built and inspected. The archive hash inside each
  APK matches the pinned table:

  | ABI | APK bytes | `libalpine_rootfs.so` sha256 |
  | --- | --- | --- |
  | `armeabi-v7a` | 16,382,280 | `ef53a3a88f1a4d1ff7c3487b2d388ad55b192e3d59cb250e2e24731422a58c5c` |
  | `arm64-v8a` | 17,419,848 | `3f1bd6811370264cc363bb991ff15ac67621b239ea6e25ff2eb22af3d0641473` |
  | `x86_64` | 17,324,642 | `56e2810205c17a5dff78cdd7b2c2af4ccdef16f18d765d5bb0f527438b136676` |

  `aapt2 dump xmltree` reports `extractNativeLibs=true`, so the pseudo-`.so`
  is a real file in `nativeLibraryDir` rather than a compressed asset.
- Offline install: after `pm clear`, Wi-Fi and mobile data were disabled and
  the `arm64-v8a` release APK was installed. The onboarding install completed
  from the bundled archive with no network and the environment card read
  "环境已就绪".
- The release build is not debuggable, so it was replaced with a debug build
  (`install -r -d`, preserving app data) to inspect the installed tree and
  drive the terminal. `run-as fan.x0.para` showed the marker
  `alpine 3.23.8 arm64 v3.23`, `bin/sh -> /bin/busybox`, an executable
  919,304-byte BusyBox, the Aliyun `v3.23/main` and `v3.23/community`
  repositories, and `VERSION_ID=3.23.8` in `/etc/os-release`.
- PTY smoke on the bundled tree: `uname -a` reported an `aarch64` guest,
  `apk --version` reported `apk-tools 3.0.9-r0`, and after re-enabling network
  `apk add --no-cache bash` finished `OK: 12.4 MiB in 20 packages`;
  `bash --version` reported `5.3.3(1)-release (aarch64-alpine-linux-musl)`.
- Not re-run against the bundled tree: the non-PTY shell tool's exec, timeout,
  cancel, and large-output paths. They are unchanged from Phase 1, where they
  passed on device, and are covered by `test/workspace_shell_test.dart`.

## Phase 3 device verification

Verified 2026-12-09 on the same `DCO-AL00`, serial `BLT0222A26018552`.

- Automated checks: `flutter analyze --no-pub --no-fatal-infos` reported no
  errors or warnings, and the full-backup plus environment plus shell suites
  passed 54/54. The new tests cover concurrent `ensureEnvironment()` callers,
  the environment being absent from a full snapshot, bundled-archive install
  failure modes, and the existing shell-tool table.
- The debug APK was rebuilt with all three ABIs and all three bundled archives.
  After `pm clear`, Wi-Fi and mobile data were disabled and onboarding was
  completed without any install step.
- The workspace list's terminal action opened directly on
  `localhost:/workspace#`, with no download or progress card. This is the
  `ensureEnvironment()` path preparing the bundled tree on first use.
- On a second fresh run, opening the environment page before the terminal did
  the same: the page went from empty to `已就绪 Alpine 3.23.8 · arm64` without
  the user tapping install, and `run-as` showed the `rootfs`, `staging`, and
  `downloads` directories created under `environment/alpine`.
- Inside that terminal, `uname -a` reported `aarch64 Linux` and
  `cat /etc/os-release` reported `NAME="Alpine Linux"`,
  `VERSION_ID=3.23.8`, and `PRETTY_NAME="Alpine Linux v3.23"`.
- `run-as fan.x0.para` confirmed
  `app_flutter/environment/alpine/rootfs/.paradise-version` contains
  `alpine 3.23.8 arm64 v3.23`, and `/etc/apk/repositories` contains the pinned
  Aliyun `v3.23/main` and `v3.23/community` repositories.
- The environment page showed `已就绪 Alpine 3.23.8 · arm64` and no legacy
  card on fresh data. After creating a synthetic legacy
  `app_flutter/environment/downloads` directory, the "旧版 Ubuntu 环境" card
  appeared with keep/remove actions; removal required typing `delete` and left
  the Alpine tree untouched.
- `tool/format_arb.py` was not run. In this checkout it rewrites the whole ARB
  file instead of matching the checked-in multi-line layout, so the new keys
  were added by hand in the existing style and `flutter gen-l10n` regenerated
  the outputs. The generated files are in sync; this is the one place the
  migration guide's suggested command conflicts with the checked-in layout.
- Not verified on device: a real upgrade from an old Ubuntu install, workspace
  files surviving such an upgrade, and a full backup made after the migration.
  The full-backup exclusion is covered by `test/full_backup_test.dart` only.

## Phase 4 verification

Implemented 2026-12-09.

- `WorkspaceTools.promptFragment` now tells the model the shell is Alpine
  Linux with musl libc and BusyBox, to use `apk` rather than `apt`, to install
  missing tools with `apk add --no-cache <package>`, that BusyBox flags differ
  from GNU, and that bash is not preinstalled.
- The `shell` tool description carries the same facts alongside the
  `/workspace` mount, so the guidance reaches the model even when it reads the
  tool spec rather than the prompt fragment.
- `wsToolDescShell` now names Alpine in all three ARB files, and the generated
  localizations were regenerated.
- Automated checks: `flutter analyze --no-pub --no-fatal-infos` reported no
  errors or warnings (156 pre-existing info lints), and the full-backup,
  environment, and shell suites passed 54/54. `test/workspace_shell_test.dart`
  asserts the prompt and tool description contain Alpine, `apk add --no-cache`,
  BusyBox, and "not apt".
- Checked the guest environment while making the prompt change:
  `WorkspaceTools.guestEnv` exports `HOME`, `PATH`, `LANG`, `TERM`, `PAGER`,
  and `NO_COLOR`; `ProotCommand` selects `/bin/bash` when it is installed and
  executable, otherwise `/bin/sh` (BusyBox ash). No code change was needed.
- A final split-APK build after Phases 3-4 produced armeabi-v7a 16,380,580 B,
  arm64-v8a 17,420,296 B, and x86_64 17,323,854 B. Each APK still contains the
  pinned `libalpine_rootfs.so` hash, and the sizes differ from the Phase 2
  build by less than 2 KB.
- Full `flutter test --no-pub`: 1052 passed, 3 skipped, 2 failed. Both failures
  are the pre-existing `test/workspace_paths_test.dart` Windows short-path
  mismatch (`ADMINI~1` in the expected value versus `Administrator` in the
  actual value) and are unrelated to the workspace changes.
- The rendered tools-page subtitle was checked on the device with the debug
  APK: after enabling the workspace file tools, Settings -> AI 回复 -> 工具、
  MCP 服务器与权限 -> 内置工具 showed the `shell` row with the subtitle
  "在 Alpine Linux 里执行 shell 命令". This confirms the regenerated zh
  localization is packaged and used by the running build.
- Not verified on device: the prompt and tool description as read by a live
  model. The test device has no AI provider configured, and the changed text
  is deterministic and covered by the tests. 未验证.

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
- Phase 2 is implemented: the pinned Alpine archives are fetched by
  `tool/fetch_proot.sh`, packaged as `jniLibs/<abi>/libalpine_rootfs.so`, and
  installed by `EnvironmentInstaller.ensureBundled()`/`install()` without a
  network step. The archive is verified against the pinned sha256 before it is
  unpacked, and a missing archive reports `bundled_archive_missing` instead of
  falling back to a download.
- Phase 2 automated verification passed: Flutter analysis had no errors or
  warnings, the environment suite passed 13/13, the environment plus shell
  suites passed 41/41, and all three release split APKs contained the expected
  per-ABI archive hash with `extractNativeLibs=true`.
- Phase 2 is verified on a real device for the offline install and PTY path:
  the release APK installed with Wi-Fi and data disabled, and the debug build's
  terminal ran `uname -a`, `apk --version`, `apk add --no-cache bash`, and
  `bash --version` in the bundled tree. The non-PTY shell tool was not re-run
  against the bundled tree and remains 未验证 for Phase 2.
- Phase 3 is implemented: `WorkspaceStack.ensureEnvironment()` prepares the
  bundled tree from the terminal and the first agent tool call, onboarding no
  longer offers a download, the environment page reports preparation and shows
  a keep/remove legacy-Ubuntu card, and the full backup excludes the
  environment by path rules.
- Phase 3 automated verification passed: the full-backup, environment, and
  shell suites passed 54/54, and analysis had no errors or warnings.
- Phase 3 is verified on a real device for first-use preparation, the terminal,
  `/etc/os-release`, the pinned repositories, and the legacy keep/remove flow
  (using a synthetic legacy tree). A real upgrade from Ubuntu, workspace-file
  survival across an upgrade, and a device-side full backup remain 未验证.
- Phase 4 is implemented: the prompt fragment and shell tool description name
  Alpine/musl/BusyBox, prefer `apk` over `apt`, recommend
  `apk add --no-cache <package>`, warn about BusyBox/GNU flags, and note that
  bash is not preinstalled. The tools-page subtitle names Alpine in all three
  locales.
- Phase 4 automated verification passed (54/54 tests, analysis clean). The
  on-device tools-page subtitle is verified in the zh locale; the live-model
  prompt remains 未验证 because no AI provider is configured on the test
  device.
- Final release build after Phases 3-4: the three split APKs are within 2 KB
  of the Phase 2 sizes and still carry the pinned archive hashes. The full
  suite passed 1052 tests with 3 skipped; the only 2 failures are the
  pre-existing Windows short-path assertions in `workspace_paths_test.dart`.
