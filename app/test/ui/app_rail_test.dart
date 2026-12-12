import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/tv/protocol.dart';
import 'package:tv_remote/ui/app_rail.dart';
import 'package:tv_remote/ui/app_sheet.dart';
import 'package:tv_remote/ui/header.dart';

import '../support/fake_actions.dart';

const _youtube = '111299001912';
const _netflix = '3201907018807';
const _appleTv = '3201807016597';

/// The header and the app row together, as on the remote screen.
Future<(FakeActions, List<String>, List<RowApp>)> _pumpTop(
  WidgetTester tester, {
  FakeActions? actions,
}) async {
  final a = actions ?? FakeActions();
  final adds = <String>[];
  final removes = <RowApp>[];
  final opening = Opening();
  addTearDown(opening.dispose);
  await tester.pumpWidget(
    MaterialApp(
      home: Scaffold(
        body: Column(
          children: [
            RemoteHeader(actions: a, opening: opening, onOpenSettings: () {}),
            AppRail(
              actions: a,
              opening: opening,
              onAdd: () => adds.add('+'),
              onRemove: removes.add,
            ),
          ],
        ),
      ),
    ),
  );
  return (a, adds, removes);
}

void main() {
  testWidgets('tapping Netflix launches it and says it is opening', (
    tester,
  ) async {
    final (a, _, _) = await _pumpTop(tester);

    await tester.tap(find.byKey(const ValueKey('app-$_netflix')));
    await tester.pump();

    expect(a.launched, [_netflix]);
    expect(find.text('Opening Netflix…'), findsOneWidget);

    await tester.pump(const Duration(seconds: 9));
    expect(find.text('Home screen'), findsOneWidget);
  });

  testWidgets('a failed launch shows why', (tester) async {
    final a = FakeActions()..launchResult = "Couldn't open Netflix";
    await _pumpTop(tester, actions: a);

    await tester.tap(find.byKey(const ValueKey('app-$_netflix')));
    await tester.pump();
    await tester.pump();

    expect(find.text("Couldn't open Netflix"), findsOneWidget);
  });

  testWidgets('Hotstar has no ID yet, so it does nothing', (tester) async {
    final (a, _, _) = await _pumpTop(tester);

    await tester.tap(find.text('Hotstar'));
    await tester.pump();

    expect(a.launched, isEmpty);
  });

  testWidgets('the open app has a ring, and the status names it', (
    tester,
  ) async {
    final a = FakeActions()
      ..view = const RemoteView(
        state: RemoteState.on,
        name: 'TV',
        open: _youtube,
      );
    await _pumpTop(tester, actions: a);

    expect(find.byKey(const ValueKey('ring-$_youtube')), findsOneWidget);
    expect(find.byKey(const ValueKey('ring-$_netflix')), findsNothing);
    expect(find.text('YouTube is open'), findsOneWidget);
  });

  testWidgets('+ asks to add; a long press on an added app asks to remove', (
    tester,
  ) async {
    final a = FakeActions()
      ..apps = [
        ...builtInApps,
        const RowApp('Apple TV', _appleTv, added: true),
      ];
    final (_, adds, removes) = await _pumpTop(tester, actions: a);

    await tester.tap(find.byKey(const ValueKey('app-add')));
    expect(adds, ['+']);

    await tester.longPress(find.byKey(const ValueKey('app-$_appleTv')));
    expect(removes.single.appId, _appleTv);
  });

  testWidgets('a long press on a built-in app says it cannot be removed', (
    tester,
  ) async {
    final (_, _, removes) = await _pumpTop(tester);

    await tester.longPress(find.byKey(const ValueKey('app-$_netflix')));
    await tester.pump();

    expect(removes, isEmpty);
    expect(find.text("Built-in apps can't be removed"), findsOneWidget);
  });

  testWidgets('the power button is green while the TV is off', (tester) async {
    final a = FakeActions()
      ..view = const RemoteView(state: RemoteState.off, name: 'TV');
    await _pumpTop(tester, actions: a);

    final icon = tester.widget<Icon>(
      find.descendant(
        of: find.byKey(const ValueKey('power')),
        matching: find.byType(Icon),
      ),
    );
    expect(icon.color, const Color(0xFF4FD8A4));
    expect(find.text('Off'), findsOneWidget);
  });

  testWidgets('power shows its message', (tester) async {
    final a = FakeActions()
      ..powerResult = 'Open the app once while the TV is on';
    await _pumpTop(tester, actions: a);

    await tester.tap(find.byKey(const ValueKey('power')));
    await tester.pump();
    await tester.pump();

    expect(a.powers, 1);
    expect(find.text('Open the app once while the TV is on'), findsOneWidget);
  });

  group('app sheet', () {
    Future<(FakeActions, List<int>)> pumpSheet(
      WidgetTester tester, {
      RowApp? removing,
      FakeActions? actions,
    }) async {
      final a = actions ?? FakeActions();
      final closed = <int>[];
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: AppSheet(
                actions: a,
                removing: removing,
                onClose: () => closed.add(1),
              ),
            ),
          ),
        ),
      );
      return (a, closed);
    }

    testWidgets('adding checks the ID with the TV', (tester) async {
      final (a, closed) = await pumpSheet(tester);
      expect(
        find.text('Paste an app ID. The TV checks it before adding.'),
        findsOneWidget,
      );

      await tester.enterText(find.byType(TextField), ' $_appleTv ');
      await tester.tap(find.text('Check and add'));
      await tester.pump();

      expect(a.addedApps, [_appleTv]);
      expect(find.text('Added App $_appleTv'), findsOneWidget);
      await tester.pump(const Duration(seconds: 2));
      expect(closed, [1]);
    });

    testWidgets('an error replaces the hint', (tester) async {
      final a = FakeActions()
        ..appError = const AppError("The TV doesn't have that app");
      await pumpSheet(tester, actions: a);

      await tester.enterText(find.byType(TextField), '123');
      await tester.tap(find.text('Check and add'));
      await tester.pump();

      expect(find.text("The TV doesn't have that app"), findsOneWidget);
      expect(
        find.text('Paste an app ID. The TV checks it before adding.'),
        findsNothing,
      );
    });

    testWidgets('remove asks first, then removes', (tester) async {
      final (a, closed) = await pumpSheet(
        tester,
        removing: const RowApp('Apple TV', _appleTv, added: true),
      );

      expect(find.text('Remove Apple TV from the app row?'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      await tester.tap(find.text('Remove'));
      await tester.pump();

      expect(a.removedApps, [_appleTv]);
      expect(closed, [1]);
    });

    testWidgets('Cancel closes without asking the TV', (tester) async {
      final (a, closed) = await pumpSheet(tester);
      await tester.tap(find.text('Cancel'));
      expect(closed, [1]);
      expect(a.addedApps, isEmpty);
    });
  });
}
