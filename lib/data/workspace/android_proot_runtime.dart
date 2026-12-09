import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:path/path.dart' as p;

import 'app_dirs.dart';
import 'workspace_channel.dart';
import 'workspace_paths.dart';
import 'workspace_runtime.dart';

/// proot. Executes commands in a downloaded Linux tree without root.
///
/// Every command is a separate process, so a cancelled command kills exactly
/// what it started. [isCancelled] is re-checked natively after the platform call
/// returns, which is the only point where a cancel can still stop the exec
/// instead of racing it.
class AndroidProotRuntime implements WorkspaceStdioRuntime {
  AndroidProotRuntime(this.channel,
      {required this.envDir,
      required this.tmpDir,
      String? rootfsDir,
      this.extraMounts = const [],
      this.prootArguments = const [],
      this.shell})
      : _rootfsDir = rootfsDir;
  final WorkspaceChannel channel;

  /// `<appDocuments>/environment`. The rootfs lives in a subdirectory of it.
  final String envDir;
  final String tmpDir;
  final String? _rootfsDir;

  /// External mounts, once M3 wires them up. Empty now, which means the four
  /// built-in zones and nothing else.
  final List<Mount> extraMounts;

  final List<String> prootArguments;
  final String? shell;

  String get rootfsDir => _rootfsDir ?? p.join(envDir, 'alpine', 'rootfs');

  @override
  bool get supportsPty => true;

  @override
  bool get supportsSystemTerminal => false;

  @override
  Future<RuntimeStatus> status() async {
    final probe = await channel.probe();
    if (!probe.ready) {
      return RuntimeStatus(
          ready: false,
          engine: 'proot',
          reason:
              probe.reason.isEmpty ? 'proot is not available' : probe.reason,
          abi: probe.abi);
    }
    final dir = Directory(rootfsDir);
    if (!await dir.exists()) {
      return const RuntimeStatus(
          ready: false,
          engine: 'proot',
          reason: 'no Linux environment is installed');
    }
    // an arm64 rootfs beside 32-bit proot produces exec format errors that look
    // like a broken binary, so the architecture is checked before anything runs
    final marker = File(EnvironmentDirs.versionMarker(rootfsDir));
    final fields = await marker.exists()
        ? (await marker.readAsString()).trim().split(' ')
        : const <String>[];
    if (!validateInstalledArchitecture(rootfsDir, probe.abi)) {
      return RuntimeStatus(
          ready: false,
          engine: 'proot',
          abi: probe.abi,
          reason: 'the installed environment is for a different architecture');
    }
    // /bin/sh present and executable. A rootfs that unpacked but did not
    // populate is worse than one that is missing, because it fails on use
    if (!await guestFileExists(rootfsDir, 'bin/sh')) {
      return const RuntimeStatus(
          ready: false,
          engine: 'proot',
          reason: 'the installed environment has no shell');
    }
    return RuntimeStatus(
      ready: true,
      engine: 'proot',
      abi: probe.abi,
      rootfsDir: rootfsDir,
      distro: fields.isNotEmpty ? fields[0] : '',
      version: fields.length > 1 ? fields[1] : '',
    );
  }

  /// The architecture a rootfs was built for, read from the marker file the
  /// installer writes. Empty when the marker is missing, which means an install
  /// that predates it or one that failed partway.
  static String installedArchitecture(String rootfsDir) {
    final f = File(p.join(rootfsDir, '.paradise-version'));
    if (!f.existsSync()) return '';
    final fields =
        f.readAsLinesSync().firstOrNull?.split(' ') ?? const <String>[];
    return fields.length > 2 ? fields[2] : '';
  }

  static bool validateInstalledArchitecture(String rootfsDir, String abi) {
    final want = rootfsArchForAbi(abi);
    if (want == null) return false;
    final have = installedArchitecture(rootfsDir);
    // no marker means an old or interrupted install. refusing to run it is the
    // safe answer, and it is the installer's job to notice and replace it
    if (have.isEmpty) return false;
    return have == want;
  }

