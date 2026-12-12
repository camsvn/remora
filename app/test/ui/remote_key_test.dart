import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/protocol.dart';
import 'package:tv_remote/ui/remote_key.dart';

/// Pumps one [RemoteKey] and records what it sends and every haptic.
class _Rig {
  final sent = <(String, KeyCmd)>[];
  final haptics = <String>[];
}

Future<_Rig> _pump(
  WidgetTester tester, {
  String keyName = 'KEY_VOLUP',
  Haptic haptic = Haptic.tap,
}) async {
  final r = _Rig();
  tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
    SystemChannels.platform,
    (call) async {
      if (call.method == 'HapticFeedback.vibrate') {
        r.haptics.add(call.arguments as String);
      }
      return null;
    },
  );
  await tester.pumpWidget(
    MaterialApp(
      home: Center(
        child: SizedBox(
          width: 80,
          height: 80,
          child: RemoteKey(
            keyName: keyName,
            send: (k, cmd) => r.sent.add((k, cmd)),
            haptic: haptic,
            child: const Text('K'),
          ),
        ),
      ),
    ),
  );
  return r;
}

Future<void> _hold(WidgetTester tester, Duration d) async {
  final g = await tester.startGesture(tester.getCenter(find.text('K')));
  await tester.pump(d);
  await g.up();
  await tester.pump(const Duration(milliseconds: 200));
}

void main() {
  testWidgets('a quick tap sends one Click', (tester) async {
    final r = await _pump(tester);
    await _hold(tester, const Duration(milliseconds: 50));
    expect(r.sent, [('KEY_VOLUP', KeyCmd.click)]);
  });

  testWidgets('a hold sends Press, then Release on lift', (tester) async {
    final r = await _pump(tester);
    await _hold(tester, const Duration(seconds: 1));
    expect(r.sent, [
      ('KEY_VOLUP', KeyCmd.press),
      ('KEY_VOLUP', KeyCmd.release),
    ]);
  });

  testWidgets('moving more than 10 px before it fires sends nothing', (
    tester,
  ) async {
    final r = await _pump(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('K')));
    await tester.pump(const Duration(milliseconds: 30));
    await g.moveBy(const Offset(0, 15));
    await tester.pump(const Duration(milliseconds: 300));
    await g.up();
    await tester.pump();
    expect(r.sent, isEmpty);
  });

  testWidgets('sliding off after a Press still sends the Release', (
    tester,
  ) async {
    final r = await _pump(tester);
    final g = await tester.startGesture(tester.getCenter(find.text('K')));
    await tester.pump(const Duration(milliseconds: 300));
    await g.moveBy(const Offset(0, 40));
    await tester.pump();
    await g.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(r.sent, [
      ('KEY_VOLUP', KeyCmd.press),
      ('KEY_VOLUP', KeyCmd.release),
    ]);
  });

  testWidgets('play/pause: taps alternate, starting with Play', (tester) async {
    final r = await _pump(tester, keyName: 'PLAYPAUSE');
    await _hold(tester, const Duration(milliseconds: 50));
    await _hold(tester, const Duration(milliseconds: 50));
    expect(r.sent, [('KEY_PLAY', KeyCmd.click), ('KEY_PAUSE', KeyCmd.click)]);
  });

  testWidgets('play/pause: a hold of 600 ms repeats the last key', (
    tester,
  ) async {
    final r = await _pump(tester, keyName: 'PLAYPAUSE');
    await _hold(tester, const Duration(milliseconds: 50));
    await _hold(tester, const Duration(milliseconds: 700));
    expect(r.sent, [('KEY_PLAY', KeyCmd.click), ('KEY_PLAY', KeyCmd.click)]);
  });

  testWidgets('one buzz per press, even for a long hold', (tester) async {
    final r = await _pump(tester, haptic: Haptic.tick);
    await _hold(tester, const Duration(seconds: 1));
    expect(r.haptics, ['HapticFeedbackType.selectionClick']);
  });

  testWidgets('a second finger is ignored', (tester) async {
    final r = await _pump(tester);
    final c = tester.getCenter(find.text('K'));
    final g1 = await tester.startGesture(c);
    final g2 = await tester.startGesture(c + const Offset(4, 0));
    await tester.pump(const Duration(milliseconds: 50));
    await g2.up();
    await g1.up();
    await tester.pump(const Duration(milliseconds: 200));
    expect(r.sent, [('KEY_VOLUP', KeyCmd.click)]);
  });
}
