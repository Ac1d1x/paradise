import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:io' show FileSystemException, Platform;
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

abstract interface class Embedder {
  bool get alive;
  Future<List<double>> embed(String text,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 15)});
  Future<List<List<double>>> embedBatch(List<String> texts,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 30)});
  Future<void> unload();
}

class RecallModelInstaller {
  static const modelSha256 =
      '02bb9b466d6b40b0beee171f3ba03fd7f441d15c7d4d0ddde42e17409c376541';
  static const _channel = MethodChannel('paradise/recall_model');

  static Future<String> installBundled() async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Bundled GGUF installs run on Android');
    }
    return await _channel.invokeMethod<String>('installBundled', {
          'sha256': modelSha256,
        }) ??
        (throw StateError('Native model installer returned no path'));
  }

  static Future<bool> removeInstalled() async {
    return await _channel.invokeMethod<bool>('removeInstalled') ?? false;
  }

  static Future<bool> get isBundled async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('isBundled') ?? false;
  }
}

class NativeEmbedder implements Embedder {
  NativeEmbedder._(this._responses);

  SendPort? _commands;
  @override
  bool get alive => _commands != null;
  Future<void> _tail = Future.value();
  Future<void>? _shutdown;
  int? _address;

  void _exit(Object error) {
    _commands = null;
    _address = null;
    if (!_ready.isCompleted) _ready.completeError(error);
    for (final request in _pending.values) {
      request.completeError(error);
    }
    _pending.clear();
    _responses.close();
  }

  int _requestId = 0;
  final Map<int, Completer<Object?>> _pending = {};
  final ReceivePort _responses;
  final Completer<SendPort> _ready = Completer<SendPort>();
  late final StreamSubscription<Object?> _subscription;

  static Future<NativeEmbedder> start(String modelPath) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('Native embedder requires Android');
    }
    return _start(modelPath, _embeddingWorker);
  }

  @visibleForTesting
  static Future<NativeEmbedder> startWithWorkerForTesting(
    String modelPath,
    void Function(SendPort) worker,
  ) =>
      _start(modelPath, worker);

  static Future<NativeEmbedder> _start(
    String modelPath,
    void Function(SendPort) workerEntry,
  ) async {
    final responses = ReceivePort();
    final worker = NativeEmbedder._(responses);
    worker._subscription = responses.listen((message) {
      if (message is SendPort) {
        if (!worker._ready.isCompleted) worker._ready.complete(message);
        return;
      }
      if (message is! Map) {
        worker._exit(StateError('Embedding worker exited'));
        return;
      }
      final values = message;
      final id = values['id']! as int;
      final completer = worker._pending.remove(id);
      if (completer == null) return;
      if (values['error'] != null) {
        completer.completeError(StateError(values['error']! as String));
      } else {
        completer.complete(values['value']);
      }
    });
    try {
      final ready = worker._ready.future;
      final spawned = Isolate.spawn(workerEntry, responses.sendPort,
          onExit: responses.sendPort, onError: responses.sendPort);
      final ports =
          await Future.wait<Object>([spawned, ready], eagerError: true);
      worker._commands = ports.last as SendPort;
      final result = await worker._request('load', modelPath);
      worker._address = result as int?;
      return worker;
    } catch (_) {
      if (worker.alive) await worker.unload();
      responses.close();
      rethrow;
    }
  }

  Future<Object?> _request(String method, [Object? value]) {
    final id = ++_requestId;
    final completer = Completer<Object?>();
    final commands = _commands;
    if (commands == null) {
      return Future<Object?>.error(StateError('Embedding worker is not ready'));
    }
    _pending[id] = completer;
    commands.send({
      'id': id,
      'reply': _responses.sendPort,
      'method': method,
      'value': value
    });
    return completer.future;
  }

  @override
  Future<List<double>> embed(String text,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 15)}) {
    return _embedJob(() => _request('embed', {'text': text, 'maxTokens': maxTokens}),
        (result) => (result as List<Object?>).cast<double>(), timeout,
        queueLabel: 'Embedding queue timeout');
  }

  @override
  Future<List<List<double>>> embedBatch(List<String> texts,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 30)}) {
    if (texts.isEmpty) return Future.value(const []);
    return _embedJob(
        () => _request('embedBatch',
            {'texts': texts, 'maxTokens': maxTokens.clamp(2, 512)}),
        (result) => (result as List<Object?>)
            .map((vector) => (vector as List<Object?>).cast<double>())
            .toList(growable: false),
        timeout,
        queueLabel: 'Embedding queue timeout');
  }

  Future<T> _embedJob<T>(
      Future<Object?> Function() request,
      T Function(Object? result) decode,
      Duration timeout, {
        required String queueLabel,
      }) {
    if (_shutdown != null) return Future.error(StateError('Worker draining'));
    final clock = Stopwatch()..start();
    final job = _tail.then((_) async {
      final remaining = timeout - clock.elapsed;
      if (remaining <= Duration.zero) {
        throw TimeoutException(queueLabel);
      }
      final timer = Timer(remaining, () {
        // The worker cannot handle a port message while inside synchronous FFI.
        // Only this request can be active until its native reply arrives.
        final address = _address;
        if (address == null) return;
        DynamicLibrary.open('libbass_recall.so').lookupFunction<
                Void Function(Pointer<Void>), void Function(Pointer<Void>)>(
            'bass_recall_cancel')(Pointer.fromAddress(address));
      });
      try {
        final result = await request();
        return decode(result);
      } finally {
        timer.cancel();
      }
    });
    _tail = job.then<void>((_) {}, onError: (Object _) {});
    return job;
  }

  @override
  Future<void> unload() => _shutdown ??= _close();

  Future<void> _close() async {
    await _tail;
    _address = null;
    try {
      if (alive) await _request('stop');
    } finally {
      _commands = null;
      await _subscription.cancel();
      _responses.close();
    }
  }
}

