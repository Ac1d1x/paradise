import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart' as fp;
import 'package:flutter/widgets.dart';
import 'package:image_picker/image_picker.dart' as ip;
import 'package:image_picker_android/image_picker_android.dart';
import 'package:path/path.dart' as paths;

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/schema.dart';
import '../data/models.dart';
import '../data/picked_files.dart';
import '../data/store.dart';
import '../l10n/x.dart';
import 'ai_model_picker.dart' show AiScope;
import 'tg_cells.dart' show TgExpandable;

Future<void> showAttachSheet(
  BuildContext context, {
  required Chat chat,
  String? replyId,
}) {
  return showTgSheet<void>(
      context, (_) => _AttachSheet(chat: chat, replyId: replyId));
}

const _maxEdge = 1568.0;
const _imageQuality = 92;
const _maxSelection = 10;
const _imgExts = {
  '.jpg',
  '.jpeg',
  '.png',
  '.webp',
  '.gif',
  '.bmp',
  '.heic',
  '.heif',
  '.avif'
};
const _vidExts = {
  '.mp4',
  '.mkv',
  '.webm',
  '.mov',
  '.avi',
  '.3gp',
  '.3g2',
  '.m4v',
  '.mpeg',
  '.mpg'
};

MsgKind classifyFile(String name, {String? mimeType}) {
  final extension = paths.extension(name).toLowerCase();
  if (_imgExts.contains(extension)) return MsgKind.photo;
  if (_vidExts.contains(extension)) return MsgKind.video;
  if (mimeType?.startsWith('image/') ?? false) return MsgKind.photo;
  if (mimeType?.startsWith('video/') ?? false) return MsgKind.video;
  return MsgKind.file;
}

typedef _Pick = ({
  String path,
  String name,
  MsgKind kind,
  Future<int?> Function() length
});
typedef _Item = ({MsgKind kind, Map<String, dynamic> data, String text});

_Pick _mediaPick(ip.XFile file, MsgKind kind) =>
    (path: file.path, name: file.name, kind: kind, length: file.length);

class _AttachSheet extends StatefulWidget {
  const _AttachSheet({required this.chat, required this.replyId});

  final Chat chat;
  final String? replyId;

  @override
  State<_AttachSheet> createState() => _AttachSheetState();
}