  /// Whether a guest path is a regular file, resolving symlinks inside the
  /// rootfs rather than against Android's `/`.
  ///
  /// Alpine's `/bin/sh` is a symlink to `/bin/busybox`. A plain
  /// `File(rootfs/bin/sh).exists()` follows that absolute target on the host,
  /// where it does not exist, so the environment would look installed in the
  /// settings page but the terminal would refuse to open. Resolve every link
  /// the way proot will see it instead.
  static Future<bool> guestFileExists(
      String rootfsDir, String guestPath) async {
    final root = p.normalize(rootfsDir);
    var current = root;
    final pending = List<String>.of(guestPath.split('/'));
    var links = 0;
    try {
      while (pending.isNotEmpty) {
        final part = pending.removeAt(0);
        if (part.isEmpty || part == '.') continue;
        if (part == '..') {
          if (current == root) return false;
          current = p.dirname(current);
          continue;
        }
        final next = p.normalize(p.join(current, part));
        if (next != root && !p.isWithin(root, next)) return false;
        final type = await FileSystemEntity.type(next, followLinks: false);
        if (type == FileSystemEntityType.notFound) return false;
        if (type != FileSystemEntityType.link) {
          current = next;
          continue;
        }
        if (++links > 40) return false;
        final target = await Link(next).target();
        if (target.startsWith('/') || p.isAbsolute(target)) {
          current = root;
        } else {
          current = p.dirname(next);
        }
        final targetParts =
            target.split('/').where((e) => e.isNotEmpty).toList();
        pending.insertAll(0, targetParts);
      }
      return await FileSystemEntity.type(current, followLinks: false) ==
          FileSystemEntityType.file;
    } on FileSystemException {
      return false;
    }
  }

  /// The guest architecture for a device ABI, or null when the ABI is one this
  /// runtime has no proot for.
  static String? rootfsArchForAbi(String abi) => switch (abi) {
        'armeabi-v7a' || 'armhf' => 'armhf',
        'arm64-v8a' || 'arm64' => 'arm64',
        'x86_64' || 'amd64' => 'amd64',
        _ => null,
      };

  @override
  Stream<CommandEvent> run(CommandRequest request) async* {
    final streams = await execStream(request);
    yield* streams.events;
  }

  /// Starts the command and returns both of its streams.
  ///
  /// Split out of [run] because the terminal needs the output stream and the
  /// tool layer only wants the exit, and neither should have to filter out the
  /// other's half.
  @override
  Future<({Stream<CommandEvent> events, Stream<CommandOutput> output})>
      execStream(CommandRequest request) async {
    await _ensureZoneDirs(request.mounts);
    return channel.exec(request);
  }

  @override
  Future<bool> cancel(String runId) => channel.cancel(runId);

  @override
  Future<void> writeStdin(String runId, Uint8List data) =>
      channel.writeStdin(runId, data);

  @override
  Future<PtySession?> openPty({
    required String sessionId,
    required List<Mount> mounts,
    required String cwd,
    required Map<String, String> env,
    int cols = 80,
    int rows = 24,
    List<String> prootArguments = const [],
    String? shell,
  }) async {
    // a uuid rather than a counter: the native session map outlives the Dart
    // isolate across a hot restart, and a counter would collide on the second
    // run of the app in development
    final id = sessionId.isEmpty
        ? 'pty-${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}'
        : sessionId;
    final workspaceMount = mounts
        .where((m) =>
            m.guest == WorkspacePaths.guestWorkspace &&
            m.host != null &&
            m.host!.isNotEmpty)
        .firstOrNull;
    final userMounts = [
      for (final mount in mounts)
        if (mount != workspaceMount) mount
    ];
    final binds = [
      ...zoneMounts(workspaceHost: workspaceMount?.host),
      ...extraMounts,
      ...userMounts
    ];
    await _ensureZoneDirs(binds);
    final session = ChannelPtySession(channel: channel, sessionId: id);
    try {
      await channel.ptyOpen(
        sessionId: id,
        rootfsDir: rootfsDir,
        tmpDir: tmpDir,
        mounts: binds,
        cwd: cwd,
        env: env,
        cols: cols,
        rows: rows,
        prootArguments:
            prootArguments.isEmpty ? this.prootArguments : prootArguments,
        shell: shell ?? this.shell,
      );
    } catch (_) {
      await session.close().onError((_, __) {});
      rethrow;
    }
    return session;
  }

  @override
  Future<void> dispose() async {}

  @override
  Future<void> revealInFileManager(String hostPath) async =>
      throw UnsupportedError(
          'there is no file manager for an app-private directory');