enum _ModelState { unloaded, loading, ready, draining }

class RecallEmbeddingRuntime {
  static Embedder? _worker;
  static Future<Embedder> Function()? _testLoader;
  static Duration? _testIdleTimeout;
  static _ModelState _state = _ModelState.unloaded;
  static Future<void>? _loading;
  static Future<void>? _draining;
  static int _active = 0;
  static Completer<void>? _idle;
  static bool _removed = false;
  static Timer? _idleTimer;
  static int _idleMinutes = 12;
  static Future<void>? _removing;
  static int _generation = 0;
  static int get generation => _generation;
  static bool get isLoaded =>
      _state == _ModelState.ready && (_worker?.alive ?? false);
  static const modelTag = RecallModelInstaller.modelSha256;

  static void configureIdleUnloadMinutes(int minutes) {
    _idleMinutes = minutes.clamp(1, 60);
    _scheduleIdleUnload();
  }

  @visibleForTesting
  static void configureForTesting({
    required Future<Embedder> Function() loader,
    required Duration idleTimeout,
  }) {
    _idleTimer?.cancel();
    _idleTimer = null;
    _testLoader = loader;
    _testIdleTimeout = idleTimeout;
    _removed = false;
    _generation++;
    _worker = null;
    _state = _ModelState.unloaded;
    _loading = null;
    _draining = null;
    _active = 0;
    _idle = null;
  }

  static Future<Duration> loadBundled() async {
    final started = Stopwatch()..start();
    if (_removing != null) throw StateError('Model removal pending');
    final epoch = generation;
    await _draining;
    if (epoch != generation || _removing != null) {
      throw StateError('Load interrupted');
    }
    _removed = false;
    await ensureLoaded();
    return started.elapsed;
  }

  static Future<void> ensureLoaded() async {
    if (_removed) throw StateError('Model unavailable');
    if (_state == _ModelState.draining) await _draining;
    if (_removed) throw StateError('Model unavailable');
    if (isLoaded) return;
    await (_loading ??= _load());
    if (!isLoaded) throw StateError('Load interrupted');
    _scheduleIdleUnload();
  }

  static Future<void> _load() async {
    _state = _ModelState.loading;
    _generation++;
    try {
      final testLoader = _testLoader;
      if (testLoader != null) {
        _worker = await testLoader();
        if (_state == _ModelState.loading) _state = _ModelState.ready;
        return;
      }
      if (!await RecallModelInstaller.isBundled) {
        throw StateError('Model unavailable');
      }
      final path = await RecallModelInstaller.installBundled();
      if (_state == _ModelState.draining) return;
      _worker = await NativeEmbedder.start(path);
      if (_state == _ModelState.loading) _state = _ModelState.ready;
    } finally {
      _loading = null;
      if (_state == _ModelState.loading) _state = _ModelState.unloaded;
    }
  }

  static Future<({int generation, List<double> vector})> embedQuery(
      String text) async {
    const timeout = Duration(milliseconds: 1500);
    final clock = Stopwatch()..start();
    await ensureLoaded();
    final epoch = generation;
    final vector =
        await embed(text, maxTokens: 256, timeout: timeout - clock.elapsed);
    return (generation: epoch, vector: vector);
  }

