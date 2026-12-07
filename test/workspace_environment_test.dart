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
    expect(environment.runtime().rootfsDir, p.join(docs.path, 'environment', 'rootfs'));
    expect(await Directory(legacy.root).exists(), isFalse);
  });

  test('an existing installation and partial download move to the canonical layout', () async {
    await putMarker(legacy.rootfs, 'ubuntu 24.04 arm64 noble');
    await Directory(legacy.downloads).create(recursive: true);
    await File(p.join(legacy.downloads, 'image.part')).writeAsString('partial');

    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    final marker = File(EnvironmentDirs.versionMarker(environment.runtime().rootfsDir));
    expect(environment.dirs.root, canonical.root);
    expect(await marker.readAsString(), 'ubuntu 24.04 arm64 noble');
    expect(await File(p.join(environment.dirs.downloads, 'image.part')).readAsString(), 'partial');
    expect(await Directory(legacy.rootfs).exists(), isFalse);
  });

  test('the installer can recover an interrupted legacy replacement', () async {
    await putMarker(legacy.previousRootfs, 'ubuntu 24.04 arm64 noble');

    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    final installer = EnvironmentInstaller(channel: environment.channel, dirs: environment.dirs);
    addTearDown(installer.dispose);
    await installer.recoverInterrupted();

    expect(environment.dirs.root, canonical.root);
    expect(await File(EnvironmentDirs.versionMarker(canonical.rootfs)).readAsString(), 'ubuntu 24.04 arm64 noble');
  });

  test('a canonical installation is not overwritten by the legacy layout', () async {
    await putMarker(canonical.rootfs, 'canonical');
    await putMarker(legacy.rootfs, 'legacy');

    final environment = await WorkspaceEnvironment.create(WorkspaceChannel());
    expect(await File(EnvironmentDirs.versionMarker(environment.dirs.rootfs)).readAsString(), 'canonical');
    expect(await File(EnvironmentDirs.versionMarker(legacy.rootfs)).readAsString(), 'legacy');
  });

  test('the rootfs file name uses the archive format', () {
    final image = rootfsCatalog.single;
    expect(image.fileName, 'rootfs.tar.gz');
    expect(image.cacheName, '${image.id}.tar.gz');
  });

  test('a PTY can close before its output is listened to', () async {
    final channel = _PtyCloseChannel();
    final session = ChannelPtySession(channel: channel, sessionId: 'test-pty');
    await session.close().timeout(const Duration(seconds: 2));
    expect(await session.exitCode, -1);
    expect(channel.closes, 1);
  });

  for (final fails in [false, true]) {
    test('repair holds native busy until ${fails ? 'patch failure' : 'completion'}', () async {
      await putMarker(canonical.rootfs, 'ubuntu 24.04 arm64 noble');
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
      expect(channel.calls, ['busy:true', 'screen:true', 'patch:noble', 'busy:false', 'screen:false']);
    });
  }
}

class _PtyCloseChannel extends WorkspaceChannel {
  int closes = 0;

  @override
  Stream<Map<dynamic, dynamic>> ptyEvents(String sessionId) => const Stream.empty();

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
  Future<RuntimeStatus> probe() async => const RuntimeStatus(ready: true, abi: 'arm64-v8a');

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
    List<String> dnsServers = const [],
    String hostname = '',
    String? aptMirrorBaseUrl,
    String ubuntuCodename = '',
  }) async {
    calls.add('patch:$ubuntuCodename');
    if (fails) throw WorkspaceChannelException(EnvError.patchFailed, 'test patch failure');
  }
}
