import 'dart:async';

import 'package:flutter/services.dart'
    show MethodChannel, MissingPluginException;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// A separate SQLite file supplies one OS-backed writer lock across engines.
/// It holds no app data. Pausing does not release the lock while a live Store
/// can still write. Process exit releases it even if Dart never sees dispose.
class StoreLease {
  StoreLease._(this._db, [this._nativeChannel]);
  final Database? _db;
  final MethodChannel? _nativeChannel;
  final _release = Completer<void>();
  Future<void> _transaction = Future.value();

  static const _channel = MethodChannel('paradise/lease');

  static bool _isBusyError(Object error) {
    final reason = error.toString().toLowerCase();
    return reason.contains('locked') || reason.contains('busy');
  }

  static Future<StoreLease?> acquire(
      {required bool background, String? path}) async {
    final target = path ?? 'store-writer.db';
    if (!background) {
      final native = await _tryAcquireNative(target);
      if (native != null) {
        try {
          await (await SharedPreferences.getInstance()).reload();
          return native;
        } catch (_) {
          await native.release();
          rethrow;
        }
      }
    }
    Database? db;
    while (db == null) {
      Database? candidate;
      try {
        candidate = await openDatabase(target, singleInstance: false);
        await candidate.rawQuery('PRAGMA busy_timeout = 0');
        db = candidate;
      } on DatabaseException catch (error) {
        if (candidate != null) {
          try {
            await candidate.close();
          } catch (_) {}
        }
        if (!_isBusyError(error)) rethrow;
        if (background) return null;
        await Future<void>.delayed(const Duration(milliseconds: 150));
      }
    }
    final lease = StoreLease._(db);
    try {
      while (true) {
        final ready = Completer<void>();
        lease._transaction = db.transaction<void>((_) async {
          ready.complete();
          await lease._release.future;
        }, exclusive: true).catchError((Object error, StackTrace stack) {
          if (ready.isCompleted) Error.throwWithStackTrace(error, stack);
          ready.completeError(error, stack);
        });
        try {
          await ready.future;
          break;
        } on DatabaseException catch (error) {
          if (!_isBusyError(error)) rethrow;
          if (background) {
            await db.close();
            return null;
          }
          await Future<void>.delayed(const Duration(milliseconds: 150));
        }
      }
      await (await SharedPreferences.getInstance()).reload();
      return lease;
    } catch (_) {
      await lease.release();
      rethrow;
    }
  }

  /// Uses the Android native foreground lease channel when available so
  /// `MainActivity.cleanUpFlutterEngine` can release the SQLite lock
  /// on its dedicated transaction thread during Activity teardown. Returns null on platforms/tests where
  /// the channel is not registered.
  static Future<StoreLease?> _tryAcquireNative(String target) async {
    while (true) {
      try {
        final ok = await _channel
            .invokeMethod<bool>('tryAcquire', {'path': target});
        if (ok == true) {
          return StoreLease._(null, _channel);
        }
        await Future<void>.delayed(const Duration(milliseconds: 150));
      } on MissingPluginException {
        return null;
      }
    }
  }

  Future<void> release() async {
    if (_release.isCompleted) return;
    _release.complete();
    final native = _nativeChannel;
    if (native != null) {
      try {
        await native.invokeMethod<void>('release');
      } catch (_) {}
      return;
    }
    try {
      await _transaction;
    } finally {
      await _db?.close();
    }
  }
}
