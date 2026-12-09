import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/workspace/android_proot_runtime.dart';
import 'package:paradise/data/workspace/environment_installer.dart';
import 'package:paradise/data/workspace/workspace_channel.dart';
import 'package:paradise/data/workspace/workspace_runtime.dart';
import 'package:path/path.dart' as p;

import 'fake_paths.dart';

void main() {
  late Directory docs;
  late EnvironmentDirs canonical;
  late EnvironmentDirs legacy;

  setUp(() async {
    docs = await useTempDocsDir('ws_environment');
    canonical = EnvironmentDirs(p.join(docs.path, 'environment'));
    legacy = EnvironmentDirs(p.join(canonical.root, 'environment'));
    addTearDown(() => docs.delete(recursive: true));
  });

  Future<void> putMarker(String rootfs, String text) async {
    await Directory(rootfs).create(recursive: true);
    await File(EnvironmentDirs.versionMarker(rootfs)).writeAsString(text);
  }

  test('fresh installs share a single environment directory', () async {
    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    expect(environment.dirs.root, canonical.root);
    expect(environment.runtime().rootfsDir,
        p.join(docs.path, 'environment', 'alpine', 'rootfs'));
    expect(await Directory(legacy.root).exists(), isFalse);
  });

  test('guest symlinks resolve inside the rootfs', () async {
    final root = await Directory(p.join(docs.path, 'link-root')).create();
    await Directory(p.join(root.path, 'bin')).create();
    await Directory(p.join(root.path, 'etc')).create();
    await File(p.join(root.path, 'bin', 'busybox')).writeAsString('busybox');
    await File(p.join(root.path, 'etc', 'passwd')).writeAsString('root');
    try {
      await Link(p.join(root.path, 'bin', 'sh')).create('/bin/busybox');
      await Link(p.join(root.path, 'bin', 'passwd')).create('/etc/passwd');
      await Link(p.join(root.path, 'bin', 'escape'))
          .create('../../../etc/passwd');
    } on FileSystemException {
      // Windows without symlink privilege cannot exercise this path.
      return;
    } on UnsupportedError {
      return;
    }

    // Absolute targets resolve against the rootfs, not against Android's `/`.
    expect(
        await AndroidProotRuntime.guestFileExists(root.path, 'bin/sh'), isTrue);
    expect(await AndroidProotRuntime.guestFileExists(root.path, 'bin/passwd'),
        isTrue);
    expect(await AndroidProotRuntime.guestFileExists(root.path, 'bin/busybox'),
        isTrue);
    expect(await AndroidProotRuntime.guestFileExists(root.path, 'bin/missing'),
        isFalse);
    // A link that climbs out of the rootfs is rejected even when the target
    // exists on the host.
    expect(await AndroidProotRuntime.guestFileExists(root.path, 'bin/escape'),
        isFalse);
  });

  test(
      'an existing installation and partial download move to the legacy layout',
      () async {
    await putMarker(legacy.legacyRootfs, 'ubuntu 24.04 arm64 noble');
    await Directory(legacy.legacyDownloads).create(recursive: true);
    await File(p.join(legacy.legacyDownloads, 'image.part'))
        .writeAsString('partial');

    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    final marker =
        File(EnvironmentDirs.versionMarker(environment.dirs.legacyRootfs));
    expect(environment.dirs.root, canonical.root);
    expect(await marker.readAsString(), 'ubuntu 24.04 arm64 noble');
    expect(
        await File(p.join(environment.dirs.legacyDownloads, 'image.part'))
            .readAsString(),
        'partial');
    expect(await Directory(legacy.legacyRootfs).exists(), isFalse);
  });

  test('an interrupted legacy replacement stays in the legacy layout',
      () async {
    await putMarker(legacy.legacyPreviousRootfs, 'ubuntu 24.04 arm64 noble');

    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    final installer = EnvironmentInstaller(
        channel: environment.channel, dirs: environment.dirs);
    addTearDown(installer.dispose);
    await installer.recoverInterrupted();

    expect(environment.dirs.root, canonical.root);
    expect(
        await File(
                EnvironmentDirs.versionMarker(canonical.legacyPreviousRootfs))
            .readAsString(),
        'ubuntu 24.04 arm64 noble');
    expect(await Directory(canonical.rootfs).exists(), isFalse);
  });

  test('a canonical installation is not overwritten by the legacy layout',
      () async {
    await putMarker(canonical.rootfs, 'canonical');
    await putMarker(legacy.legacyRootfs, 'legacy');

    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    expect(
        await File(EnvironmentDirs.versionMarker(environment.dirs.rootfs))
            .readAsString(),
        'canonical');
    expect(
        await File(EnvironmentDirs.versionMarker(legacy.legacyRootfs))
            .readAsString(),
        'legacy');
  });

  test('the rootfs file name uses the archive format', () {
    final image = rootfsCatalog.single;
    expect(image.fileName, 'rootfs.tar.gz');
    expect(image.cacheName, '${image.id}.tar.gz');
    expect(image.distro, 'alpine');
    expect(image.version, '3.23.8');
    expect(image.codename, 'v3.23');
    expect(image.urls.keys, containsAll(['armhf', 'arm64', 'amd64']));
    expect(image.urls['armhf'], contains('/armv7/'));
    expect(image.sha256['arm64'],
        '3f1bd6811370264cc363bb991ff15ac67621b239ea6e25ff2eb22af3d0641473');
  });

  test('a PTY can close before its output is listened to', () async {
    final channel = _PtyCloseChannel();
    final session = ChannelPtySession(channel: channel, sessionId: 'test-pty');
    await session.close().timeout(const Duration(seconds: 2));
    expect(await session.exitCode, -1);
    expect(channel.closes, 1);
  });

  for (final fails in [false, true]) {
    test(
        'repair holds native busy until ${fails ? 'patch failure' : 'completion'}',
        () async {
      await putMarker(canonical.rootfs, 'alpine 3.23.8 arm64 v3.23');
      final channel = _RepairChannel(fails: fails);
      final installer = EnvironmentInstaller(channel: channel, dirs: canonical);
      addTearDown(installer.dispose);

      final repair = installer.repair('arm64');
      if (fails) {
        await expectLater(repair, throwsA(isA<WorkspaceChannelException>()));
      } else {
        await repair;
        expect(installer.state.phase, EnvPhase.ready);
      }
      expect(channel.calls, [
        'busy:true',
        'screen:true',
        'patch:alpine:v3.23:$defaultAlpineMirror',
        'busy:false',
        'screen:false'
      ]);
    });
  }
}

class _PtyCloseChannel extends WorkspaceChannel {
  int closes = 0;

  @override
  Stream<Map<dynamic, dynamic>> ptyEvents(String sessionId) =>
      const Stream.empty();

  @override
  Future<void> ptyClose(String sessionId) async {
    closes++;
  }
}

class _RepairChannel extends WorkspaceChannel {
  _RepairChannel({required this.fails});

  final bool fails;
  final calls = <String>[];

  @override
  Future<RuntimeStatus> probe() async =>
      const RuntimeStatus(ready: true, abi: 'arm64-v8a');

  @override
  Future<void> setEnvironmentBusy(bool busy) async {
    calls.add('busy:$busy');
  }

  @override
  Future<void> keepScreenOn(bool enabled) async {
    calls.add('screen:$enabled');
  }

  @override
  Future<void> patchRootfs({
    required String rootfsDir,
    required String arch,
    required String distro,
    String codename = '',
    String? packageMirrorBaseUrl,
    List<String> dnsServers = const [],
    String hostname = '',
  }) async {
    calls.add('patch:$distro:$codename:$packageMirrorBaseUrl');
    if (fails)
      throw WorkspaceChannelException(
          EnvError.patchFailed, 'test patch failure');
  }
}
