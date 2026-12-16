import 'dart:async';

import 'package:shared_preferences/shared_preferences.dart';
import 'package:sqflite/sqflite.dart';

/// A separate SQLite file supplies one OS-backed writer lock across engines.
/// It holds no app data. Pausing does not release the lock while a live Store
/// can still write. Process exit releases it even if Dart never sees dispose.
class StoreLease {
  StoreLease._(this._db);
  final Database _db;
  final _release = Completer<void>();
  Future<void> _transaction = Future.value();

  static Future<StoreLease?> acquire(
      {required bool background, String? path}) async {
    final db =
        await openDatabase(path ?? 'store-writer.db', singleInstance: false);
    final lease = StoreLease._(db);
    try {
      await db.rawQuery('PRAGMA busy_timeout = 0');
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
          final reason = error.toString().toLowerCase();
          if (!reason.contains('locked') && !reason.contains('busy')) rethrow;
          if (background) {
            await db.close();
            return null;
          }
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
      await (await SharedPreferences.getInstance()).reload();
      return lease;
    } catch (_) {
      await lease.release();
      rethrow;
    }
  }

  Future<void> release() async {
    if (_release.isCompleted) return;
    _release.complete();
    try {
      await _transaction;
    } finally {
      await _db.close();
    }
  }
}
