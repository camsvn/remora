import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/tv/protocol.dart';
import 'package:tv_remote/ui/control_box.dart';
import 'package:tv_remote/ui/touchpad.dart';

import '../support/fake_actions.dart';

Future<List<(String, KeyCmd)>> _pumpPad(WidgetTester tester) async {
  final sent = <(String, KeyCmd)>[];
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 340,
          height: 300,
          child: Touchpad(send: (k, c) => sent.add((k, c)), tint: Colors.grey),
        ),
      ),
    ),
  );
  return sent;
}

void main() {
  testWidgets('a short swipe right sends one Right', (tester) async {
    final sent = await _pumpPad(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.byType(Touchpad)),
    );
    await g.moveBy(const Offset(40, 0));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [('KEY_RIGHT', KeyCmd.click)]);
  });

  testWidgets('a longer swipe sends one more step every 56 px', (tester) async {
    final sent = await _pumpPad(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.byType(Touchpad)) - const Offset(100, 0),
    );
    await g.moveBy(const Offset(40, 0));
    await tester.pump();
    await g.moveBy(const Offset(60, 0));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [('KEY_RIGHT', KeyCmd.click), ('KEY_RIGHT', KeyCmd.click)]);
  });

  testWidgets('swipe and hold: Press after 420 ms, Release on lift', (
    tester,
  ) async {
    final sent = await _pumpPad(tester);
    final g = await tester.startGesture(
      tester.getCenter(find.byType(Touchpad)),
    );
    await g.moveBy(const Offset(0, -40));
    await tester.pump(const Duration(milliseconds: 500));
    await g.up();
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [
      ('KEY_UP', KeyCmd.click),
      ('KEY_UP', KeyCmd.press),
      ('KEY_UP', KeyCmd.release),
    ]);
  });

  testWidgets('a tap is OK', (tester) async {
    final sent = await _pumpPad(tester);
    await tester.tap(find.byType(Touchpad));
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [('KEY_ENTER', KeyCmd.click)]);
  });

  testWidgets('a second finger is ignored', (tester) async {
    final sent = await _pumpPad(tester);
    final c = tester.getCenter(find.byType(Touchpad));
    final g1 = await tester.startGesture(c);
    final g2 = await tester.startGesture(c + const Offset(0, 50));
    await g2.moveBy(const Offset(60, 0));
    await g2.up();
    await g1.up();
    await tester.pump(const Duration(seconds: 1));
    expect(sent, [('KEY_ENTER', KeyCmd.click)]);
  });

  testWidgets('the D-pad fits its box', (tester) async {
    final a = FakeActions()..padMode = PadMode.buttons;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: ControlBox(actions: a, tint: Colors.grey),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('dpad'))),
      const Size(184, 184),
    );
  });

  testWidgets('in a roomy box the D-pad grows to 300, arrows and OK with it', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1200, 1500);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final a = FakeActions()..padMode = PadMode.buttons;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 380,
            height: 420,
            child: ControlBox(actions: a, tint: Colors.grey),
          ),
        ),
      ),
    );
    expect(
      tester.getSize(find.byKey(const ValueKey('dpad'))),
      const Size(300, 300),
    );
    final up = tester.widget<Icon>(
      find.byIcon(Icons.keyboard_arrow_up_rounded),
    );
    expect(up.size, 39);
    final ok = tester.widget<Text>(find.text('OK'));
    expect(ok.style?.fontSize, 22.5);
  });

  testWidgets('in a small box the arrows and OK keep their size', (
    tester,
  ) async {
    final a = FakeActions()..padMode = PadMode.buttons;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 300,
            height: 200,
            child: ControlBox(actions: a, tint: Colors.grey),
          ),
        ),
      ),
    );
    final up = tester.widget<Icon>(
      find.byIcon(Icons.keyboard_arrow_up_rounded),
    );
    expect(up.size, 26);
    final ok = tester.widget<Text>(find.text('OK'));
    expect(ok.style?.fontSize, 15);
  });

  testWidgets('the toggle switches between touchpad and buttons', (
    tester,
  ) async {
    final a = FakeActions()..padMode = PadMode.swipe;
    await tester.pumpWidget(
      MaterialApp(
        home: Center(
          child: SizedBox(
            width: 340,
            height: 300,
            child: ControlBox(actions: a, tint: Colors.grey),
          ),
        ),
      ),
    );
    await tester.tap(find.bySemanticsLabel('Buttons'));
    await tester.pumpAndSettle();
    expect(a.padMode, PadMode.buttons);

    await tester.tap(find.byKey(const ValueKey('dpad-KEY_ENTER')));
    await tester.pump(const Duration(milliseconds: 300));
    expect(a.keys, ['KEY_ENTER']);
  });
}
