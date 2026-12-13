import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/ui/remote_screen.dart';
import 'package:tv_remote/ui/theme.dart';

import '../support/fake_actions.dart';

const _name = '[TV] Samsung Q60 Series (55)';

Future<FakeActions> _pump(
  WidgetTester tester, {
  Size size = const Size(390, 844),
  PadMode padMode = PadMode.swipe,
  RemoteState state = RemoteState.on,
  Future<Object?> Function()? onOpenSettings,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  final a = FakeActions()
    ..padMode = padMode
    ..view = RemoteView(state: state, name: _name, volume: 9, muted: false);
  await tester.pumpWidget(
    MaterialApp(
      theme: remoteTheme(),
      home: RemoteScreen(actions: a, onOpenSettings: onOpenSettings),
    ),
  );
  await tester.pump(const Duration(milliseconds: 500));
  return a;
}

void main() {
  group('state cards', () {
    const titles = {
      RemoteState.pairing: 'Press Allow on the TV',
      RemoteState.pairTimeout: 'Nobody pressed Allow',
      RemoteState.denied: 'The TV blocked this remote',
      RemoteState.off: 'The TV is off',
      RemoteState.waking: 'Turning the TV on…',
      RemoteState.unreachable: "Can't reach the TV",
      RemoteState.noWifi: 'Connect to the same Wi-Fi as the TV',
      RemoteState.noTv: 'No TV found',
      RemoteState.certChanged: "This TV's identity changed",
    };
    for (final e in titles.entries) {
      testWidgets('${e.key.name} shows "${e.value}"', (tester) async {
        await _pump(tester, state: e.key);
        expect(find.text(e.value), findsOneWidget);
      });
    }

    testWidgets('on shows no card, and the controls take touches', (
      tester,
    ) async {
      final a = await _pump(tester);
      for (final t in titles.values) {
        expect(find.text(t), findsNothing);
      }
      await tester.tap(find.bySemanticsLabel('Home'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.keys, ['KEY_HOME']);
    });

    testWidgets('while a card shows, the controls ignore touches', (
      tester,
    ) async {
      final a = await _pump(tester, state: RemoteState.off);
      await tester.tap(find.bySemanticsLabel('Home'), warnIfMissed: false);
      await tester.pump(const Duration(milliseconds: 200));
      expect(a.keys, isEmpty);
    });

    testWidgets('the card buttons do what they say', (tester) async {
      final a = await _pump(tester, state: RemoteState.certChanged);
      await tester.tap(find.byKey(const ValueKey('card-action')));
      expect(a.pairAgains, 1);

      a.show(const RemoteView(state: RemoteState.unreachable, name: _name));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Check again'));
      expect(a.checks, 1);

      a.show(const RemoteView(state: RemoteState.noTv, name: _name));
      await tester.pump(const Duration(milliseconds: 500));
      await tester.tap(find.text('Search again'));
      expect(a.reconnects, 1);
      await tester.tap(find.text('Add by address'));
      await tester.pumpAndSettle();
      expect(find.text('Add a TV'), findsOneWidget);
    });

    testWidgets('no Wi-Fi: power does nothing', (tester) async {
      final a = await _pump(tester, state: RemoteState.noWifi);
      await tester.tap(find.byKey(const ValueKey('power')));
      await tester.pump();
      expect(a.powers, 0);
    });

    testWidgets('pairing counts down the TV prompt', (tester) async {
      final a = await _pump(tester, state: RemoteState.pairing);
      a.show(
        const RemoteView(state: RemoteState.pairing, name: _name, pairLeft: 24),
      );
      await tester.pump();
      expect(find.textContaining('24 s left'), findsOneWidget);
    });
  });

  group('the TV keyboard', () {
    testWidgets('opening it opens the keyboard sheet; closing it closes it', (
      tester,
    ) async {
      final a = await _pump(tester);
      a.show(const RemoteView(state: RemoteState.on, name: _name, ime: true));
      await tester.pumpAndSettle();
      expect(
        find.text('The TV opened its keyboard, so this opened too'),
        findsOneWidget,
      );

      a.show(const RemoteView(state: RemoteState.on, name: _name));
      await tester.pumpAndSettle();
      expect(find.byType(TextField), findsNothing);
    });
  });

  testWidgets('the dock opens the keypad and More', (tester) async {
    final a = await _pump(tester);
    await tester.tap(find.text('Keypad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('7'));
    await tester.pump(const Duration(milliseconds: 200));
    expect(a.keys, ['KEY_7']);

    await tester.tap(find.bySemanticsLabel('Close number pad'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    expect(find.text('Source'), findsOneWidget);
    expect(find.text('7'), findsNothing);
  });

  testWidgets('the phone keyboard moves only the sheet', (tester) async {
    await _pump(tester);
    // A 48 dp navigation bar. The engine reports padding as
    // max(0, viewPadding - viewInsets), so set both as it would.
    tester.view.viewPadding = const FakeViewPadding(bottom: 48 * 3);
    tester.view.padding = const FakeViewPadding(bottom: 48 * 3);
    await tester.pumpAndSettle();
    const parts = ['box', 'row3', 'lower-panel', 'dock'];
    Map<String, Rect> rects() => {
      for (final p in parts) p: tester.getRect(find.byKey(ValueKey(p))),
    };
    final before = rects();

    await tester.tap(find.text('Keyboard'));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300 * 3);
    tester.view.padding = FakeViewPadding.zero;
    await tester.pumpAndSettle();

    expect(rects(), before);
    expect(
      tester.getBottomLeft(find.byType(TextField)).dy,
      lessThanOrEqualTo(844 - 300),
    );
  });

  testWidgets('Android Back closes an open panel before leaving', (
    tester,
  ) async {
    await _pump(tester);
    await tester.tap(find.text('Keypad'));
    await tester.pumpAndSettle();
    expect(find.text('Prev'), findsOneWidget);

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Prev'), findsNothing);
    expect(find.byType(RemoteScreen), findsOneWidget);

    await tester.tap(find.text('More'));
    await tester.pumpAndSettle();
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.text('Source'), findsNothing);
  });

  group('layout', () {
    const sizes = [Size(360, 640), Size(390, 844), Size(412, 915)];
    const parts = ['header', 'rail', 'box', 'row3', 'lower-panel', 'dock'];
    for (final size in sizes) {
      for (final more in [false, true]) {
        testWidgets('${size.width.toInt()}×${size.height.toInt()}'
            '${more ? ' with More' : ''}: nothing overlaps', (tester) async {
          await _pump(tester, size: size);
          if (more) {
            await tester.tap(find.text('More'));
            await tester.pumpAndSettle();
          }
          final rects = [
            for (final p in parts) tester.getRect(find.byKey(ValueKey(p))),
          ];
          for (var i = 0; i < rects.length; i++) {
            expect(rects[i].height, greaterThan(0), reason: parts[i]);
            expect(
              rects[i].bottom,
              lessThanOrEqualTo(size.height),
              reason: '${parts[i]} is on screen',
            );
            for (var j = i + 1; j < rects.length; j++) {
              final o = rects[i].intersect(rects[j]);
              expect(
                o.width > 0.5 && o.height > 0.5,
                isFalse,
                reason: '${parts[i]} overlaps ${parts[j]}',
              );
            }
          }
          expect(
            tester.getSize(find.byKey(const ValueKey('box'))).height,
            greaterThanOrEqualTo(150),
          );
        });
      }
    }

    for (final size in sizes) {
      for (final more in [false, true]) {
        testWidgets('${size.width.toInt()}×${size.height.toInt()}'
            '${more ? ' with More' : ''}: the lower controls and dock use '
            "the web page's sizes", (tester) async {
          await _pump(tester, size: size);
          // A 24 dp gesture bar.
          tester.view.viewPadding = const FakeViewPadding(bottom: 24 * 3);
          tester.view.padding = const FakeViewPadding(bottom: 24 * 3);
          await tester.pumpAndSettle();
          if (more) {
            await tester.tap(find.text('More'));
            await tester.pumpAndSettle();
          }
          final compact = size.height <= RemoteScreen.compactHeight;
          Rect at(String k) => tester.getRect(find.byKey(ValueKey(k)));
          final row3 = at('row3');
          expect(row3.height, compact ? 60 : 76);
          if (more) {
            // More opens above Back, Home and Play, and volume steps aside.
            expect(find.byKey(const ValueKey('vol')), findsNothing);
            final panel = at('more');
            expect(panel.height, compact ? 40 + 10 + 40 + 10 + 22 : 138);
            expect(row3.top - panel.bottom, 10);
          } else {
            final vol = at('vol');
            expect(vol.height, compact ? 56 : 68);
            expect(vol.top - row3.bottom, 10);
          }
          final lower = at('lower');
          final dock = at('dock');
          expect(dock.height, 48);
          expect(dock.top - lower.bottom, compact ? 10 : 12);
          expect(size.height - 24 - dock.bottom, compact ? 12 : 16);
          expect(dock.left - row3.left, 12);
          expect(row3.right - dock.right, 12);
        });
      }
    }
  });
}
