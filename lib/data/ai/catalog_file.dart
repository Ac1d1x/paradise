import 'dart:async';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'registry.dart';

class CatalogFile {
  CatalogFile(this.file) {
    _reader = () => _raw;
    _writer = _write;
  }
  final File file;
  String? _raw;
  Future<void> _tail = Future.value();
  bool _closed = false;
  late final String? Function() _reader;
  late final void Function(String) _writer;

  static Future<CatalogFile?> open(SharedPreferences prefs,
      {Directory? directory, bool useDisk = true}) async {
    resetCatalog();
    final legacy = prefs.get('ai.catalog');
    AiRegistryCache.reader = () => prefs.getString('ai.catalog');
    AiRegistryCache.writer = (value) => prefs.setString('ai.catalog', value);
    try {
      if (!useDisk) return null;
      final root = directory ?? await getApplicationSupportDirectory();
      final cache = CatalogFile(File(p.join(root.path, 'ai-catalog-v4.json')));
      try {
        cache._raw = await cache.file.readAsString();
      } on FileSystemException {
        // A missing file is expected on first launch.
      }
      if (cache._raw != null && decodeCatalogCache(cache._raw) == null) {
        await cache.file.delete();
        cache._raw = null;
      }
      if (legacy is String) {
        final old = decodeCatalogCache(legacy);
        final disk = decodeCatalogCache(cache._raw);
        if (old != null && old.data.isNotEmpty) {
          if (disk == null || disk.data.isEmpty || disk.at < old.at) {
            final compact = encodeCatalogCache(old.data, old.at);
            await cache._replace(compact);
            final verified = await cache.file.readAsString();
            if (verified != compact || decodeCatalogCache(verified) == null) {
              throw const FormatException('Catalog migration failed');
            }
            cache._raw = verified;
          }
          await prefs.remove('ai.catalog');
        }
      }
      AiRegistryCache.reader = cache._reader;
      AiRegistryCache.writer = cache._writer;
      return cache;
    } catch (_) {
      // Keep the legacy value available if the support directory is unavailable.
      return null;
    } finally {
      restoreCatalog();
    }
  }

  void _write(String value) {
    if (_closed) return;
    _raw = value;
    _tail = _tail.then((_) => _replace(value)).catchError((Object _) {});
  }

  Future<void> _replace(String value) async {
    await file.parent.create(recursive: true);
    final temp = File(p.join(file.parent.path,
        'ai-catalog-$pid-${DateTime.now().microsecondsSinceEpoch}.tmp'));
    try {
      await temp.writeAsString(value, flush: true);
      await temp.rename(file.path);
    } finally {
      if (await temp.exists()) await temp.delete();
    }
  }

  Future<void> close() {
    _closed = true;
    clearCatalogCache(_reader, _writer);
    return _tail;
  }
}