  static Future<List<double>> embed(String text,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 15)}) =>
      _runJob((worker) => worker.embed(text, maxTokens: maxTokens, timeout: timeout));

  static Future<List<List<double>>> embedBatch(List<String> texts,
          {int maxTokens = 512, Duration timeout = const Duration(seconds: 30)}) =>
      _runJob((worker) =>
          worker.embedBatch(texts, maxTokens: maxTokens, timeout: timeout));

  static Future<T> _runJob<T>(Future<T> Function(Embedder worker) job) async {
    if (!isLoaded || _removed) throw StateError('Model unavailable');
    _idleTimer?.cancel();
    _idleTimer = null;
    _active++;
    try {
      return await job(_worker!);
    } finally {
      if (--_active == 0) {
        _idle?.complete();
        _scheduleIdleUnload();
      }
    }
  }

  /// Unloads the model when the app goes to the background and no embedding
  /// job is active. A pending drain still respects in-flight work.
  static void onAppBackgrounded() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_active == 0 && isLoaded) {
      unawaited(unload());
    }
  }

  /// Unloads the model on memory pressure. When an embedding job is active it
  /// drains gracefully: the idle timer is cancelled and the model is released
  /// as soon as the job completes (no new work may start afterwards).
  static void onMemoryPressure() {
    _idleTimer?.cancel();
    _idleTimer = null;
    if (_active == 0 && isLoaded) {
      unawaited(unload());
      return;
    }
    if (_active > 0 && isLoaded) {
      // block new loads until the drain completes
      _state = _ModelState.draining;
      unawaited((_idle?.future ?? Future.value()).then((_) async {
        try {
          await unload();
        } finally {
          if (_state == _ModelState.draining) _state = _ModelState.unloaded;
        }
      }));
    }
  }

  static Future<void> unload() => _draining ??= _drain();

  static Future<void> _drain() async {
    _idleTimer?.cancel();
    _idleTimer = null;
    _state = _ModelState.draining;
    _generation++;
    try {
      await _loading?.catchError((Object _) {});
      if (_active > 0) {
        _idle = Completer<void>();
        await _idle!.future;
      }
      await _worker?.unload();
    } finally {
      _worker = null;
      _idle = null;
      _state = _ModelState.unloaded;
      _draining = null;
    }
  }

  static void _scheduleIdleUnload() {
    _idleTimer?.cancel();
    if (!isLoaded || _active != 0 || _removed) return;
    final epoch = _generation;
    _idleTimer = Timer(_testIdleTimeout ?? Duration(minutes: _idleMinutes), () {
      if (epoch != _generation || _active != 0 || !isLoaded) return;
      unawaited(unload());
    });
  }

  static Future<void> removeBundled() => _removing ??= _remove();

  static Future<void> _remove() async {
    _removed = true;
    var removed = false;
    try {
      await unload();
      if (!await RecallModelInstaller.removeInstalled()) {
        throw FileSystemException('Could not remove installed recall model');
      }
      removed = true;
    } finally {
      if (!removed) _removed = false;
      _removing = null;
    }
  }
}

class FakeEmbedder implements Embedder {
  bool _alive = true;
  @override
  bool get alive => _alive;

  @override
  Future<List<double>> embed(String text,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 15)}) async {
    final values = List<double>.filled(512, 0);
    for (final rune in text.runes) {
      values[rune % values.length] += 1;
    }
    final norm = values.fold<double>(0, (sum, value) => sum + value * value);
    if (norm == 0) return values;
    final scale = 1 / math.sqrt(norm);
    return values.map((value) => value * scale).toList(growable: false);
  }

  @override
  Future<List<List<double>>> embedBatch(List<String> texts,
      {int maxTokens = 512, Duration timeout = const Duration(seconds: 30)}) async {
    return [for (final text in texts) await embed(text, maxTokens: maxTokens)];
  }

  @override
  Future<void> unload() async {
    _alive = false;
  }
}