  /// The four built-in zones bound into every command.
  ///
  /// The mounts are writable at the proot level: proot's -b has no read-only
  /// flag. A read-only preference is enforced by the file tools and by the write
  /// guards, and a shell program is not isolated from anything it can already
  /// see.
  List<Mount> zoneMounts(
          {String? workspaceHost,
          String? chatHost,
          String? skillsHost,
          String? tmpHost}) =>
      [
        Mount(
            host: workspaceHost ?? rootfsDir,
            guest: WorkspacePaths.guestWorkspace),
        Mount(
            host: chatHost ?? p.join(envDir, 'sessions'),
            guest: WorkspacePaths.guestChat),
        Mount(
            host: skillsHost ?? p.join(envDir, 'skills'),
            guest: WorkspacePaths.guestSkills),
        Mount(host: tmpHost ?? tmpDir, guest: WorkspacePaths.guestTmp),
      ];

  /// Creates the zone roots the binds above name. proot aborts on a bind whose
  /// host side is absent, so this runs before every exec and pty rather than
  /// only at startup: a failed install cleanup can remove them mid session.
  Future<void> _ensureZoneDirs(List<Mount> mounts) async {
    const zones = {
      WorkspacePaths.guestWorkspace,
      WorkspacePaths.guestChat,
      WorkspacePaths.guestSkills,
      WorkspacePaths.guestTmp,
    };
    final hosts = {
      for (final mount in mounts)
        if (zones.contains(mount.guest) &&
            mount.host != null &&
            mount.host!.isNotEmpty)
          mount.host!,
    };
    for (final host in hosts) {
      final dir = Directory(host);
      if (await dir.exists()) continue;
      if (p.equals(host, rootfsDir)) {
        throw FileSystemException(
            'the Linux environment is not installed', host);
      }
      await dir.create(recursive: true);
    }
  }
}

/// A PTY over the channel.
///
/// Output is buffered until the first listener arrives and nothing is lost while
/// it waits. That window is not theoretical: the shell prints its prompt within
/// milliseconds of the fork, which happens inside the open call, and the caller
/// only gets to subscribe after that call returns.
class ChannelPtySession implements PtySession {
  ChannelPtySession({required this.channel, required this.sessionId}) {
    _sub = channel.ptyEvents(sessionId).listen((event) {
      switch ('${event['type']}') {
        case 'pty':
          final data = event['data'];
          if (data is Uint8List) {
            _add(data);
          } else if (data is List) {
            _add(Uint8List.fromList(data.cast<int>()));
          }
        case 'ptyExit':
          final code = (event['exitCode'] as num?)?.toInt() ??
              int.tryParse('${event['exitCode']}') ??
              -1;
          if (!_exit.isCompleted) _exit.complete(code);
          unawaited(_detach());
      }
    }, onError: (Object error, StackTrace stack) {
      if (!_exit.isCompleted) _exit.completeError(error, stack);
    });
  }

  final WorkspaceChannel channel;
  final String sessionId;

  /// Single subscription on purpose: it gives [onListen] a place to flush the
  /// bytes that arrived before the terminal was ready for them.
  late final StreamController<Uint8List> _output = StreamController<Uint8List>(
    onListen: _flushPending,
  );

  /// Held only while nothing is listening, and only until the first one arrives.
  final List<Uint8List> _pending = [];
  late final StreamSubscription<dynamic> _sub;
  final _exit = Completer<int>();
  bool _detached = false;

  void _add(Uint8List bytes) {
    if (_output.isClosed) return;
    if (_output.hasListener) {
      _output.add(bytes);
      return;
    }
    // a session that is never listened to must not grow without bound
    if (_pending.length < 64) {
      _pending.add(bytes);
    } else {
      _pending[_pending.length - 1] = bytes;
    }
  }

  void _flushPending() {
    if (_pending.isEmpty || _output.isClosed) return;
    final buffered = List<Uint8List>.of(_pending);
    _pending.clear();
    // deferred: onListen runs while the controller is still attaching, and
    // adding to it there would throw "Cannot fire new event" downstream
    scheduleMicrotask(() {
      if (_output.isClosed) return;
      for (final b in buffered) {
        _output.add(b);
      }
    });
  }

  @override
  Stream<Uint8List> get output => _output.stream;

  @override
  Future<int> get exitCode => _exit.future;

  @override
  Future<void> write(Uint8List data) async {
    if (data.isEmpty) return;
    await channel.ptyWrite(sessionId, data);
  }

  @override
  Future<void> resize(int cols, int rows) async {
    await channel.ptyResize(sessionId, cols, rows);
  }

  @override
  Future<void> close() async {
    try {
      if (!_exit.isCompleted) await channel.ptyClose(sessionId);
    } finally {
      if (!_exit.isCompleted) _exit.complete(-1);
      await _detach();
    }
  }

