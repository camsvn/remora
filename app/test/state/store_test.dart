import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'dart:convert';

import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/tv/protocol.dart';

const _q60 = SavedTv(
  ip: '192.168.50.36',
  name: '[TV] Samsung Q60 Series (55)',
  model: 'QA55Q60TAKXXL',
  mac: '02:AB:CD:EF:12:34',
  token: 'tok1',
  fingerprint: 'ab12',
);

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('a saved TV survives a reload', () async {
    await (await TvStore.load()).upsert(_q60);

    final tv = (await TvStore.load()).tvs.single;

    expect(tv.toJson(), _q60.toJson());
    expect(tv.id, '02:AB:CD:EF:12:34');
  });

  group('added apps', () {
    test('an old save without apps loads with none', () async {
      SharedPreferences.setMockInitialValues({
        'tvs': jsonEncode([
          {'ip': '192.168.50.36', 'name': 'TV', 'model': '', 'mac': 'M1'},
        ]),
      });
      expect((await TvStore.load()).tvs.single.apps, isEmpty);
    });

    test('setApps survives a reload', () async {
      final store = await TvStore.load();
      await store.upsert(_q60);
      await store.setApps(_q60.id, const [
        RowApp('Apple TV', '3201807016597', added: true),
      ]);

      final apps = (await TvStore.load()).tvs.single.apps;

      expect(apps.single.name, 'Apple TV');
      expect(apps.single.appId, '3201807016597');
      expect(apps.single.added, isTrue);
    });

    test('an entry with an invalid ID is dropped on load', () async {
      SharedPreferences.setMockInitialValues({
        'tvs': jsonEncode([
          {
            'ip': '192.168.50.36',
            'name': 'TV',
            'model': '',
            'apps': [
              {'name': 'Bad', 'appId': 'a/b'},
              {'name': 'Good', 'appId': '3201807016597'},
            ],
          },
        ]),
      });
      final apps = (await TvStore.load()).tvs.single.apps;
      expect(apps.map((a) => a.name), ['Good']);
    });

    test('upsert of a new IP for the same MAC keeps the apps', () async {
      final store = await TvStore.load();
      await store.upsert(_q60);
      await store.setApps(_q60.id, const [
        RowApp('Apple TV', '3201807016597', added: true),
      ]);

      await store.upsert(_q60.copyWith(ip: '192.168.50.51', apps: const []));

      expect(store.tvs.single.ip, '192.168.50.51');
      expect(store.tvs.single.apps.single.appId, '3201807016597');
    });
  });

  test('id falls back to the IP when the MAC is unknown', () {
    expect(const SavedTv(ip: '10.0.0.2', name: 'TV', model: '').id, '10.0.0.2');
  });

  test('upsert with the same MAC and a new IP updates the entry and keeps the pairing', () async {
    final store = await TvStore.load();
    await store.upsert(_q60);

    await store.upsert(
      const SavedTv(
        ip: '192.168.50.51',
        name: '[TV] Samsung Q60 Series (55)',
        model: 'QA55Q60TAKXXL',
        mac: '02:AB:CD:EF:12:34',
      ),
    );

    final tv = (await TvStore.load()).tvs.single;
    expect(tv.ip, '192.168.50.51');
    expect(tv.token, 'tok1');
    expect(tv.fingerprint, 'ab12');
  });

  test('a TV first saved by IP is merged once its MAC is learned', () async {
    final store = await TvStore.load();
    await store.upsert(
      const SavedTv(ip: '192.168.50.36', name: 'TV', model: ''),
    );
    await store.select('192.168.50.36');

    await store.upsert(_q60);

    final reloaded = await TvStore.load();
    expect(reloaded.tvs, hasLength(1));
    expect(reloaded.selected?.id, '02:AB:CD:EF:12:34');
  });

  test('select persists across reloads', () async {
    final store = await TvStore.load();
    await store.upsert(_q60);
    await store.upsert(
      const SavedTv(
        ip: '192.168.50.80',
        name: 'Bedroom',
        model: '',
        mac: '00:11:22:33:44:55',
      ),
    );

    await store.select('00:11:22:33:44:55');

    expect((await TvStore.load()).selected?.name, 'Bedroom');
  });

  test('remove drops a TV and, if it was selected, the selection', () async {
    final store = await TvStore.load();
    await store.upsert(_q60);
    await store.select(_q60.id);

    await store.remove(_q60.id);

    final again = await TvStore.load();
    expect(again.tvs, isEmpty);
    expect(again.selected, isNull);
  });

  test('forgetPairing clears token and fingerprint only', () async {
    final store = await TvStore.load();
    await store.upsert(_q60);

    await store.forgetPairing(_q60.id);

    final tv = (await TvStore.load()).tvs.single;
    expect(tv.token, isNull);
    expect(tv.fingerprint, isNull);
    expect(tv.ip, _q60.ip);
    expect(tv.mac, _q60.mac);
  });

  test(
    'pad mode defaults to the touchpad, as on the web, and persists buttons',
    () async {
      final store = await TvStore.load();
      expect(store.padMode, PadMode.swipe);

      await store.setPadMode(PadMode.buttons);

      expect((await TvStore.load()).padMode, PadMode.buttons);
    },
  );

  test('corrupt stored data is ignored rather than crashing', () async {
    SharedPreferences.setMockInitialValues({
      'tvs': 'not json',
      'padMode': 'sideways',
    });

    final store = await TvStore.load();

    expect(store.tvs, isEmpty);
    expect(store.padMode, PadMode.swipe);
  });
}
