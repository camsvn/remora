import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/discovery.dart';
import 'package:tv_remote/tv/tv_info.dart';
import 'package:tv_remote/ui/remote_screen.dart';
import 'package:tv_remote/ui/settings_screen.dart';
import 'package:tv_remote/ui/theme.dart';

import '../support/fake_actions.dart';

const _bedroom = DiscoveredTv(
  '192.168.50.80',
  TvInfo(
    name: 'Bedroom TV',
    model: 'UA43',
    powerOn: true,
    mac: '00:11:22:33:44:55',
  ),
);
const _q60 = DiscoveredTv(
  '192.168.50.36',
  TvInfo(
    name: '[TV] Samsung Q60 Series (55)',
    model: 'QA55Q60TAKXXL',
    powerOn: true,
    mac: '02:AB:CD:EF:12:34',
  ),
);

Future<FakeActions> _pumpSettings(
  WidgetTester tester, {
  FakeActions? actions,
}) async {
  tester.view.physicalSize = const Size(1080, 2400);
  tester.view.devicePixelRatio = 2.75;
  addTearDown(tester.view.reset);
  final a = actions ?? FakeActions();
  await tester.pumpWidget(
    MaterialApp(
      theme: remoteTheme(),
      home: SettingsScreen(actions: a, appVersion: '1.0.0+1'),
    ),
  );
  return a;
}

Future<void> _addByIp(WidgetTester tester, String ip) async {
  await tester.tap(find.text('Add by IP'));
  await tester.pumpAndSettle();
  await tester.enterText(find.byType(TextField), ip);
  await tester.tap(find.text('Add'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('shows the app version', (tester) async {
    await _pumpSettings(tester);
    expect(find.text('Version 1.0.0+1'), findsOneWidget);
  });

  testWidgets(
    'Add by IP rejects an incomplete address without asking the network',
    (tester) async {
      final a = await _pumpSettings(tester);

      await _addByIp(tester, '192.168.1');

      expect(a.addedIps, isEmpty);
      expect(find.textContaining('like 192.168.1.20'), findsOneWidget);
    },
  );

  testWidgets('Add by IP passes a valid address on and closes on success', (
    tester,
  ) async {
    final a = await _pumpSettings(tester);

    await _addByIp(tester, '192.168.50.36');

    expect(a.addedIps, ['192.168.50.36']);
    expect(find.byType(AlertDialog), findsNothing);
  });

  testWidgets('Add by IP says so when no TV answers', (tester) async {
    final a = await _pumpSettings(
      tester,
      actions: FakeActions()..addByIpResult = false,
    );

    await _addByIp(tester, '192.168.50.99');

    expect(a.addedIps, ['192.168.50.99']);
    expect(find.text('No Samsung TV answered at that address'), findsOneWidget);
  });

  testWidgets('Pair again and Scan again call the controller', (tester) async {
    final a = await _pumpSettings(tester);

    await tester.tap(find.text('Pair again'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Scan again'));
    await tester.pumpAndSettle();

    expect(a.pairAgains, 1);
    expect(a.rescans, 1);
  });

  testWidgets('tapping a discovered TV selects it', (tester) async {
    final a = await _pumpSettings(
      tester,
      actions: FakeActions()..discovered = [_bedroom],
    );

    await tester.tap(find.text('Bedroom TV'));
    await tester.pumpAndSettle();

    expect(a.chosen.single.ip, '192.168.50.80');
  });

  testWidgets('the remote screen offers a picker when several TVs were found', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    final a = FakeActions()..choices = [_q60, _bedroom];
    await tester.pumpWidget(
      MaterialApp(
        theme: remoteTheme(),
        home: RemoteScreen(actions: a),
      ),
    );

    expect(find.text('Bedroom TV'), findsOneWidget);
    expect(find.text('192.168.50.36'), findsOneWidget);
    await tester.tap(find.text('Bedroom TV'));
    await tester.pump();

    expect(a.chosen.single.ip, '192.168.50.80');
  });

  testWidgets('the gear opens settings', (tester) async {
    var opened = 0;
    await tester.pumpWidget(
      MaterialApp(
        theme: remoteTheme(),
        home: RemoteScreen(
          actions: FakeActions(),
          onOpenSettings: () => opened++,
        ),
      ),
    );

    await tester.tap(find.byTooltip('App settings'));

    expect(opened, 1);
  });
}