  Future<void> _detach() async {
    if (_detached) return;
    _detached = true;
    try {
      await _sub.cancel();
    } finally {
      unawaited(_output.close());
    }
  }
}

/// The environment directory layout, created on demand.
///
/// Alpine lives below `<envDir>/alpine` so the pre-Alpine Ubuntu tree can stay
/// at `<envDir>/rootfs` without ever being overwritten. `staging/rootfs` is
/// where an install unpacks before it is swapped in. `downloads` is the old
/// online-install cache; nothing writes it any more and reset deletes it.
class EnvironmentDirs {
  const EnvironmentDirs(this.root);
  final String root;

  String get alpineRoot => p.join(root, 'alpine');
  String get rootfs => p.join(alpineRoot, 'rootfs');
  String get stagingRoot => p.join(alpineRoot, 'staging');
  String get stagingRootfs => p.join(stagingRoot, 'rootfs');
  String get downloads => p.join(alpineRoot, 'downloads');
  String get previousRootfs => p.join(alpineRoot, 'previous-rootfs');
  String get tmp => p.join(root, 'tmp');

  /// Pre-Alpine locations. They are read for the migration notice and removed
  /// only after an explicit user action.
  String get legacyRootfs => p.join(root, 'rootfs');
  String get legacyPreviousRootfs => p.join(root, 'previous-rootfs');
  String get legacyDownloads => p.join(root, 'downloads');
  String get legacyStaging => p.join(root, 'staging');

  /// The two zone roots [AndroidProotRuntime.zoneMounts] binds as /chat and
  /// /skills. They have to exist before the first command: proot refuses a
  /// bind whose host side is missing, and it does so before the guest shell
  /// runs, so the terminal comes up blank with no error anywhere.
  String get sessions => p.join(root, 'sessions');
  String get skills => p.join(root, 'skills');

  /// Written inside the rootfs so it moves with the tree. A marker beside the
  /// directory would survive a rollback and describe a rootfs that is gone.
  static String versionMarker(String rootfsDir) =>
      p.join(rootfsDir, '.paradise-version');

  Future<void> ensure() async {
    for (final d in [root, alpineRoot, downloads, tmp, sessions, skills]) {
      final dir = Directory(d);
      if (!await dir.exists()) await dir.create(recursive: true);
    }
  }

  Future<void> _migrateLegacyLayout() async {
    final legacy = p.join(root, 'environment');
    Future<FileSystemEntityType> typeOf(String path) =>
        FileSystemEntity.type(path, followLinks: false);

    if (await typeOf(legacy) != FileSystemEntityType.directory) return;
    for (final installed in [
      rootfs,
      previousRootfs,
      legacyRootfs,
      legacyPreviousRootfs,
      tmp
    ]) {
      if (await typeOf(installed) != FileSystemEntityType.notFound) return;
    }

    final live = p.join(legacy, 'rootfs');
    final install = await typeOf(live) == FileSystemEntityType.directory
        ? legacyRootfs
        : legacyPreviousRootfs;
    for (final target in [
      legacyDownloads,
      sessions,
      skills,
      p.join(root, 'staging'),
      install
    ]) {
      final source = p.join(legacy, p.basename(target));
      if (await typeOf(source) == FileSystemEntityType.directory &&
          await typeOf(target) == FileSystemEntityType.notFound) {
        await Directory(source).rename(target);
      }
    }
  }
}

/// Where the environment lives, and whether it is usable.
class WorkspaceEnvironment {
  WorkspaceEnvironment(
      {required this.dirs,
      required this.channel,
      this.prootArguments = const [],
      this.shell});
  final EnvironmentDirs dirs;
  final WorkspaceChannel channel;
  final List<String> prootArguments;
  final String? shell;

  AndroidProotRuntime runtime() => AndroidProotRuntime(channel,
      envDir: dirs.root,
      tmpDir: dirs.tmp,
      rootfsDir: dirs.rootfs,
      prootArguments: prootArguments,
      shell: shell);

  /// Builds the environment under the app documents directory.
  ///
  /// Async because the documents dir is not known until path_provider answers.
  /// Making this synchronous would mean caching a path that a restore-from-
  /// backup can move.
  static Future<WorkspaceEnvironment> create(WorkspaceChannel channel) async {
    final dirs = EnvironmentDirs((await AppDirs.environment()).path);
    await dirs._migrateLegacyLayout();
    return WorkspaceEnvironment(dirs: dirs, channel: channel);
  }
}
