import 'dart:async';
import 'dart:ffi';
import 'dart:isolate';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart' show visibleForTesting;
import 'package:flutter/services.dart';

abstract interface class Embedder {
  Future<List<double>> embed(String text);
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

  static Future<void> removeInstalled() async {
    await _channel.invokeMethod<bool>('removeInstalled');
  }

  static Future<bool> get isBundled async {
    if (!Platform.isAndroid) return false;
    return await _channel.invokeMethod<bool>('isBundled') ?? false;
  }
}

class NativeEmbedder implements Embedder {
  NativeEmbedder._(this._responses);

  SendPort? _commands;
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
      final values = message as Map<Object?, Object?>;
      final id = values['id']! as int;
      final completer = worker._pending.remove(id);
      if (completer == null) return;
      if (values['error'] != null) {
        completer.completeError(StateError(values['error']! as String));
      } else {
        completer.complete(values['value']);
      }
    });
    await Isolate.spawn(workerEntry, responses.sendPort);
    worker._commands = await worker._ready.future;
    await worker._request('load', modelPath);
    return worker;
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
  Future<List<double>> embed(String text) async =>
      (await _request('embed', text) as List<Object?>).cast<double>();

  @override
  Future<void> unload() async {
    await _request('unload');
    await _request('stop');
    await _subscription.cancel();
    _responses.close();
  }
}

class RecallEmbeddingRuntime {
  static NativeEmbedder? _worker;
  static int _generation = 0;

  static bool get isLoaded => _worker != null;
  static int get generation => _generation;
  static const modelTag = RecallModelInstaller.modelSha256;

  static Future<Duration> loadBundled() async {
    final started = DateTime.now();
    final path = await RecallModelInstaller.installBundled();
    _generation++;
    await _worker?.unload();
    _worker = await NativeEmbedder.start(path);
    return DateTime.now().difference(started);
  }

  static Future<List<double>> embed(String text) async {
    final worker = _worker;
    if (worker == null) throw StateError('Embedding model is not loaded');
    return worker.embed(text);
  }

  static Future<void> unload() async {
    final worker = _worker;
    _worker = null;
    _generation++;
    await worker?.unload();
  }

  static Future<void> removeBundled() async {
    await unload();
    await RecallModelInstaller.removeInstalled();
  }
}

class FakeEmbedder implements Embedder {
  @override
  Future<List<double>> embed(String text) async {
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
  Future<void> unload() async {}
}

void _embeddingWorker(SendPort main) {
  final incoming = ReceivePort();
  main.send(incoming.sendPort);
  DynamicLibrary? library;
  Pointer<Void> model = nullptr;
  Pointer<Void> context = nullptr;
  late int Function(Pointer<Void>) dimension;
  late Pointer<Void> Function(Pointer<Utf8>, int) loadModel;
  late Pointer<Void> Function(Pointer<Void>, int) createContext;
  late int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>, int)
      embedText;
  late void Function(Pointer<Void>) destroyContext;
  late void Function(Pointer<Void>) destroyModel;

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
        dimension = library!.lookupFunction<Int32 Function(Pointer<Void>),
            int Function(Pointer<Void>)>('bass_recall_dimension');
        createContext = library!.lookupFunction<
            Pointer<Void> Function(Pointer<Void>, Int32),
            Pointer<Void> Function(
                Pointer<Void>, int)>('bass_recall_context_create');
        embedText = library!.lookupFunction<
            Int32 Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>, Int32),
            int Function(Pointer<Void>, Pointer<Utf8>, Pointer<Float>,
                int)>('bass_recall_embed_text');
        destroyContext = library!.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('bass_recall_context_destroy');
        destroyModel = library!.lookupFunction<Void Function(Pointer<Void>),
            void Function(Pointer<Void>)>('bass_recall_model_destroy');
        final path = (request['value']! as String).toNativeUtf8();
        model = loadModel(path, 2);
        malloc.free(path);
        if (model == nullptr || dimension(model) != 512) {
          throw StateError('Invalid GGUF model');
        }
        context = createContext(model, 2);
        if (context == nullptr) {
          throw StateError('Could not initialize GGUF context');
        }
      } else if (method == 'embed') {
        final text = (request['value']! as String).toNativeUtf8();
        final output = calloc<Float>(512);
        final count = embedText(context, text, output, 512);
        malloc.free(text);
        if (count != 512) {
          calloc.free(output);
          throw StateError('Native inference failed ($count)');
        }
        result = List<double>.generate(512, (i) => output[i]);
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
