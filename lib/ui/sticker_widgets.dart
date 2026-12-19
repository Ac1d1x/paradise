import 'dart:io';

import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart' as ip;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../core/overlays.dart';
import '../data/human/sticker_lib.dart';
import '../data/store.dart';
import '../l10n/x.dart';

/// A library thumb wins over the full file so a grid needn't decode the originals.
Widget stickerView(UserSticker sticker, double size) {
  if (sticker.kind == StickerKind.emoji) {
    return SizedBox(
      width: size,
      height: size,
      child: Center(
        child: Text(sticker.value,
            style: TextStyle(
                fontSize: size * .62,
                height: 1.1,
                decoration: TextDecoration.none)),
      ),
    );
  }
  final cache = (size * 2).round();
  final local = sticker.thumb.isNotEmpty
      ? sticker.thumb
      : sticker.value;
  final image = sticker.isRemote
      ? Image.network(sticker.value,
          width: size,
          height: size,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          cacheWidth: cache,
          errorBuilder: (_, __, ___) => SizedBox(width: size, height: size))
      : Image.file(File(local),
          width: size,
          height: size,
          fit: BoxFit.contain,
          gaplessPlayback: true,
          cacheWidth: cache,
          errorBuilder: (_, __, ___) => local == sticker.value
              ? SizedBox.square(dimension: size)
              : Image.file(File(sticker.value), width: size, height: size,
                  fit: BoxFit.contain, cacheWidth: cache,
                  errorBuilder: (_, __, ___) => SizedBox.square(dimension: size)));
  return ClipRRect(borderRadius: BorderRadius.circular(8), child: image);
}

Future<String> _copyIn(String path) async {
  try {
    final base = await getApplicationDocumentsDirectory();
    final directory =
        await Directory(p.join(base.path, 'stickers')).create(recursive: true);
    final target = p.join(directory.path,
        '${DateTime.now().millisecondsSinceEpoch}_${p.basename(path)}');
    return (await File(path).copy(target)).path;
  } catch (_) {
    return path;
  }
}

Future<String> _thumbIn(String copiedPath) async {
  try {
    final base = await getApplicationDocumentsDirectory();
    final directory = await Directory(p.join(base.path, 'stickers_thumbs'))
        .create(recursive: true);
    final target = p.join(
        directory.path, '${DateTime.now().millisecondsSinceEpoch}_thumb.png');
    return await makeStickerThumb(copiedPath, target) ?? '';
  } catch (_) {
    return '';
  }
}

Future<void> addStickerFlow(BuildContext context) async {
  final l = context.l;
  final hub = Store.read(context).human!;
  final source =
      await showTgDialog<String>(context, title: l.stickerAddTitle, actions: [
    DialogAction(l.actionCancel, null),
    DialogAction(l.stickerAddGallery, 'gallery'),
    DialogAction(l.stickerAddUrl, 'url'),
  ]);
  if (source == null || !context.mounted) return;
  final String value;
  final StickerKind kind;
  var thumb = '';
  if (source == 'gallery') {
    final picked =
        await ip.ImagePicker().pickImage(source: ip.ImageSource.gallery);
    if (picked == null || !context.mounted) return;
    value = await _copyIn(picked.path);
    kind = picked.path.toLowerCase().endsWith('.gif')
        ? StickerKind.gif
        : StickerKind.image;
    if (value.isNotEmpty) thumb = await _thumbIn(value);
  } else {
    final link = await showTgInput(context,
        title: l.stickerLink, initial: '', hint: 'https://…');
    value = link?.trim() ?? '';
    kind = value.toLowerCase().contains('.gif')
        ? StickerKind.gif
        : StickerKind.image;
  }
  if (value.isEmpty || !context.mounted) return;
  final entered = await showTgInput(context,
      title: l.stickerEmotionOptional,
      initial: '',
      hint: l.stickerEmotionExample);
  if (!context.mounted) return;
  final emotion = entered?.trim() ?? '';
  hub.stickers.add(
      kind: kind,
      value: value,
      emotion: emotion,
      tags: [if (emotion.isNotEmpty) emotion],
      thumb: thumb);
  hub.changed();
}
