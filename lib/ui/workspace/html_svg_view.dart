import 'dart:io';

import 'package:flutter/material.dart' show SelectableText;
import 'package:flutter/widgets.dart';
import 'package:flutter_svg/flutter_svg.dart';

import '../../core/anim.dart';
import '../../core/overlays.dart';
import '../../core/theme.dart';
import '../../core/ui_kit.dart';
import '../../l10n/x.dart';
import '../offline_html_view.dart';
import 'preview_kind.dart';
import 'workspace_prompts.dart' show WsEmpty;
import 'file_preview_page.dart';

/// Renders one html or svg document: a webview for html, flutter_svg for svg.
///
/// Used by the workspace file preview page and by the in-chat code block
/// preview, so the two places stay one rendering path rather than drifting.
class HtmlSvgView extends StatelessWidget {
  const HtmlSvgView({super.key, required this.kind, required this.source, this.dark, this.backgroundColor});

  /// [PreviewKind.html] goes to the webview, [PreviewKind.image] with svg
  /// content goes to flutter_svg.
  final PreviewKind kind;
  final String source;
  final bool? dark;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    if (kind == PreviewKind.html) {
      final isDark = dark ?? context.p.dark;
      return OfflineHtmlView(
        source: source,
        backgroundColor: backgroundColor ??
            (isDark ? const Color(0xFF101418) : const Color(0xFFFFFFFF)),
        fragmentHead: _previewStyle(isDark),
        placeholder: Center(child: TypingDots(color: context.p.subtitle)),
        errorBuilder: (_, error) => WsEmpty(icon: Ic.info, title: '$error'),
      );
    }
    return InteractiveViewer(
      maxScale: 8,
      child: Center(
        child: SvgPicture.string(
          source,
          fit: BoxFit.scaleDown,
          placeholderBuilder: (_) => TypingDots(color: context.p.subtitle),
        ),
      ),
    );
  }

  String _previewStyle(bool dark) => '''
<style>
  html,body{margin:0;padding:0;min-height:100%;}
  body{
    background:${dark ? '#101418' : '#ffffff'};
    color:${dark ? '#e8eaed' : '#1b1b1b'};
    font-family:-apple-system,Roboto,'Segoe UI','PingFang SC','Noto Sans CJK SC',sans-serif;
    padding:14px;
    box-sizing:border-box;
    word-break:break-word;
  }
</style>''';
}

/// The preview page for a snippet the chat cites, opened from a code block.
/// The source lives in the message itself, there is no file behind it.
Future<void> showSnippetPreview(BuildContext context, String source, {required PreviewKind kind, String? title}) {
  return Navigator.of(context).push(TgRoute(
    builder: (_) => _SnippetPreviewPage(source: source, kind: kind, title: title),
  ));
}

/// Same page for a file on disk: an svg card the model sent taps through here.
/// The kind is read off the extension, like the workspace preview does.
Future<void> showSnippetPreviewFromFile(BuildContext context, File file) async {
  final kind = previewKindFor(file.path);
  if (kind != PreviewKind.html && kind != PreviewKind.image) {
    await showFilePreview(context, file);
    return;
  }
  final source = await file.readAsString();
  if (!context.mounted) return;
  await showSnippetPreview(context, source, kind: kind == PreviewKind.image ? PreviewKind.image : PreviewKind.html, title: file.path.split('/').last);
}

class _SnippetPreviewPage extends StatefulWidget {
  const _SnippetPreviewPage({required this.source, required this.kind, this.title});
  final String source;
  final PreviewKind kind;
  final String? title;

  @override
  State<_SnippetPreviewPage> createState() => _SnippetPreviewPageState();
}

class _SnippetPreviewPageState extends State<_SnippetPreviewPage> {
  /// Rendered first; the reader can flip to the raw source and back.
  bool _source = false;

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final mq = MediaQuery.of(context);
    final l = context.l;
    return SwipeBack(
      child: ColoredBox(
        color: p.bg,
        child: Column(children: [
          Container(
            color: p.bar,
            padding: EdgeInsets.only(top: mq.padding.top),
            child: SizedBox(
              height: 56,
              child: Row(children: [
                Tap(
                    scale: .88,
                    onTap: () => Navigator.of(context).maybePop(),
                    child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Center(child: TgIcon(Ic.back, color: p.icon, size: 24)))),
                Expanded(
                    child: Text(widget.title ?? l.codePreview,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: p.title,
                            fontSize: 17,
                            fontWeight: FontWeight.w500,
                            decoration: TextDecoration.none))),
                Tap(
                    scale: .88,
                    onTap: () => setState(() => _source = !_source),
                    child: SizedBox(
                        width: 56,
                        height: 56,
                        child: Center(
                            child: TgIcon(_source ? Ic.eye : Ic.fileCode,
                                color: p.icon, size: 20)))),
              ]),
            ),
          ),
          Container(height: .5, color: p.divider),
          Expanded(
            child: _source
                ? SingleChildScrollView(
                    padding: const EdgeInsets.all(14),
                    child: SelectableText(
                      widget.source,
                      style: TextStyle(
                          color: p.msg,
                          fontSize: 13,
                          fontFamily: 'monospace',
                          height: 1.4,
                          decoration: TextDecoration.none),
                    ),
                  )
                : HtmlSvgView(kind: widget.kind, source: widget.source),
          ),
        ]),
      ),
    );
  }
}