void _embeddingWorker(SendPort main) {
  final incoming = ReceivePort();
  main.send(incoming.sendPort);
  DynamicLibrary? library;
  Pointer<Void> model = nullptr;
  Pointer<Void> context = nullptr;
  const dimension = 512;
  late int Function(Pointer<Void>) dimensionFn;
  late Pointer<Void> Function(Pointer<Utf8>, int) loadModel;
  late Pointer<Void> Function(Pointer<Void>, int) createContext;
  bool hasLimitedEmbed = false;
  late int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>, int) embedText;
  late int Function(Pointer<Void>, Pointer<Utf8>, int, Pointer<Float>, int)
      embedTextLimited;
  late int Function(Pointer<Void>, Pointer<Pointer<Utf8>>, int, int,
      Pointer<Float>, int) embedBatchFn;
  bool hasBatchEmbed = false;
  late void Function(Pointer<Void>) destroyContext;
  late void Function(Pointer<Void>) destroyModel;

  // Looks a symbol up and returns null when the native library is too old to
  // export it, so callers can fall back to the legacy entry point.
  // Looks a symbol up and returns null when the native library is too old to
  // export it, so callers can fall back to the legacy entry point.
  Pointer<NativeFunction>? tryLookupNative(String name) {
    try {
      return library!.lookup<NativeFunction>(name);
    } on ArgumentError {
      return null;
    }
  }

  incoming.listen((message) {
    final request = message as Map<Object?, Object?>;
    final id = request['id']! as int;
    final reply = request['reply']! as SendPort;
    try {
      final method = request['method']! as String;
      Object? result;
      if (method == 'load') {
        library = DynamicLibrary.open('libbass_recall.so');
        loadModel = library!.lookupFunction<
            Pointer<Void> Function(Pointer<Utf8>, Int32),
            Pointer<Void> Function(
                Pointer<Utf8>, int)>('bass_recall_model_load');
        dimensionFn = library!.lookupFunction<Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)>('bass_recall_dimension');
        createContext = library!.lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Int32),
            Pointer<Void> Function(
                Pointer<Void>, int)>('bass_recall_context_create');
        embedText = library!.lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>, Int32),
            int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>,
                int)>('bass_recall_embed_text');
        final limited = tryLookupNative('bass_recall_embed_text_limited');
        if (limited != null) {
          embedTextLimited = limited
              .cast<
                  NativeFunction<
                      Int32 Function(Pointer<Void>, Pointer<Utf8>, Int32,
                          Pointer<Float>, Int32)>>()
              .asFunction<
                  int Function(Pointer<Void>, Pointer<Utf8>, int,
                      Pointer<Float>, int)>();
          hasLimitedEmbed = true;
        }
        final batch = tryLookupNative('bass_recall_embed_batch');
        if (batch != null) {
          embedBatchFn = batch
              .cast<
                  NativeFunction<
                      Int32 Function(
                          Pointer<Void>,
                          Pointer<Pointer<Utf8>>,
                          Int32,
                          Int32,
                          Pointer<Float>,
                          Int32)>>()
              .asFunction<
                  int Function(Pointer<Void>, Pointer<Pointer<Utf8>>, int, int,
                      Pointer<Float>, int)>();
          hasBatchEmbed = true;
        }
        destroyContext = library!.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('bass_recall_context_destroy');
        destroyModel = library!.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('bass_recall_model_destroy');
        final path = (request['value']! as String).toNativeUtf8();
        model = loadModel(path, 2);
        malloc.free(path);
        if (model == nullptr || dimensionFn(model) != 512) {
          throw StateError('Invalid GGUF model');
        }
        context = createContext(model, 2);
        if (context == nullptr) {
          throw StateError('Could not initialize GGUF context');
        }
        result = context.address;
      } else if (method == 'embed') {
        final args = request['value']! as Map<Object?, Object?>;
        final text = (args['text']! as String).toNativeUtf8();
        final maxTokens = (args['maxTokens'] as int?)?.clamp(2, 512) ?? 512;
        final output = calloc<Float>(dimension);
        final count = hasLimitedEmbed
            ? embedTextLimited(context, text, maxTokens, output, dimension)
            : embedText(context, text, output, dimension);
        malloc.free(text);
        if (count != dimension) {
          calloc.free(output);
          throw StateError('Native inference failed ($count)');
        }
        result = List<double>.generate(dimension, (i) => output[i]);
        calloc.free(output);
      } else if (method == 'embedBatch') {
        final args = request['value']! as Map<Object?, Object?>;
        final texts = (args['texts']! as List<Object?>).cast<String>();
        if (!hasBatchEmbed) {
          throw StateError('Native batch embedding is unavailable');
        }
        if (texts.length > 8) {
          throw StateError('Native batch supports at most 8 texts');
        }
        final pointers = calloc<Pointer<Utf8>>(texts.length);
        final natives = <Pointer<Utf8>>[];
        for (var i = 0; i < texts.length; i++) {
          final native = texts[i].toNativeUtf8();
          natives.add(native);
          pointers[i] = native;
        }
        final maxTokens = (args['maxTokens'] as int?)?.clamp(2, 512) ?? 512;
        final output = calloc<Float>(dimension * texts.length);
        final count = embedBatchFn(context, pointers, texts.length, maxTokens,
            output, dimension * texts.length);
        for (final native in natives) {
          malloc.free(native);
        }
        malloc.free(pointers);
        if (count != texts.length) {
          calloc.free(output);
          throw StateError('Native batch inference failed ($count)');
        }
        result = [
          for (var s = 0; s < texts.length; s++)
            List<double>.generate(dimension, (i) => output[s * dimension + i])
        ];
        calloc.free(output);
      } else if (method == 'unload') {
        if (context != nullptr) destroyContext(context);
        if (model != nullptr) destroyModel(model);
        context = nullptr;
        model = nullptr;
      } else if (method == 'stop') {
        if (context != nullptr) destroyContext(context);
        if (model != nullptr) destroyModel(model);
        context = nullptr;
        model = nullptr;
        incoming.close();
      }
      reply.send({'id': id, 'value': result});
    } catch (error) {
      reply.send({'id': id, 'error': error.toString()});
    }
  });
}
