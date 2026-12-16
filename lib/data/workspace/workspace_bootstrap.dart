import 'dart:async';


import 'android_proot_runtime.dart';
import 'environment_installer.dart';
import 'workspace_channel.dart';
import 'workspace_runtime.dart';

/// Owns the channel, the installer and the one runtime.
///
/// Assembled once at startup and handed to the pages. The alternative, building
/// a runtime per tool call, would re-probe proot on every shell call and every
/// one of those probes chmods two files.
class WorkspaceStack {
  WorkspaceStack({required this.channel, required this.installer, required this.dirs});

  final WorkspaceChannel channel;
  final EnvironmentInstaller installer;
  final EnvironmentDirs dirs;

  AndroidProotRuntime? _runtime;
  Future<bool>? _preparing;

  /// Null when proot is not present, which is the flutter test case and a build
  /// made before the native side existed.
  AndroidProotRuntime runtime() => _runtime ??= AndroidProotRuntime(channel, envDir: dirs.root, tmpDir: dirs.tmp, rootfsDir: dirs.rootfs);

  /// Prepares the bundled environment for any entry point that needs it.
  ///
  /// Safe to call from the terminal, the environment page and the first agent
  /// workspace-tool use. Concurrent calls share one attempt; a ready tree is a
  /// cheap no-op, so this can sit on a per-message path without re-probing the
  /// native side every time.
  Future<bool> ensureEnvironment() {
    final pending = _preparing;
    if (pending != null) return pending;
    final future = _ensureEnvironment();
    _preparing = future;
    return future.whenComplete(() {
      if (identical(_preparing, future)) _preparing = null;
    });
  }

  Future<bool> _ensureEnvironment() async {
    if (installer.state.phase == EnvPhase.ready &&
        workspaceRuntimeProvider.lastStatus?.ready == true) {
      return true;
    }
    // A manual install already owns the UI and the staging tree. Wait for it
    // instead of racing it; if the user cancelled, report that rather than
    // immediately starting a second install behind the dialog.
    if (installer.state.busy) {
      await _waitForInstaller();
      return installer.state.phase == EnvPhase.ready;
    }
    try {
      await installer.ensureBundled();
    } catch (_) {
      // ensureBundled records the reason in installer.state; the caller reads
      // that state and the UI shows the mapped sentence.
    }
    return installer.state.phase == EnvPhase.ready;
  }

  Future<void> _waitForInstaller() {
    if (!installer.state.busy) return Future.value();
    final done = Completer<void>();
    late StreamSubscription<EnvState> sub;
    sub = installer.states.listen((s) {
      if (!s.busy && !done.isCompleted) {
        done.complete();
        sub.cancel();
      }
    }, onDone: () {
      if (!done.isCompleted) done.complete();
    });
    // Close the race between the check above and the subscription.
    if (!installer.state.busy && !done.isCompleted) {
      done.complete();
      sub.cancel();
    }
    return done.future;
  }

  /// Registers the runtime and recovers an interrupted install.
  ///
  /// Ordered: recover before register. Recovery reads the marker on disk and
  /// decides whether anything is installed, and registering first would publish
  /// a status computed against a tree that recovery is about to replace.
  Future<void> start() async {
    channel.onExtract(installer.onExtract);
    await dirs.ensure();
    await installer.refresh();
    // An install or a removal changes whether the environment-backed tools can
    // run, and the tool table reads the provider rather than the installer, so
    // the provider is re-probed whenever the install lands in a phase where
    // runnability may have moved. Progress ticks are not terminal phases and do
    // not reach here.
    installer.states
        .where((s) =>
            s.phase == EnvPhase.ready ||
            s.phase == EnvPhase.notInstalled ||
            s.phase == EnvPhase.error)
        .listen((_) => unawaited(workspaceRuntimeProvider.refresh()));
  }
}

/// The process-wide runtime provider.
///
/// A singleton because the terminal, the workspace pages and the tool layer all
/// need the same runtime, and three instances means three probes and three sets
/// of PTY sessions that cannot see each other.
final WorkspaceRuntimeProvider workspaceRuntimeProvider = WorkspaceRuntimeProvider();

/// Builds the stack and publishes it. Called once from main.
Future<WorkspaceStack> bootstrapWorkspace() async {
  final channel = WorkspaceChannel();
  final env = await WorkspaceEnvironment.create(channel);
  final stack = WorkspaceStack(channel: channel, installer: EnvironmentInstaller(channel: channel, dirs: env.dirs), dirs: env.dirs);
  await stack.start();
  workspaceRuntimeProvider.register(stack.runtime());
  // The one probe that makes the command tools exist. wsAvailable reads
  // lastStatus, and without this call it stays null for the whole process, so
  // the tool table never offers exec_command or write_stdin even on a device
  // with a fully installed environment. The terminal works regardless because it
  // probes the runtime directly.
  await workspaceRuntimeProvider.refresh();
  return stack;
}
