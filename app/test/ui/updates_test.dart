import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_remote/ui/remote_screen.dart';
import 'package:tv_remote/ui/settings_screen.dart';
import 'package:tv_remote/ui/theme.dart';
import 'package:tv_remote/update/updater.dart';

import '../support/fake_actions.dart';
import '../support/fake_update.dart';

void main() {
  late Directory dir;
  late FakeNet net;
  late FakeHost host;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('remora_upd_ui');
    net = FakeNet()..latest = latestJson('1.2.0');
    host = FakeHost(dir);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  Future<Updater> updater(WidgetTester tester, {String current = '1.1.1'}) =>
      tester
          .runAsync(
            () async => Updater(
              current: current,
              net: net,
              host: host,
              prefs: await SharedPreferences.getInstance(),
            ),
          )
          .then((u) => u!);

  Future<void> pumpSettings(WidgetTester tester, Updater u) async {
    tester.view.physicalSize = const Size(1080, 2400);
    tester.view.devicePixelRatio = 2.75;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        theme: remoteTheme(),
        home: SettingsScreen(
          actions: FakeActions(),
          appVersion: '1.1.1+3',
          updates: u,
        ),
      ),
    );
  }

  Future<void> tap(WidgetTester tester, String label) async {
    await tester.ensureVisible(find.text(label));
    await tester.runAsync(() async {
      await tester.tap(find.text(label));
      // Lets the updater's file and network work finish in real time.
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
  }

  group('Settings › Updates', () {
    testWidgets('checks, then offers the new version with its notes', (
      tester,
    ) async {
      final u = await updater(tester);
      await pumpSettings(tester, u);
      expect(
        find.text('Remora checks for a new version when it opens.'),
        findsOneWidget,
      );

      await tap(tester, 'Check for updates');

      expect(find.text('Remora 1.2.0 is ready'), findsOneWidget);
      expect(find.text('What changed'), findsOneWidget);
      await tap(tester, 'Update');
      expect(host.installed, hasLength(1));
      expect(
        find.text("Android's installer is open. Tap Install there to finish."),
        findsOneWidget,
      );
    });

    testWidgets('says when this is the latest version', (tester) async {
      final u = await updater(tester, current: '1.2.0');
      await pumpSettings(tester, u);
      await tap(tester, 'Check for updates');
      expect(find.text('Remora 1.2.0 is the latest version.'), findsOneWidget);
    });

    testWidgets('a failed check says why and offers Try again', (tester) async {
      net.fail = const SocketException('offline');
      final u = await updater(tester);
      await pumpSettings(tester, u);
      await tap(tester, 'Check for updates');

      expect(find.textContaining("Couldn't reach GitHub"), findsOneWidget);
      net.fail = null;
      await tap(tester, 'Try again');
      expect(find.text('Remora 1.2.0 is ready'), findsOneWidget);
    });

    testWidgets('without permission, says what to allow', (tester) async {
      host.allowed = false;
      final u = await updater(tester);
      await pumpSettings(tester, u);
      await tap(tester, 'Check for updates');
      await tap(tester, 'Update');

      expect(host.settingsOpened, 1);
      expect(find.textContaining('Allow from this source'), findsOneWidget);
    });
  });

  group('on the remote', () {
    testWidgets('a ready update puts a dot on the gear and is announced once', (
      tester,
    ) async {
      final u = await updater(tester);
      await tester.runAsync(u.check);
      var opened = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: remoteTheme(),
          home: RemoteScreen(
            actions: FakeActions(),
            updates: u,
            onOpenSettings: () async {
              opened++;
              return null;
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.byKey(const ValueKey('update-dot')), findsOneWidget);
      expect(find.text('Remora 1.2.0 is ready'), findsOneWidget);
      // Past the snackbar's slide-in, so the tap lands on its button.
      await tester.pump(const Duration(milliseconds: 600));
      await tester.tap(find.widgetWithText(SnackBarAction, 'Update'));
      await tester.pump();
      expect(opened, 1);
      expect(u.takeAnnouncement(), isNull);
    });

    testWidgets('no dot when there is no update', (tester) async {
      final u = await updater(tester, current: '1.2.0');
      await tester.pumpWidget(
        MaterialApp(
          theme: remoteTheme(),
          home: RemoteScreen(actions: FakeActions(), updates: u),
        ),
      );
      expect(find.byKey(const ValueKey('update-dot')), findsNothing);
    });
  });
}
