import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_remote/app.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/tv/discovery.dart';
import 'package:tv_remote/tv/tv_info.dart';

import 'support/fake_rest.dart';
import 'support/fakes.dart';

void main() {
  testWidgets(
    'app starts, finds the TV, and closes the link when backgrounded',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final store = await TvStore.load();
      final link = FakeLink();
      const q60 = TvInfo(
        name: '[TV] Samsung Q60 Series (55)',
        model: 'QA55Q60TAKXXL',
        powerOn: true,
        mac: '02:AB:CD:EF:12:34',
      );
      final controller = RemoteController(
        store: store,
        deviceName: 'Remora (Test)',
        linkFactory: (tv, onPaired) => link,
        fetchInfo: (ip) async => ip == '192.168.50.36' ? q60 : null,
        localIp: () async => '192.168.50.42',
        discover: (_) async => [const DiscoveredTv('192.168.50.36', q60)],
        restFactory: (_) => FakeRest(),
        pollInterval: const Duration(hours: 1),
      );

      await tester.pumpWidget(
        TvRemoteApp(controller: controller, appVersion: '1.0.0+1'),
      );
      await tester.pumpAndSettle();

      expect(find.text('Samsung Q60 Series (55)'), findsOneWidget);
      expect(find.text('Home screen'), findsOneWidget);

      await tester.tap(find.bySemanticsLabel('Home'));
      await tester.pump(const Duration(milliseconds: 200));
      expect(link.keys, ['KEY_HOME']);

      await tester.tap(find.byTooltip('App settings'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Remora 1.0.0+1'), 200);
      expect(find.text('Remora 1.0.0+1'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      await tester.pump();
      expect(link.closes, 1);
    },
  );
}
