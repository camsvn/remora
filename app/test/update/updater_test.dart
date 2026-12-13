import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_remote/update/updater.dart';

import '../support/fake_update.dart';

void main() {
  late Directory dir;
  late FakeNet net;
  late FakeHost host;
  late DateTime now;

  Future<Updater> make({String current = '1.1.1'}) async => Updater(
    current: current,
    net: net,
    host: host,
    prefs: await SharedPreferences.getInstance(),
    now: () => now,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    dir = Directory.systemTemp.createTempSync('remora_upd');
    net = FakeNet()..latest = latestJson('1.2.0');
    host = FakeHost(dir);
    now = DateTime(2026, 12, 13, 9);
  });
  tearDown(() => dir.deleteSync(recursive: true));

  group('checking', () {
    test('finds a newer release', () async {
      final u = await make();
      await u.check();
      expect(u.stage, UpdateStage.available);
      expect(u.release!.version, '1.2.0');
      expect(u.ready, isTrue);
    });

    test('says so when this is the latest', () async {
      final u = await make(current: '1.2.0');
      await u.check();
      expect(u.stage, UpdateStage.upToDate);
      expect(u.ready, isFalse);
    });

    test('an older release on GitHub is not an update', () async {
      final u = await make(current: '1.3.0');
      await u.check();
      expect(u.stage, UpdateStage.upToDate);
    });

    test('a failed check says what happened', () async {
      net.fail = const SocketException('offline');
      final u = await make();
      await u.check();
      expect(u.stage, UpdateStage.failed);
      expect(u.error, contains("Couldn't reach GitHub"));
    });
  });

  group('checking at launch', () {
    test('at most once every 12 hours, and quietly', () async {
      final u = await make();
      await u.checkIfDue();
      expect(net.checks, 1);

      now = now.add(const Duration(hours: 11));
      await u.checkIfDue();
      expect(net.checks, 1);

      now = now.add(const Duration(hours: 2));
      net.fail = const SocketException('offline');
      await u.checkIfDue();
      expect(net.checks, 2);
      expect(u.stage, isNot(UpdateStage.failed));
    });

    test('a release found earlier is still ready after a restart', () async {
      await (await make()).checkIfDue();
      final again = await make();
      expect(again.ready, isTrue);
      expect(again.release!.version, '1.2.0');
      expect(again.stage, UpdateStage.available);
    });

    test('forgets that release once the app is that version', () async {
      await (await make()).checkIfDue();
      final updated = await make(current: '1.2.0');
      expect(updated.ready, isFalse);
    });
  });

  group('announcing', () {
    test('a new version is announced once', () async {
      final u = await make();
      expect(u.takeAnnouncement(), isNull);
      await u.check();
      expect(u.takeAnnouncement()!.version, '1.2.0');
      expect(u.takeAnnouncement(), isNull);
      expect((await make()).takeAnnouncement(), isNull);
    });
  });

  group('updating', () {
    test('downloads, checks the file and opens the installer', () async {
      final u = await make();
      await u.check();
      final seen = <double?>[];
      u.addListener(() => seen.add(u.progress));
      await u.update();

      expect(seen, contains(0.5));
      expect(host.installed.single, endsWith('remora-1.2.0.apk'));
      expect(File(host.installed.single).readAsBytesSync(), apkBytes);
      expect(u.stage, UpdateStage.installing);
    });

    test('a damaged download is thrown away, not installed', () async {
      net.latest = latestJson('1.2.0', digest: '00' * 32);
      final u = await make();
      await u.check();
      await u.update();

      expect(host.installed, isEmpty);
      expect(u.stage, UpdateStage.failed);
      expect(u.error, contains('damaged'));
      expect(dir.listSync(recursive: true).whereType<File>(), isEmpty);
    });

    test('uses the .sha256 file when GitHub gives no digest', () async {
      final latest = latestJson('1.2.0');
      ((latest['assets'] as List).first as Map).remove('digest');
      (latest['assets'] as List).add({
        'name': 'remora-1.2.0.apk.sha256',
        'size': 80,
        'browser_download_url': 'https://example.test/remora-1.2.0.apk.sha256',
      });
      net.latest = latest;
      final u = await make();
      await u.check();
      await u.update();
      expect(host.installed, hasLength(1));
    });

    test(
      'without permission to install, asks for it and keeps the file',
      () async {
        host.allowed = false;
        final u = await make();
        await u.check();
        await u.update();

        expect(host.settingsOpened, 1);
        expect(host.installed, isEmpty);
        expect(u.stage, UpdateStage.needsPermission);

        host.allowed = true;
        await u.update();
        expect(net.downloads, 1);
        expect(host.installed, hasLength(1));
      },
    );
  });
}
