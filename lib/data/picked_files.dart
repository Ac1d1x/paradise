import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart' show getTemporaryDirectory;

import 'store.dart';
import 'media_fields.dart';
import 'workspace/app_dirs.dart' show AppDirs, safeFileName;

/// Picker results live in the OS cache, which the system may reclaim at any
/// time (and the app's own "clear cache" wipes outright). Anything the user
/// sends or sets as a face has to be copied into the app's documents tree
/// before a message or persona points at it.
///
/// Copies stream through [File.copy], so a large video is never held in the
/// heap. A copy is written under a temporary name first and renamed only after
/// its length matches the source: a failed copy can leave no half file behind
/// that later looks like a successful attachment.
///
/// Only cache paths are copied. A path that is already persistent (the restored
/// assets dir, an external document the picker handed through) is returned
/// unchanged, so existing data is neither duplicated nor rewritten.

int _seq = 0;

/// Persists a picked chat attachment and returns the path to store on the
/// message. Returns null when the file was in the cache but could not be
/// copied; the caller must then leave the message unsent.
Future<String?> persistAttachment(String sourcePath) =>
    _persistIfCached(sourcePath, AppDirs.attachments);

/// Persists a picked avatar and returns the path to store on the persona.
/// Returns null when the file was in the cache but could not be copied; the
/// caller must then leave the previous avatar in place.
Future<String?> persistAvatar(String sourcePath) =>
    _persistIfCached(sourcePath, AppDirs.avatars);

/// Removes a copy this process created but never referenced. Only files under
/// the managed attachments directory are touched.
Future<void> discardAttachmentCopy(String path) =>
    _discardManaged(path, AppDirs.attachments);

/// Removes a copy this process created but never referenced. Only files under
/// the managed avatars directory are touched.
Future<void> discardAvatarCopy(String path) =>
    _discardManaged(path, AppDirs.avatars);

/// Paths the store still points at: message media, per chat wallpapers, the
/// global wallpaper and every persona face. The explicit cache sweep receives
/// this set so it cannot delete a file that a message or avatar needs, even if
/// an older build stored that file in the cache.
Set<String> referencedMediaPaths(Store store) {
  final fields = mediaFields(
    settings: {'wallpaperPath':store.wallpaperPath},
    personas: store.personas.map((p) => {'avatarPath':p.avatarPath}),
    stickers: store.human?.stickers.toJson() ?? const [],
    chats: store.chats.map((c) => {
      'wallpaperPath':c.wallpaperPath,
      'persona':{'avatarPath':c.persona.avatarPath},
      'msgs':[for(final m in c.msgs) {'data':m.data}],
    }),
  );
  return {if(store.userAvatar.isNotEmpty) store.userAvatar, for(final field in fields) field.path};
}

Future<String?> _persistIfCached(
    String sourcePath, Future<Directory> Function() dirOf) async {
  if (sourcePath.isEmpty) return sourcePath;
  if (!await _isCachePath(sourcePath)) return sourcePath;

  final source = File(sourcePath);
  try {
    if (!await source.exists()) return null;
  } catch (_) {
    return null;
  }

  final Directory dir;
  try {
    dir = await dirOf();
  } catch (_) {
    return null;
  }

  final base = safeFileName(p.basename(sourcePath));
  File dest;
  do {
    dest = File(p.join(
        dir.path, '${DateTime.now().microsecondsSinceEpoch}_${_seq++}_$base'));
  } while (await dest.exists());
  final tmp = File('${dest.path}.part');
  try {
    await source.copy(tmp.path);
    final expected = await source.length();
    final copied = await tmp.length();
    // A source that changed while being copied, or a short write, must not be
    // recorded as a usable file.
    if (copied != expected) {
      await tmp.delete();
      return null;
    }
    await tmp.rename(dest.path);
    return dest.path;
  } catch (_) {
    try {
      if (await tmp.exists()) await tmp.delete();
    } catch (_) {}
    return null;
  }
}

Future<void> _discardManaged(
    String path, Future<Directory> Function() dirOf) async {
  if (path.isEmpty) return;
  try {
    final dir = await dirOf();
    final root = p.normalize(dir.path);
    final target = p.normalize(path);
    if (!p.isWithin(root, target)) return;
    final file = File(target);
    if (await file.exists()) await file.delete();
  } catch (_) {
    // A leftover copy is harmless; never fail the user action over it.
  }
}

final _androidCachePath = RegExp(r'^/data/(?:data|user/\d+)/[^/]+/cache/');

Future<bool> _isCachePath(String path) async {
  if (path.isEmpty || !p.isAbsolute(path)) return false;
  final target = p.normalize(path);
  if (_androidCachePath.hasMatch(target)) return true;
  try {
    final cache = await getTemporaryDirectory();
    return p.isWithin(p.normalize(cache.path), target);
  } catch (_) {
    return false;
  }
}
