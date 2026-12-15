import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/human/engine/human_pacing.dart';
import 'package:paradise/data/human/human_models.dart';

// old settings blobs on disk must keep loading, the new knobs fall back to
// their defaults instead of crashing the settings screen
void main() {
  test('human settings round trip keeps the pacing knobs', () {
    final s = HumanSettings()
      ..replyDelayMs = 3200
      ..paceScale = 1.6;
    final back = HumanSettings.fromJson(s.toJson());
    expect(back.replyDelayMs, 3200);
    expect(back.paceScale, 1.6);
  });

  test('human settings without pacing keys load with defaults', () {
    final back = HumanSettings.fromJson({});
    expect(back.replyDelayMs, 1500);
    expect(back.paceScale, 1.0);
    expect(back.pauseMode, 'byLength');
  });

  test('human pause mode survives JSON and unknown values fall back', () {
    final fixed = HumanSettings()..pauseMode = 'fixed';
    expect(HumanSettings.fromJson(fixed.toJson()).pauseMode, 'fixed');
    expect(
      HumanSettings.fromJson({'pauseMode': 'from-the-future'}).pauseMode,
      'byLength',
    );
  });

  test('by-length pauses grow with the bubble; fixed pauses stay put', () {
    final short = humanBubblePause('你好', fixed: false, fixedMs: 600);
    final long = humanBubblePause('你好呀今天过得怎么样', fixed: false, fixedMs: 600);
    expect(long, greaterThan(short));
    expect(humanBubblePause('你好', fixed: true, fixedMs: 900), 900);
    expect(humanBubblePause('很长' * 300, fixed: true, fixedMs: 900), 900);
  });
}
