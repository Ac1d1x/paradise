import 'package:flutter/widgets.dart';

import '../core/anim.dart';
import '../core/overlays.dart';
import '../core/theme.dart';
import '../core/ui_kit.dart';
import '../data/ai/content.dart';
import '../data/ai/errors.dart';
import '../data/ai/wire.dart';
import '../data/store.dart';
import '../l10n/errors.dart';
import '../l10n/x.dart';

enum _EditAction { polish, shorten, expand, casual, formal, translate }

/// Quick inline AI rewrite helper launched from the composer bar.
class AiEditorSheet extends StatefulWidget {
  const AiEditorSheet({super.key, required this.text});

  final String text;

  @override
  State<AiEditorSheet> createState() => _AiEditorSheetState();
}

class _AiEditorSheetState extends State<AiEditorSheet> {
  _EditAction _action = _EditAction.polish;
  String _result = '';
  String? _error;
  bool _busy = false;
  AiCancel? _cancel;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _run(_action));
  }

  @override
  void dispose() {
    _cancel?.cancel();
    super.dispose();
  }

  String _systemFor(_EditAction action) => switch (action) {
        _EditAction.polish =>
          'Polish the user message to read naturally and clearly. Keep the same language and intent. Output only the rewritten message.',
        _EditAction.shorten =>
          'Make the user message shorter and more concise without losing key meaning. Keep the same language. Output only the rewritten message.',
        _EditAction.expand =>
          'Expand the user message with slightly more clarity and warmth without changing intent. Keep the same language. Output only the rewritten message.',
        _EditAction.casual =>
          'Rewrite the user message in a relaxed, natural everyday tone. Keep the same language. Output only the rewritten message.',
        _EditAction.formal =>
          'Rewrite the user message in a polite, formal tone. Keep the same language. Output only the rewritten message.',
        _EditAction.translate =>
          'If the message is primarily Chinese, translate it to natural English; otherwise translate it to natural Simplified Chinese. Output only the translation.',
      };

  String _labelFor(_EditAction action) {
    final l = L10n.current;
    return switch (action) {
      _EditAction.polish => l.aiEditorPolish,
      _EditAction.shorten => l.aiEditorShorten,
      _EditAction.expand => l.aiEditorExpand,
      _EditAction.casual => l.aiEditorCasual,
      _EditAction.formal => l.aiEditorFormal,
      _EditAction.translate => l.aiEditorTranslate,
    };
  }

  Future<void> _run(_EditAction action) async {
    _cancel?.cancel();
    final cancel = AiCancel();
    _cancel = cancel;
    setState(() {
      _action = action;
      _busy = true;
      _error = null;
      _result = '';
    });

    final gateway = Store.read(context).aiConfig.gateway;
    try {
      final out = await gateway.complete(
        system: _systemFor(action),
        messages: [ChatTurn('user', [TextPart(widget.text)])],
        cancel: cancel,
      );
      if (!mounted || _cancel != cancel) return;
      setState(() {
        _result = out;
        _busy = false;
      });
    } catch (e) {
      if (!mounted || _cancel != cancel) return;
      final err = toAiError(e);
      if (err.isAborted) return;
      setState(() {
        _error = err.kind == AiErrorKind.auth
            ? L10n.current.aiEditorNoKey
            : describeErrorL10n(err);
        _busy = false;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final p = context.p;
    final l = context.l;
    return TgSheet(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Expanded(
                child: Text(
                  l.aiEditorTitle,
                  style: TextStyle(
                    color: p.title,
                    fontSize: 17,
                    fontWeight: FontWeight.w600,
                    decoration: TextDecoration.none,
                  ),
                ),
              ),
              Tap(
                onTap: () => Navigator.of(context).pop(),
                child: TgIcon(Ic.close, color: p.subtitle, size: 20),
              ),
            ]),
            const SizedBox(height: 12),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                for (final action in _EditAction.values)
                  Tap(
                    scale: .96,
                    onTap: () => _run(action),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: _action == action ? p.accent : p.gray,
                        borderRadius: BorderRadius.circular(16),
                      ),
                      child: Text(
                        _labelFor(action),
                        style: TextStyle(
                          color: _action == action
                              ? const Color(0xFFFFFFFF)
                              : p.title,
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          decoration: TextDecoration.none,
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            Container(
              constraints: const BoxConstraints(minHeight: 84, maxHeight: 220),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: p.gray,
                borderRadius: BorderRadius.circular(12),
              ),
              child: SingleChildScrollView(
                child: _busy
                    ? Text(
                        '...',
                        style: TextStyle(
                          color: p.subtitle,
                          fontSize: 15,
                          decoration: TextDecoration.none,
                        ),
                      )
                    : _error != null
                        ? Text(
                            _error!,
                            style: TextStyle(
                              color: p.danger,
                              fontSize: 14,
                              decoration: TextDecoration.none,
                            ),
                          )
                        : Text(
                            _result,
                            style: TextStyle(
                              color: p.title,
                              fontSize: 15,
                              height: 1.4,
                              decoration: TextDecoration.none,
                            ),
                          ),
              ),
            ),
            const SizedBox(height: 14),
            Row(children: [
              Tap(
                scale: .96,
                onTap: _busy ? null : () => _run(_action),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 10,
                  ),
                  decoration: BoxDecoration(
                    color: p.gray,
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: TgIcon(Ic.regen, color: p.title, size: 18),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Tap(
                  scale: .98,
                  onTap: (_busy || _result.isEmpty)
                      ? null
                      : () => Navigator.of(context).pop(_result),
                  child: Container(
                    alignment: Alignment.center,
                    padding: const EdgeInsets.symmetric(vertical: 11),
                    decoration: BoxDecoration(
                      color: (_busy || _result.isEmpty)
                          ? p.accent.withAlpha(90)
                          : p.accent,
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Text(
                      l.aiEditorApply,
                      style: const TextStyle(
                        color: Color(0xFFFFFFFF),
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        decoration: TextDecoration.none,
                      ),
                    ),
                  ),
                ),
              ),
            ]),
          ],
        ),
      ),
    );
  }
}
