import 'package:flutter_test/flutter_test.dart';
import 'package:paradise/data/models.dart';

/// Historical `MsgKind.gift` messages from older backups must still decode and
/// preview cleanly after the dead shop/sendGift path was retired.
void main() {
  test('gift preview carries the item title without needing text', () {
    final m = Msg(
      id: 'g1',
      out: true,
      text: '',
      time: 0,
      kind: MsgKind.gift,
      data: {'title': '能量饮料', 'effect': '+30 energy'},
    );
    expect(m.preview, '能量饮料');
  });

  test('gift survives a json round trip, so a restart keeps the card', () {
    final m = Msg(
      id: 'g1',
      out: true,
      text: '',
      time: 123,
      kind: MsgKind.gift,
      data: {'item': 'energy', 'title': '能量饮料', 'effect': '+30 energy'},
    );
    final back = Msg.fromJson(Map<String, dynamic>.from(m.toJson()));
    expect(back.kind, MsgKind.gift);
    expect(back.preview, '能量饮料');
    expect(back.data['effect'], '+30 energy');
  });
}
