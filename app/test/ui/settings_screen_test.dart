import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/state/remote_controller.dart';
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

void main() {
  testWidgets('shows the app version', (tester) async {
    await _pumpSettings(tester);
    expect(find.text('Remora 1.0.0+1'), findsOneWidget);
  });

  testWidgets('shows the current TV and its address', (tester) async {
    await _pumpSettings(tester);
    expect(find.text('Samsung Q60 Series (55)'), findsOneWidget);
    expect(find.text('192.168.50.36'), findsOneWidget);
  });

  testWidgets('Pair again calls the controller and says what to do next', (
    tester,
  ) async {
    final a = await _pumpSettings(tester);

    await tester.tap(find.text('Pair again'));
    await tester.pumpAndSettle();

    expect(a.pairAgains, 1);
    expect(
      find.text('Press any button on the remote, then Allow on the TV'),
      findsOneWidget,
    );
  });

  testWidgets('Switch, add or remove TVs goes back to the TVs sheet', (
    tester,
  ) async {
    final a = FakeActions()..knownTvs = [];
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: remoteTheme(),
        home: Builder(
          builder: (context) => RemoteScreen(
            actions: a,
            onOpenSettings: () => Navigator.of(context).push<Object?>(
              MaterialPageRoute(
                builder: (_) => SettingsScreen(actions: a, appVersion: '1'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byTooltip('App settings'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Switch, add or remove TVs'));
    await tester.pumpAndSettle();

    expect(find.byType(SettingsScreen), findsNothing);
    expect(find.text('TVs'), findsOneWidget);
  });

  testWidgets('the remote screen offers a picker when several TVs were found', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    // Several TVs found and none chosen yet: no TV, state start.
    final a = FakeActions()
      ..tv = null
      ..view = const RemoteView(state: RemoteState.start, name: 'No TV yet')
      ..choices = [_q60, _bedroom];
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
          onOpenSettings: () async {
            opened++;
            return null;
          },
        ),
      ),
    );

    await tester.tap(find.byTooltip('App settings'));

    expect(opened, 1);
  });
}
