import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/speech.dart';
import '../core/theme.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/x.dart';

class VoiceBubble extends StatefulWidget {
  const VoiceBubble(
      {super.key,
      required this.message,
      required this.chat,
      required this.maxWidth});
  final Msg message;
  final Chat? chat;
  final double maxWidth;

  @override
  State<VoiceBubble> createState() => _VoiceBubbleState();
}

class _VoiceBubbleState extends State<VoiceBubble> {
  bool _expanded = false;

  Future<void> _toggle() async {
    final chat = widget.chat;
    if (chat == null) return;
    final store = Store.read(context);
    final config = store.speechConfig;
    if (!config.ready) {
      showBulletin(context, context.l.voiceUnavailable);
      return;
    }
    try {
      await store.speech.toggle(chat, widget.message, config, store.aiOrNull);
    } catch (_) {
      if (mounted) showBulletin(context, context.l.voicePlayFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = widget.message;
    final p = context.p;
    final l = context.l;
    final ink = m.out ? p.textOut : p.textIn;
    final accent = m.out ? p.lineOut : p.lineIn;
    final seconds = m.voiceSeconds;
    final width = math.min(widget.maxWidth, 106.0 + math.min(seconds, 24) * 6);
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ValueListenableBuilder<SpeechPlayback?>(
          valueListenable: Store.read(context).speech.playback,
          builder: (context, state, _) {
            final active = state?.message == m;
            return Semantics(
              button: true,
              label: active ? l.voiceStop : l.voicePlay,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: widget.chat == null ? null : _toggle,
                child: SizedBox(
                    width: width,
                    height: 44,
                    child: Row(
                      textDirection:
                          m.out ? TextDirection.rtl : TextDirection.ltr,
                      children: [
                        if (active && state!.loading)
                          CupertinoActivityIndicator(color: accent)
                        else
                          _Waveform(playing: active, color: ink),
                        const Spacer(),
                        Text('$seconds"',
                            style: TextStyle(
                                color: ink,
                                fontSize: 16,
                                fontWeight: FontWeight.w600)),
                      ],
                    )),
              ),
            );
          },
        ),
        if (m.voiceText.isNotEmpty) ...[
          GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () => setState(() => _expanded = !_expanded),
            child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 7),
                child: Text(
                  _expanded ? l.voiceHideText : l.voiceShowText,
                  style: TextStyle(
                      color: accent, fontSize: 14, fontWeight: FontWeight.w500),
                )),
          ),
          if (_expanded)
            Container(
              constraints: BoxConstraints(maxWidth: widget.maxWidth),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: ink.withAlpha(14),
                  borderRadius: BorderRadius.circular(10)),
              child: Text(m.voiceText,
                  style: TextStyle(color: ink, fontSize: 16, height: 1.35)),
            ),
        ],
      ],
    );
  }
}

class _Waveform extends StatefulWidget {
  const _Waveform({required this.playing, required this.color});
  final bool playing;
  final Color color;

  @override
  State<_Waveform> createState() => _WaveformState();
}

class _WaveformState extends State<_Waveform>
    with SingleTickerProviderStateMixin {
  late final _pulse = AnimationController(
      vsync: this, duration: const Duration(milliseconds: 760));

  @override
  void initState() {
    super.initState();
    if (widget.playing) _pulse.repeat();
  }

  @override
  void didUpdateWidget(_Waveform oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.playing == oldWidget.playing) return;
    if (widget.playing) {
      _pulse.repeat();
    } else {
      _pulse.reset();
    }
  }

  @override
  void dispose() {
    _pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
      animation: _pulse,
      builder: (context, _) => Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              for (var i = 0; i < 7; i++)
                Container(
                  width: 3,
                  margin: const EdgeInsets.symmetric(horizontal: 1.5),
                  height:
                      6 + 15 * math.sin(i * 1.1 + math.pi * _pulse.value).abs(),
                  decoration: BoxDecoration(
                      color: widget.color,
                      borderRadius: BorderRadius.circular(2)),
                )
            ],
          ));
}
