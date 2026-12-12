import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/ui/dock.dart';
import 'package:tv_remote/ui/keyboard_sheet.dart';
import 'package:tv_remote/ui/keypad_sheet.dart';
import 'package:tv_remote/ui/lower.dart';

import '../support/fake_actions.dart';

Future<void> _pump(WidgetTester tester, Widget child) => tester.pumpWidget(
  MaterialApp(
    home: Scaffold(
      body: Align(
        alignment: Alignment.bottomCenter,
        child: SizedBox(width: 390, child: child),
      ),
    ),
  ),
);

FakeActions _withVolume(int? v, {bool muted = false}) => FakeActions()
  ..view = RemoteView(
    state: RemoteState.on,
    name: 'TV',
    volume: v,
    muted: v == null ? null : muted,
  );

void _ignore(DockTab _) {}

void main() {
  group('volume bar', () {
    testWidgets('shows the TV level', (tester) async {
      await _pump(tester, VolumeBar(actions: _withVolume(9)));
      expect(find.text('9'), findsOneWidget);
    });

    testWidgets('a tap in the middle mutes', (tester) async {
      final a = _withVolume(9);
      await _pump(tester, VolumeBar(actions: a));
      await tester.tap(find.byKey(const ValueKey('vol-mid')));
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.keys, ['KEY_MUTE']);
    });

    testWidgets('a drag across sets the level and never mutes', (tester) async {
      final a = _withVolume(20);
      await _pump(tester, VolumeBar(actions: a));
      final mid = find.byKey(const ValueKey('vol-mid'));
      final w = tester.getSize(mid).width;

      final g = await tester.startGesture(tester.getCenter(mid));
      for (var i = 0; i < 10; i++) {
        await g.moveBy(Offset(w / 20, 0));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await g.up();
      await tester.pump(const Duration(milliseconds: 400));

      expect(a.keys, isEmpty);
      expect(a.volumes, isNotEmpty);
      expect(a.volumes.last, 40);
      expect(find.text('40'), findsOneWidget);
    });

    testWidgets('no level: says Volume, and a drag sends nothing', (
      tester,
    ) async {
      final a = _withVolume(null);
      await _pump(tester, VolumeBar(actions: a));
      expect(find.text('Volume'), findsOneWidget);

      await tester.drag(
        find.byKey(const ValueKey('vol-mid')),
        const Offset(80, 0),
      );
      await tester.pump(const Duration(milliseconds: 400));

      expect(a.volumes, isEmpty);
      expect(a.keys, isEmpty);
    });

    testWidgets('muted says so', (tester) async {
      await _pump(tester, VolumeBar(actions: _withVolume(9, muted: true)));
      expect(find.text('Muted'), findsOneWidget);
    });

    testWidgets('− and + send their keys', (tester) async {
      final a = _withVolume(9);
      await _pump(tester, VolumeBar(actions: a));
      await tester.tap(find.bySemanticsLabel('Volume up'));
      await tester.tap(find.bySemanticsLabel('Volume down'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.keys, ['KEY_VOLUP', 'KEY_VOLDOWN']);
    });
  });

  group('lower area', () {
    testWidgets('More keeps Back, Home and Play, and hides the volume bar', (
      tester,
    ) async {
      final a = _withVolume(9);
      await _pump(tester, LowerArea(actions: a, more: true));
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('Back'), findsOneWidget);
      expect(find.bySemanticsLabel('Home'), findsOneWidget);
      expect(find.bySemanticsLabel('Play or pause'), findsOneWidget);
      expect(find.byType(VolumeBar), findsNothing);

      await tester.tap(find.text('Source'));
      await tester.tap(find.bySemanticsLabel('Red'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.keys, ['KEY_SOURCE', 'KEY_RED']);
    });

    testWidgets('without More: the row and the volume bar', (tester) async {
      final a = _withVolume(9);
      await _pump(tester, LowerArea(actions: a, more: false));
      await tester.pumpAndSettle();

      expect(find.byType(VolumeBar), findsOneWidget);
      expect(find.text('Source'), findsNothing);
      await tester.tap(find.bySemanticsLabel('Home'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.keys, ['KEY_HOME']);
    });
  });

  testWidgets('the dock reports its tabs', (tester) async {
    final taps = <DockTab>[];
    await _pump(tester, Dock(current: null, onTap: taps.add));
    await tester.tap(find.text('Keyboard'));
    await tester.tap(find.text('Keypad'));
    await tester.tap(find.text('More'));
    expect(taps, [DockTab.keyboard, DockTab.keypad, DockTab.more]);
  });

  testWidgets(
    'the dock puts labels beside icons and a pill under the open tab',
    (tester) async {
      await _pump(tester, const Dock(current: DockTab.more, onTap: _ignore));
      await tester.pumpAndSettle();
      final icon = tester.getCenter(find.byIcon(Icons.more_horiz_rounded));
      final label = tester.getRect(find.text('More'));
      expect(icon.dy, closeTo(label.center.dy, 1));
      expect(icon.dx, lessThan(label.left));
      final pill = tester.getRect(find.byKey(const ValueKey('dock-ind')));
      expect(pill.contains(label.center), isTrue);
    },
  );

  group('keyboard sheet', () {
    testWidgets('each change replaces the TV text; closing ends input', (
      tester,
    ) async {
      final a = FakeActions();
      var closed = 0;
      await _pump(
        tester,
        KeyboardSheet(actions: a, auto: false, onClose: () => closed++),
      );

      await tester.enterText(find.byType(TextField), 'a');
      await tester.enterText(find.byType(TextField), 'ab');
      expect(a.texts, ['a', 'ab']);

      await tester.tap(find.bySemanticsLabel('Close keyboard'));
      await tester.pump();
      expect(closed, 1);
    });

    testWidgets('Enter ends input, then presses Enter on the TV', (
      tester,
    ) async {
      final a = FakeActions();
      var closed = 0;
      await _pump(
        tester,
        KeyboardSheet(actions: a, auto: false, onClose: () => closed++),
      );

      await tester.enterText(find.byType(TextField), 'stranger things');
      await tester.testTextInput.receiveAction(TextInputAction.search);
      await tester.pump();
      await tester.pump();

      expect(a.textEnds, 1);
      expect(a.keys, ['KEY_ENTER']);
      expect(closed, 1);
    });

    testWidgets('opened by the TV: says so and waits for a tap to type', (
      tester,
    ) async {
      await _pump(
        tester,
        KeyboardSheet(actions: FakeActions(), auto: true, onClose: () {}),
      );
      expect(
        find.text('The TV opened its keyboard, so this opened too'),
        findsOneWidget,
      );
      expect(find.text('Tap to type'), findsOneWidget);
      final field = tester.widget<TextField>(find.byType(TextField));
      expect(field.focusNode?.hasFocus ?? false, isFalse);
    });
  });

  testWidgets('keypad sends digits and shows them', (tester) async {
    final a = FakeActions();
    await _pump(tester, KeypadSheet(actions: a, onClose: () {}));

    await tester.tap(find.text('5'));
    await tester.tap(find.text('0'));
    await tester.tap(find.text('Prev'));
    await tester.pump(const Duration(milliseconds: 200));

    expect(a.keys, ['KEY_5', 'KEY_0', 'KEY_PRECH']);
    expect(find.text('50'), findsOneWidget);
  });
}