class _AttachSheetState extends State<_AttachSheet> {
  final List<_Pick> _selection = [];
  final TextEditingController _caption = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _caption.dispose();
    super.dispose();
  }

  ModelCaps get _caps {
    final cfg = AiScope.read(context);
    final p = widget.chat.persona;
    // The saved video preference controls local picking only. History sends
    // the caption and file description regardless of the selected protocol.
    ModelCaps picker(String provider, String id) => ModelCaps(
      vision: capsOf(cfg.settings, provider, id).vision,
      video: findModel(cfg.settings, provider, id)?.video ?? false,
    );
    var caps = const ModelCaps();
    if (p.hasModelOverride) {
      caps = caps | picker(p.modelProvider, p.modelId);
      if (!p.modelFallback) return caps;
    }
    for (final entry in activePool(cfg.settings)) {
      caps = caps | picker(entry.providerId, entry.modelId);
    }
    return caps;
  }

  bool get _active => mounted && ModalRoute.of(context)?.isCurrent == true;
  int get _remaining => _maxSelection - _selection.length;

  bool _supports(MsgKind kind, ModelCaps caps) => switch (kind) {
        MsgKind.photo => caps.vision,
        MsgKind.video => caps.video,
        _ => true,
      };

  void _unsupported(MsgKind kind) {
    final strings = context.l;
    showBulletin(context,
        kind == MsgKind.video ? strings.attachNoVideo : strings.attachNoVision);
  }

  Future<void> _perform(
      Future<void> Function() action, String errorMessage) async {
    if (_busy || !_active) return;
    setState(() => _busy = true);
    try {
      await action();
    } catch (_) {
      if (_active && mounted) showBulletin(context, errorMessage);
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _gallery() => _perform(() async {
        if (_remaining == 0) return;
        final caps = _caps;
        if (!caps.any) {
          _unsupported(MsgKind.photo);
          return;
        }
        // ignore: invalid_use_of_visible_for_testing_member
        final platform = ip.ImagePicker.platform;
        if (platform is ImagePickerAndroid)
          platform.useAndroidPhotoPicker = true;
        final picker = ip.ImagePicker();
        final files = caps.video
            ? await picker.pickMultipleMedia(
                limit: _remaining,
                maxWidth: _maxEdge,
                maxHeight: _maxEdge,
                imageQuality: _imageQuality,
                requestFullMetadata: false,
              )
            : await picker.pickMultiImage(
                limit: _remaining,
                maxWidth: _maxEdge,
                maxHeight: _maxEdge,
                imageQuality: _imageQuality,
                requestFullMetadata: false,
              );
        _accept(files.map((file) {
          final kind = classifyFile(file.name, mimeType: file.mimeType);
          return _mediaPick(
              file, !caps.video && kind == MsgKind.file ? MsgKind.photo : kind);
        }), mediaOnly: true);
      }, context.l.attachPickerFailed);

  Future<void> _camera() => _perform(() async {
        if (_remaining == 0) return;
        if (!_caps.vision) {
          _unsupported(MsgKind.photo);
          return;
        }
        final file = await ip.ImagePicker().pickImage(
          source: ip.ImageSource.camera,
          maxWidth: _maxEdge,
          maxHeight: _maxEdge,
          imageQuality: _imageQuality,
          requestFullMetadata: false,
        );
        if (file != null) _accept([_mediaPick(file, MsgKind.photo)]);
      }, context.l.attachCameraUnavailable);

  Future<void> _upload() => _perform(() async {
        if (_remaining == 0) return;
        final files = await fp.FilePicker.pickFiles(type: fp.FileType.any);
        _accept([
          for (final file in files)
            if (file.path case final String path)
              (
                path: path,
                name: file.name,
                kind: classifyFile(file.name),
                length: file.length
              ),
        ]);
      }, context.l.attachPickerFailed);

  void _accept(Iterable<_Pick> picks, {bool mediaOnly = false}) {
    if (!_active) return;
    final caps = _caps;
    final selectedPaths = _selection.map((pick) => pick.path).toSet();
    final accepted = <_Pick>[];
    MsgKind? rejected;
    for (final pick in picks) {
      if (accepted.length >= _remaining) break;
      if (pick.path.isEmpty || selectedPaths.contains(pick.path)) continue;
      if ((mediaOnly && pick.kind == MsgKind.file) ||
          !_supports(pick.kind, caps)) {
        rejected ??= pick.kind;
        continue;
      }
      selectedPaths.add(pick.path);
      accepted.add(pick);
    }
    if (accepted.isNotEmpty) setState(() => _selection.addAll(accepted));
    if (rejected == MsgKind.file) {
      showBulletin(context, context.l.attachPickerFailed);
    } else if (rejected != null) {
      _unsupported(rejected);
    }
  }

  Future<void> _sendMedia() => _perform(() async {
        final caps = _caps;
        for (final pick in _selection) {
          if (!_supports(pick.kind, caps)) {
            _unsupported(pick.kind);
            return;
          }
        }
        final caption = _caption.text;
        final items = <_Item>[];
        // Copies made for this send, so a failure part way through can remove
        // them instead of leaving unreferenced files in documents.
        final made = <String>[];
        try {
          for (final pick in _selection) {
            final stored = await persistAttachment(pick.path);
            if (stored == null) {
              throw FileSystemException('could not persist attachment', pick.path);
            }
            final copied = stored != pick.path;
            if (copied) made.add(stored);
            // A copied file is read back for its real size; a path that was
            // already persistent keeps using the picker's own length the way
            // the sheet always did.
            final size = copied
                ? await File(stored).length()
                : await pick.length() ?? 0;
            if (!_active) break;
            items.add((
              kind: pick.kind,
              data: {
                'path': stored,
                'name': pick.name,
                'size': size,
                if (pick.kind == MsgKind.video) 'duration': 0,
              },
              text: items.isEmpty ? caption : '',
            ));
          }
        } catch (_) {
          for (final path in made) {
            await discardAttachmentCopy(path);
          }
          rethrow;
        }
        if (!_active || items.length != _selection.length) {
          // The sheet closed while the copies were running; nothing was sent,
          // so the copies are not referenced by any message.
          for (final path in made) {
            await discardAttachmentCopy(path);
          }
          return;
        }
        if (items.isEmpty) return;
        if (!mounted) return;
        Store.read(context)
            .sendBatch(widget.chat, items, reply: widget.replyId);
        Navigator.of(context).pop();
      }, context.l.attachPickerFailed);

  @override
  Widget build(BuildContext context) {
    final palette = context.p;
    final strings = context.l;
    final canPick = !_busy && _remaining > 0;
    final maxHeight = math.min(MediaQuery.sizeOf(context).height * .7, 620.0);
    return TgSheet(
      child: ConstrainedBox(
        constraints: BoxConstraints(maxHeight: maxHeight),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Flexible(
              child: ListView(
                shrinkWrap: true,
                padding: const EdgeInsets.fromLTRB(12, 0, 12, 4),
                children: [
                  Row(
                    children: [
                      _pickerAction(Ic.image, strings.attachTabGallery,
                          canPick ? _gallery : null),
                      _pickerAction(Ic.camera, strings.attachCamera,
                          canPick ? _camera : null),
                      _pickerAction(Ic.file, strings.attachUploadFiles,
                          canPick ? _upload : null),
                    ],
                  ),
                  TgExpandable(
                    expanded: _selection.isNotEmpty,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(6, 10, 6, 4),
                      child: Text(
                        _selection.isEmpty ? '' : strings.attachSelected(_selection.length),
                        style: TextStyle(
                            color: palette.accent,
                            fontSize: 14,
                            fontWeight: FontWeight.w600,
                            decoration: TextDecoration.none),
                      ),
                    ),
                  ),
                  for (final pick in _selection) _previewRow(pick),
                ],
              ),
            ),
            TgExpandable(
              expanded: _selection.isNotEmpty,
              child: _captionBar(palette, strings),
            ),
          ],
        ),
      ),
    );
  }

  Widget _pickerAction(Ic icon, String label, VoidCallback? onTap) {
    final palette = context.p;
    return Expanded(
      child: Semantics(
        button: true,
        enabled: onTap != null,
        child: Tap(
          highlight: true,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 8),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TgIcon(icon,
                    color: onTap == null ? palette.hint : palette.accent,
                    size: 26),
                const SizedBox(height: 6),
                Text(
                  label,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: onTap == null ? palette.hint : palette.title,
                      fontSize: 14,
                      fontWeight: FontWeight.w400,
                      decoration: TextDecoration.none),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _previewRow(_Pick pick) {
    final palette = context.p;
    final icon = switch (pick.kind) {
      MsgKind.photo => Ic.image,
      MsgKind.video => Ic.video,
      _ => Ic.file,
    };
    final fallback =
        Center(child: TgIcon(icon, color: palette.subtitle, size: 24));
    return Padding(
      key: ValueKey(pick.path),
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      child: Row(
        children: [
          SizedBox.square(
            dimension: 44,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: ColoredBox(
                color: palette.gray,
                child: pick.kind == MsgKind.photo
                    ? Image.file(
                        File(pick.path),
                        fit: BoxFit.cover,
                        cacheWidth: 120,
                        errorBuilder: (_, error, stack) => fallback,
                      )
                    : fallback,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              pick.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                  color: palette.title,
                  fontSize: 15,
                  fontWeight: FontWeight.w400,
                  decoration: TextDecoration.none),
            ),
          ),
          Semantics(
            label: context.l.actionRemove,
            button: true,
            enabled: !_busy,
            child: Tap(
              scale: .9,
              onTap:
                  _busy ? null : () => setState(() => _selection.remove(pick)),
              child: SizedBox.square(
                dimension: 44,
                child: Center(
                    child: TgIcon(Ic.close, color: palette.subtitle, size: 19)),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _captionBar(Pal palette, AppLocalizations strings) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(10, 6, 10, 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.end,
        children: [
          Expanded(
            child: Container(
              constraints: const BoxConstraints(minHeight: 44),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                  color: palette.gray, borderRadius: BorderRadius.circular(22)),
              child: TgEdit(
                controller: _caption,
                hint: strings.attachCaptionHint,
                maxLines: 4,
                style: TextStyle(
                    color: palette.title,
                    fontSize: 17,
                    height: 1.25,
                    fontWeight: FontWeight.w400,
                    decoration: TextDecoration.none),
              ),
            ),
          ),
          const SizedBox(width: 8),
          Tap(
            scale: .9,
            onTap: _busy ? null : _sendMedia,
            child: Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                  color: _busy ? palette.hint : palette.send,
                  shape: BoxShape.circle),
              child: const Center(
                  child: TgIcon(Ic.send, color: Color(0xFFFFFFFF), size: 26)),
            ),
          ),
        ],
      ),
    );
  }
}
