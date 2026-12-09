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
complete an HTTPS `wget` before Phase 2 starts.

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

- Alpine online install succeeds.
- `/etc/os-release` identifies Alpine.
- `apk update && apk add bash` succeeds.
- BusyBox `wget https` succeeds.
- PTY interaction, resize, Ctrl/Alt key bar, and multiple tabs work.
- Shell tool cancel, timeout, and large-output truncation work.
- A fresh offline install can open a terminal and run shell tools.
- After enabling network, `apk add git python3` succeeds.
- Each split APK grows by only about 4 MB.
- An old Ubuntu install is untouched and its files remain; the removal prompt
  works.
- Workspace files survive the upgrade.
- Full backups do not contain `environment/`.
- Android 15 / 16 KB-page devices can load proot and the PTY library.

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
- Automated verification passed: targeted workspace tests, Flutter analysis,
  Kotlin debug compilation, and a release split-APK build.
- The full Flutter test run still has two Windows-only path failures caused by
  the temporary directory's 8.3 short-name form (`ADMINI~1` versus
  `Administrator`). They are unrelated to the workspace changes.
- Real-device verification has not happened. Phase 1's `apk add`, HTTPS wget,
  PTY, and shell-tool checks remain open, so Phase 2 is intentionally blocked.
