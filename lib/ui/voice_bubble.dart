import 'dart:math' as math;

import 'package:flutter/cupertino.dart' show CupertinoActivityIndicator;
import 'package:flutter/widgets.dart';

import '../core/overlays.dart';
import '../core/speech.dart';
import '../core/theme.dart';
import '../data/models.dart';
import '../data/store.dart';
import '../l10n/x.dart';

class VoiceBubble extends StatelessWidget {
  const VoiceBubble(
      {super.key,
      required this.message,
      required this.chat,
      required this.expanded,
      required this.time,
      required this.style});
  final Msg message;
  final Chat? chat;
  final bool expanded;
  final Widget time;
  final TextStyle style;

  Future<void> _toggle(BuildContext context) async {
    final chat = this.chat;
    if (chat == null) return;
    final store = Store.read(context);
    final config = store.speechConfig;
    if (!config.ready) {
      showBulletin(context, context.l.voiceUnavailable);
      return;
    }
    try {
      await store.speech.toggle(chat, message, config, store.aiOrNull);
    } catch (_) {
      if (context.mounted) showBulletin(context, context.l.voicePlayFailed);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = message;
    final p = context.p;
    final l = context.l;
    final ink = m.out ? p.textOut : p.textIn;
    final accent = m.out ? p.lineOut : p.lineIn;
    final seconds = m.voiceSeconds;
    return SizedBox(
      width: 132.0 + seconds.clamp(0, 24) * 6,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(children: [
            Expanded(
                child: ValueListenableBuilder<SpeechPlayback?>(
              valueListenable: Store.read(context).speech.playback,
              builder: (context, state, _) {
                final active = state?.message == m;
                return Semantics(
                  button: true,
                  label: active ? l.voiceStop : l.voicePlay,
                  child: GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: chat == null ? null : () => _toggle(context),
                    child: SizedBox(
                      height: MediaQuery.textScalerOf(context)
                              .scale(style.fontSize!) *
                          style.height!,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        alignment: m.out
                            ? Alignment.centerRight
                            : Alignment.centerLeft,
                        child: Row(
                          textDirection:
                              m.out ? TextDirection.rtl : TextDirection.ltr,
                          children: [
                            if (active && state!.loading)
                              CupertinoActivityIndicator(color: accent)
                            else
                              _Waveform(playing: active, color: ink),
                            const SizedBox(width: 6),
                            Text('$seconds"',
                                style: style.copyWith(
                                    fontSize: 15, fontWeight: FontWeight.w600)),
                          ],
                        ),
                      ),
                    ),
                  ),
                );
              },
            )),
            const SizedBox(width: 6),
            Flexible(child: FittedBox(fit: BoxFit.scaleDown, child: time)),
          ]),
          if (expanded && m.voiceText.isNotEmpty) ...[
            Container(
                height: 1,
                margin: const EdgeInsets.symmetric(vertical: 6),
                color: ink.withAlpha(35)),
            Text(m.voiceText, style: style.copyWith(color: ink.withAlpha(224))),
          ],
        ],
      ),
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
