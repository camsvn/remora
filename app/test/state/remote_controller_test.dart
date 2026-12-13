import 'dart:convert';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/tv/discovery.dart';
import 'package:tv_remote/tv/protocol.dart';
import 'package:tv_remote/tv/tv_connection.dart';
import 'package:tv_remote/tv/tv_info.dart';
import 'package:tv_remote/tv/tv_rest.dart';

import '../support/fake_rest.dart';
import '../support/fakes.dart';

const _mac = '02:AB:CD:EF:12:34';
const _q60On = TvInfo(
  name: '[TV] Samsung Q60 Series (55)',
  model: 'QA55Q60TAKXXL',
  powerOn: true,
  mac: _mac,
);
const _q60Standby = TvInfo(
  name: '[TV] Samsung Q60 Series (55)',
  model: 'QA55Q60TAKXXL',
  powerOn: false,
  mac: _mac,
);
const _saved = SavedTv(
  ip: '192.168.50.36',
  name: '[TV] Samsung Q60 Series (55)',
  model: 'QA55Q60TAKXXL',
  mac: _mac,
);
const _device = 'Remora (Pixel 7)';

/// Test harness: a controller wired to scriptable fakes and a hand-moved
/// clock. Polling is off; tests call `tick()` themselves.
class Rig {
  Rig(this.store);

  final TvStore store;
  final link = FakeLink();
  final rest = FakeRest();
  final Map<String, TvInfo?> answering = {};
  String? phoneIp = '192.168.50.42';
  List<DiscoveredTv> found = [];
  int discoverCalls = 0;
  final wakes = <(String, String)>[];
  Object? wakeError;
  Completer<void>? infoGate;
  DateTime now = DateTime(2026, 12, 12, 20);
  void Function(String? token, String fingerprint)? onPaired;
  late final RemoteController c = RemoteController(
    store: store,
    deviceName: _device,
    linkFactory: (tv, paired) {
      onPaired = paired;
      return link;
    },
    fetchInfo: (ip) async {
      final g = infoGate;
      if (g != null) await g.future;
      return answering[ip];
    },
    localIp: () async => phoneIp,
    discover: (ip) async {
      discoverCalls++;
      return found;
    },
    wake: (mac, ip) async {
      final e = wakeError;
      if (e != null) throw e;
      wakes.add((mac, ip));
    },
    restFactory: (ip) => rest,
    now: () => now,
    pollInterval: const Duration(hours: 1),
  );

  void later(int seconds) => now = now.add(Duration(seconds: seconds));

  /// Lets the background connect (and anything it starts) finish.
  Future<void> settle() => pumpEventQueue();

  static Future<Rig> make({
    List<SavedTv> saved = const [],
    String? selected,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final store = await TvStore.load();
    for (final t in saved) {
      await store.upsert(t);
    }
    if (selected != null) await store.select(selected);
    return Rig(store);
  }
}

/// A rig whose saved, paired TV is on and connected.
Future<Rig> onRig({SavedTv tv = _saved}) async {
  final r = await Rig.make(
    saved: [tv.copyWith(token: 'tok1')],
    selected: _mac,
  );
  r.answering[_saved.ip] = _q60On;
  await r.c.start();
  await r.settle();
  return r;
}

void main() {
  group('start', () {
    test('a saved TV that answers is used directly and connected', () async {
      final r = await onRig();

      expect(r.c.view.state, RemoteState.on);
      expect(r.discoverCalls, 0);
      expect(r.link.connects, 1);
      expect(r.c.view.name, '[TV] Samsung Q60 Series (55)');
    });

    test('a TV that answers in standby is off, and not connected', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.answering[_saved.ip] = _q60Standby;

      await r.c.start();
      await r.settle();

      expect(r.c.view.state, RemoteState.off);
      expect(r.link.connects, 0);
    });

    test(
      'a saved TV at a new IP is found again by MAC and the IP saved',
      () async {
        final r = await Rig.make(
          saved: [_saved.copyWith(token: 'tok1')],
          selected: _mac,
        );
        r.found = [const DiscoveredTv('192.168.50.51', _q60On)];

        await r.c.start();

        expect(r.c.tv?.ip, '192.168.50.51');
        expect(r.c.tv?.token, 'tok1');
        expect((await TvStore.load()).selected?.ip, '192.168.50.51');
      },
    );

    test('one TV found on first launch is selected without asking', () async {
      final r = await Rig.make();
      r.found = [const DiscoveredTv('192.168.50.36', _q60On)];

      await r.c.start();
      await r.settle();

      expect(r.c.choices, isEmpty);
      expect(r.c.tv?.mac, _mac);
      expect(r.c.view.state, RemoteState.on);
    });

    test('several TVs found on first launch are offered as choices', () async {
      final r = await Rig.make();
      const bedroom = TvInfo(
        name: 'Bedroom TV',
        model: 'UA43',
        powerOn: true,
        mac: '00:11:22:33:44:55',
      );
      r.found = [
        const DiscoveredTv('192.168.50.36', _q60On),
        const DiscoveredTv('192.168.50.80', bedroom),
      ];

      await r.c.start();
      expect(r.c.choices, hasLength(2));
      expect(r.c.view.state, RemoteState.start);

      await r.c.choose(r.c.choices.last);

      expect(r.c.choices, isEmpty);
      expect(r.c.tv?.name, 'Bedroom TV');
      expect((await TvStore.load()).selected?.mac, '00:11:22:33:44:55');
    });

    test('no Wi-Fi address and no reachable TV is noWifi', () async {
      final r = await Rig.make();
      r.phoneIp = null;

      await r.c.start();

      expect(r.c.view.state, RemoteState.noWifi);
      expect(r.discoverCalls, 0);
    });

    test('a saved TV that cannot be found is kept, and shown off', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);

      await r.c.start();

      expect(r.c.tv?.ip, _saved.ip);
      expect(r.c.view.state, RemoteState.off);
    });

    test('a saved TV whose MAC was never learned is unreachable', () async {
      final noMac = SavedTv(ip: _saved.ip, name: 'TV', model: '');
      final r = await Rig.make(saved: [noMac], selected: _saved.ip);

      await r.c.start();

      expect(r.c.view.state, RemoteState.unreachable);
    });

    test('nothing saved and nothing found is noTv', () async {
      final r = await Rig.make();

      await r.c.start();

      expect(r.c.tv, isNull);
      expect(r.c.view.state, RemoteState.noTv);
    });

    test('before the first answer the state is start', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      expect(r.c.view.state, RemoteState.start);
    });
  });

  group('states from polling', () {
    test(
      'one missed answer keeps on; two with the socket down is off',
      () async {
        final r = await onRig();
        r.link.drop();
        r.answering.remove(_saved.ip);

        await r.c.tick();
        expect(r.c.view.state, RemoteState.on);

        await r.c.tick();
        expect(r.c.view.state, RemoteState.off);
      },
    );

    test('missed answers while the socket is open still count as on', () async {
      final r = await onRig();
      r.answering.remove(_saved.ip);

      await r.c.tick();
      await r.c.tick();
      await r.c.tick();

      expect(r.c.view.state, RemoteState.on);
    });

    test('TV switched off with its own remote: off within two polls (Review Focus 3)', () async {
      final r = await onRig();
      r.answering[_saved.ip] = _q60Standby;

      await r.c.tick();
      await r.c.tick();

      expect(r.c.view.state, RemoteState.off);
      expect(r.c.view.open, isNull);
      expect(r.link.closes, greaterThan(0));
    });

    test(
      'a failed connect while the TV answers is unreachable, then retried',
      () async {
        final r = await Rig.make(
          saved: [_saved.copyWith(token: 'tok1')],
          selected: _mac,
        );
        r.answering[_saved.ip] = _q60On;
        r.link.connectError = const TvUnreachable();
        await r.c.start();
        await r.settle();

        expect(r.c.view.state, RemoteState.unreachable);

        r.link.connectError = null;
        r.later(1);
        await r.c.tick();
        await r.settle();

        expect(r.c.view.state, RemoteState.on);
        expect(r.link.connects, 2);
      },
    );

    test('a connect is not retried before its backoff is up', () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 'tok1')],
        selected: _mac,
      );
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvUnreachable();
      await r.c.start();
      await r.settle();

      await r.c.tick();
      await r.settle();

      expect(r.link.connects, 1);
    });

    test('phone off the Wi-Fi with a saved TV is noWifi, not off', () async {
      final r = await onRig();
      r.link.drop();
      r.answering.remove(_saved.ip);
      r.phoneIp = null;

      await r.c.tick();
      await r.c.tick();

      expect(r.c.view.state, RemoteState.noWifi);
    });
  });

  group('pairing', () {
    test('no token: pairing at once, with the seconds left', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.answering[_saved.ip] = _q60On;
      r.link.connectGate = Completer<void>();
      r.link.isPairing = true;

      await r.c.start();
      expect(r.c.view.state, RemoteState.pairing);
      expect(r.c.view.pairLeft, 30);

      r.later(10);
      expect(r.c.view.pairLeft, 20);

      r.link.isPairing = false;
      r.link.connectGate!.complete();
      await r.settle();
      expect(r.c.view.state, RemoteState.on);
    });

    test('with a token, a connect counts as pairing only after 2 s', () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 't')],
        selected: _mac,
      );
      r.answering[_saved.ip] = _q60On;
      r.link.connectGate = Completer<void>();

      await r.c.start();
      expect(r.c.view.state, RemoteState.on);

      r.later(3);
      expect(r.c.view.state, RemoteState.pairing);
      r.link.connectGate!.complete();
      await r.settle();
    });

    test('denied sticks until reconnect', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvDenied();
      await r.c.start();
      await r.settle();
      expect(r.c.view.state, RemoteState.denied);

      r.later(60);
      await r.c.tick();
      await r.settle();
      expect(r.c.view.state, RemoteState.denied);
      expect(r.link.connects, 1);

      r.link.connectError = null;
      await r.c.reconnect();
      await r.settle();
      expect(r.c.view.state, RemoteState.on);
    });

    test('nobody pressing Allow is pairTimeout until reconnect', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvAllowTimeout();
      await r.c.start();
      await r.settle();
      expect(r.c.view.state, RemoteState.pairTimeout);

      r.link.connectError = null;
      await r.c.reconnect();
      await r.settle();
      expect(r.c.view.state, RemoteState.on);
    });

    test('a changed certificate sticks until Pair again', () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 't', fingerprint: 'ab')],
        selected: _mac,
      );
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvCertChanged();
      await r.c.start();
      await r.settle();
      expect(r.c.view.state, RemoteState.certChanged);

      await r.c.reconnect();
      await r.settle();
      expect(r.c.view.state, RemoteState.certChanged);

      r.link.connectError = null;
      await r.c.pairAgain();
      await r.settle();
      expect((await TvStore.load()).selected?.token, isNull);
      expect(r.c.view.state, RemoteState.on);
    });

    test('pairing stores the token and certificate fingerprint', () async {
      final r = await onRig();
      r.onPaired!('tok9', 'ff00');
      await Future<void>.delayed(Duration.zero);

      final tv = (await TvStore.load()).selected!;
      expect(tv.token, 'tok9');
      expect(tv.fingerprint, 'ff00');
    });
  });

  group('power', () {
    test('TV on: KEY_POWER, then off for 4 s with taps ignored', () async {
      final r = await onRig();

      expect(await r.c.power(), isNull);
      expect(r.link.keys, ['KEY_POWER']);
      expect(r.c.view.state, RemoteState.off);

      await r.c.power();
      expect(r.link.keys, ['KEY_POWER']);

      r.later(5);
      await r.c.power();
      expect(r.link.keys, ['KEY_POWER', 'KEY_POWER']);
    });

    test('TV off with a known MAC: wakes, then on when it answers', () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 't')],
        selected: _mac,
      );
      await r.c.start();

      expect(await r.c.power(), isNull);
      expect(r.wakes.single, (_mac, _saved.ip));
      expect(r.c.view.state, RemoteState.waking);

      await r.c.power();
      expect(r.wakes, hasLength(1));

      r.answering[_saved.ip] = _q60On;
      await r.c.tick();
      await r.settle();
      expect(r.c.view.state, RemoteState.on);
    });

    test('a wake that gets no answer for 20 s is unreachable', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();
      await r.c.power();

      r.later(21);
      await r.c.tick();

      expect(r.c.view.state, RemoteState.unreachable);
    });

    test('TV off and MAC never learned: says how to enable power-on', () async {
      final noMac = SavedTv(ip: _saved.ip, name: 'TV', model: '');
      final r = await Rig.make(saved: [noMac], selected: _saved.ip);
      await r.c.start();

      final msg = await r.c.power();

      expect(msg, contains('while the TV is on'));
      expect(r.wakes, isEmpty);
    });

    test('a wake signal that cannot be sent says so', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();
      r.wakeError = Exception('no socket');

      expect(await r.c.power(), contains('wake signal'));
      expect(r.c.view.state, isNot(RemoteState.waking));
    });

    test('power is ignored with no Wi-Fi', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.phoneIp = null;
      await r.c.start();
      expect(r.c.view.state, RemoteState.noWifi);

      expect(await r.c.power(), isNull);
      expect(r.wakes, isEmpty);
    });

    test('a second tap during a slow power call is ignored', () async {
      final r = await onRig();
      r.infoGate = Completer<void>();

      final first = r.c.power();
      await r.c.power();
      r.infoGate!.complete();
      await first;

      expect(r.link.keys, ['KEY_POWER']);
    });
  });

  group('lifecycle and discovery retries', () {
    const q60 = DiscoveredTv('192.168.50.36', _q60On);

    test('onPaused closes the link', () async {
      final r = await onRig();

      r.c.onPaused();
      await Future<void>.delayed(Duration.zero);

      expect(r.link.closes, 1);
    });

    test('nothing is sent while the app is in the background', () async {
      final r = await onRig();
      r.c.onPaused();

      await r.c.key('KEY_UP');

      expect(r.link.sent, isEmpty);
    });

    test(
      'no Wi-Fi at first, then joining Wi-Fi finds the TV on the next check',
      () async {
        final r = await Rig.make();
        r.phoneIp = null;
        await r.c.start();

        r.phoneIp = '192.168.50.42';
        r.found = [q60];
        await r.c.tick();
        await r.settle();

        expect(r.c.tv?.ip, q60.ip);
        expect(r.c.view.state, RemoteState.on);
      },
    );

    test(
      'nothing found, then the TV turned on is found on the next check',
      () async {
        final r = await Rig.make();
        await r.c.start();
        expect(r.c.view.state, RemoteState.noTv);

        r.found = [q60];
        await r.c.tick();
        await r.settle();

        expect(r.c.tv?.ip, q60.ip);
        expect(r.c.view.state, RemoteState.on);
      },
    );

    test(
      'a poll only fills in a missing MAC; it never replaces a known one',
      () async {
        final r = await onRig();
        r.answering[_saved.ip] = const TvInfo(
          name: 'Other',
          model: '',
          powerOn: true,
          mac: '00:11:22:33:44:55',
        );

        await r.c.tick();

        expect(r.c.tv?.mac, _mac);
        expect(r.c.knownTvs, hasLength(1));
      },
    );

    test("switching TVs drops the old TV's error", () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 't', fingerprint: 'ab')],
        selected: _mac,
      );
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvCertChanged();
      await r.c.start();
      await r.settle();
      expect(r.c.view.state, RemoteState.certChanged);

      r.link.connectError = null;
      r.answering['192.168.50.77'] = const TvInfo(
        name: '[TV] Bedroom',
        model: 'UA43AU7000',
        powerOn: true,
        mac: '00:11:22:33:44:55',
      );
      expect(await r.c.addByIp('192.168.50.77'), isTrue);
      await r.settle();

      expect(r.c.tv?.ip, '192.168.50.77');
      expect(r.c.view.state, RemoteState.on);
    });

    test(
      'addByIp adds a TV that answers and rejects one that does not',
      () async {
        final r = await Rig.make();
        r.answering['192.168.50.36'] = _q60On;

        expect(await r.c.addByIp('192.168.50.99'), isFalse);
        expect(await r.c.addByIp('192.168.50.36'), isTrue);
        expect(r.c.tv?.mac, _mac);
      },
    );
  });

  group('held keys', () {
    test('a key still held after 8 s is released', () async {
      final r = await onRig();
      await r.c.key('KEY_RIGHT', cmd: KeyCmd.press);

      r.later(7);
      await r.c.tick();
      expect(_cmds(r.link), ['Press KEY_RIGHT']);

      r.later(2);
      await r.c.tick();
      expect(_cmds(r.link), ['Press KEY_RIGHT', 'Release KEY_RIGHT']);
    });

    test('a released key is not released again', () async {
      final r = await onRig();
      await r.c.key('KEY_RIGHT', cmd: KeyCmd.press);
      await r.c.key('KEY_RIGHT', cmd: KeyCmd.release);

      r.later(9);
      await r.c.tick();

      expect(_cmds(r.link), ['Press KEY_RIGHT', 'Release KEY_RIGHT']);
    });

    test('going to the background releases held keys before closing (Review Focus 1)', () async {
      final r = await onRig();
      final order = <String>[];
      r.link.onSend = (c) => order.add('send ${_cmd(c)}');
      r.link.onClose = () => order.add('close');
      await r.c.key('KEY_DOWN', cmd: KeyCmd.press);

      r.c.onPaused();
      await r.settle();

      expect(order, ['send Press KEY_DOWN', 'send Release KEY_DOWN', 'close']);
    });

    test(
      'keys held when the link drops are released after it reconnects',
      () async {
        final r = await onRig();
        await r.c.key('KEY_UP', cmd: KeyCmd.press);

        r.link.drop();
        r.later(2);
        await r.c.tick();
        await r.settle();

        expect(r.link.connects, 2);
        expect(_cmds(r.link), ['Press KEY_UP', 'Release KEY_UP']);
      },
    );
  });

  group('typing and the TV keyboard', () {
    test(
      'typing faster than the TV sends only the latest text (Review Focus 5)',
      () async {
        final r = await onRig();
        r.link.gate = Completer<void>();

        final a = r.c.typeText('a');
        final b = r.c.typeText('ab');
        final c = r.c.typeText('abc');
        r.link.gate!.complete();
        r.link.gate = null;
        await Future.wait([a, b, c]);
        await r.settle();

        expect(_texts(r.link), ['a', 'abc']);
      },
    );

    test('textEnd waits for the text still on its way', () async {
      final r = await onRig();
      r.link.gate = Completer<void>();

      final a = r.c.typeText('a');
      final b = r.c.typeText('ab');
      final end = r.c.textEnd();
      r.link.gate!.complete();
      r.link.gate = null;
      await Future.wait([a, b, end]);

      expect(
        [for (final c in r.link.sent) (c['params'] as Map)['TypeOfRemote']],
        ['SendInputString', 'SendInputString', 'SendInputEnd'],
      );
      expect(_texts(r.link), ['a', 'ab']);
    });

    test('textEnd ends input', () async {
      final r = await onRig();
      await r.c.textEnd();
      expect(r.link.sent.single['params'], {'TypeOfRemote': 'SendInputEnd'});
    });

    test(
      'the TV keyboard opening shows in the view, and a drop clears it',
      () async {
        final r = await onRig();

        r.link.eventsOut.add(const ImeChanged(true));
        expect(r.c.view.ime, isTrue);

        r.link.eventsOut.add(const ImeChanged(false));
        expect(r.c.view.ime, isFalse);

        r.link.eventsOut.add(const ImeChanged(true));
        r.link.drop();
        expect(r.c.view.ime, isFalse);
      },
    );
  });

  group('app row', () {
    const youtube = '111299001912';
    const appleTv = '3201807016597';

    test('the row is the built-ins, then the added apps', () async {
      final r = await onRig(
        tv: _saved.copyWith(
          apps: const [RowApp('Apple TV', appleTv, added: true)],
        ),
      );
      expect(r.c.apps.map((a) => a.appId), [
        ...builtInApps.map((a) => a.appId),
        appleTv,
      ]);
    });

    test('launch opens the app over REST', () async {
      final r = await onRig();
      expect(await r.c.launch(youtube), isNull);
      expect(r.rest.calls, contains('launch $youtube'));
    });

    test('a launch that fails says which app', () async {
      final r = await onRig();
      r.rest.launchError = const RestError('no');
      expect(await r.c.launch(youtube), "Couldn't open YouTube");
    });

    test('an ID not in the row is refused without asking the TV', () async {
      final r = await onRig();
      expect(await r.c.launch('999'), 'Unknown app');
      expect(r.rest.count('launch'), 0);
    });

    test('adding an app checks it with the TV and saves it', () async {
      final r = await onRig();
      r.rest.apps[appleTv] = const AppState(
        name: 'Apple TV',
        running: false,
        visible: false,
      );

      final app = await r.c.addApp(appleTv);

      expect(app.name, 'Apple TV');
      expect(app.added, isTrue);
      expect(r.c.apps.last.appId, appleTv);
      expect((await TvStore.load()).selected!.apps.single.appId, appleTv);
    });

    test('adding an app already in the row returns it without asking the TV (Review Focus 2)', () async {
      final r = await onRig();

      final app = await r.c.addApp(youtube);

      expect(app.name, 'YouTube');
      expect(r.rest.count('appInfo'), 0);
      expect(r.c.apps.where((a) => a.appId == youtube), hasLength(1));
    });

    test('adding an app the TV does not have says so', () async {
      final r = await onRig();
      await expectLater(
        r.c.addApp(appleTv),
        throwsA(
          isA<AppError>().having(
            (e) => e.message,
            'message',
            "The TV doesn't have that app",
          ),
        ),
      );
    });

    test('adding a malformed ID says so', () async {
      final r = await onRig();
      await expectLater(
        r.c.addApp('a/b'),
        throwsA(
          isA<AppError>().having(
            (e) => e.message,
            'message',
            "That doesn't look like an app ID",
          ),
        ),
      );
    });

    test('a long app name is cut to 40 characters', () async {
      final r = await onRig();
      r.rest.apps[appleTv] = AppState(
        name: 'A' * 60,
        running: false,
        visible: false,
      );
      expect((await r.c.addApp(appleTv)).name, hasLength(40));
    });

    test(
      'removing an added app saves the row; a built-in one is refused',
      () async {
        final r = await onRig(
          tv: _saved.copyWith(
            apps: const [RowApp('Apple TV', appleTv, added: true)],
          ),
        );

        await r.c.removeApp(appleTv);
        expect(r.c.apps.any((a) => a.appId == appleTv), isFalse);
        expect((await TvStore.load()).selected!.apps, isEmpty);

        await expectLater(
          r.c.removeApp(youtube),
          throwsA(
            isA<AppError>().having(
              (e) => e.message,
              'message',
              "Built-in apps can't be removed",
            ),
          ),
        );
      },
    );
  });

  group('open app', () {
    const youtube = '111299001912';
    const netflix = '3201907018807';

    test(
      'the scan marks the visible app open, and checks it first next time',
      () async {
        final r = await onRig();
        r.rest.apps[netflix] = const AppState(
          name: 'Netflix',
          running: true,
          visible: false,
        );
        r.rest.apps[youtube] = const AppState(
          name: 'YouTube',
          running: true,
          visible: true,
        );

        await r.c.scanOpenApp();
        expect(r.c.view.open, youtube);

        r.rest.calls.clear();
        await r.c.scanOpenApp();
        expect(r.rest.calls.first, 'appInfo $youtube');
      },
    );

    test('no visible app means the home screen', () async {
      final r = await onRig();
      r.rest.apps[youtube] = const AppState(
        name: 'YouTube',
        running: true,
        visible: false,
      );

      await r.c.scanOpenApp();

      expect(r.c.view.open, isNull);
    });

    test('an error ends the pass and keeps the last answer', () async {
      final r = await onRig();
      r.rest.apps[youtube] = const AppState(
        name: 'YouTube',
        running: true,
        visible: true,
      );
      await r.c.scanOpenApp();

      r.rest.appInfoError = const RestError('slow');
      await r.c.scanOpenApp();

      expect(r.c.view.open, youtube);
    });

    test('the TV going off clears the open app (Review Focus 3)', () async {
      final r = await onRig();
      r.rest.apps[youtube] = const AppState(
        name: 'YouTube',
        running: true,
        visible: true,
      );
      await r.c.scanOpenApp();

      r.answering[_saved.ip] = _q60Standby;
      await r.c.tick();
      r.rest.apps.clear();
      r.answering[_saved.ip] = _q60On;
      await r.c.tick();
      await r.settle();

      expect(r.c.view.open, isNull);
    });
  });

  group('volume', () {
    test('the level is read after connecting', () async {
      final r = await onRig();
      expect(r.c.view.volume, 9);
      expect(r.c.view.muted, isFalse);
    });

    test(
      'a TV without UPnP shows no level, and is asked again 30 s later',
      () async {
        final r = await Rig.make(
          saved: [_saved.copyWith(token: 't')],
          selected: _mac,
        );
        r.answering[_saved.ip] = _q60On;
        r.rest.volumeError = const RestError('no UPnP');
        await r.c.start();
        await r.settle();
        expect(r.c.view.volume, isNull);

        r.rest.volumeError = null;
        r.later(10);
        await r.c.tick();
        expect(r.c.view.volume, isNull);

        r.later(25);
        await r.c.tick();
        expect(r.c.view.volume, 9);
      },
    );

    test('a volume key reads the TV level again', () async {
      final r = await onRig();
      r.rest.volume = 10;

      await r.c.key('KEY_VOLUP');
      await r.settle();

      expect(r.c.view.volume, 10);
    });

    test('a Press of a volume key does not read; its Release does', () async {
      final r = await onRig();
      final before = r.rest.count('getVolume');

      await r.c.key('KEY_VOLUP', cmd: KeyCmd.press);
      await r.settle();
      expect(r.rest.count('getVolume'), before);

      await r.c.key('KEY_VOLUP', cmd: KeyCmd.release);
      await r.settle();
      expect(r.rest.count('getVolume'), before + 1);
    });

    test(
      'quick volume keys during a slow read cause one more read, not one each',
      () async {
        final r = await onRig();
        final before = r.rest.count('getVolume');
        r.rest.volumeGate = Completer<void>();

        await r.c.key('KEY_VOLUP');
        await r.c.key('KEY_VOLUP');
        await r.c.key('KEY_VOLUP');
        r.rest.volumeGate!.complete();
        r.rest.volumeGate = null;
        await r.settle();

        expect(r.rest.count('getVolume') - before, 2);
      },
    );

    test('setVolume clamps to 0-100 and shows the level at once', () async {
      final r = await onRig();

      await r.c.setVolume(140);

      expect(r.rest.setLevels, [100]);
      expect(r.c.view.volume, 100);
    });
  });

  group('keys', () {
    test('a key is forwarded to the link', () async {
      final r = await onRig();
      await r.c.key('KEY_VOLUP');
      expect(r.link.keys, ['KEY_VOLUP']);
    });

    test('invalid key names are ignored', () async {
      final r = await onRig();
      await r.c.key('rm -rf');
      expect(r.link.sent, isEmpty);
    });

    test(
      'a press while the link is not open is dropped and starts a connect',
      () async {
        final r = await Rig.make(
          saved: [_saved.copyWith(token: 't')],
          selected: _mac,
        );
        r.answering[_saved.ip] = _q60On;
        r.link.connectError = const TvUnreachable();
        await r.c.start();
        await r.settle();
        r.link.connectError = null;

        await r.c.key('KEY_UP');
        await r.settle();

        expect(r.link.sent, isEmpty);
        expect(r.link.connects, 2);
      },
    );

    test(
      'a repeat while a send is in flight is dropped; a fresh press still goes',
      () async {
        final r = await onRig();
        r.link.gate = Completer<void>();

        final first = r.c.key('KEY_RIGHT');
        await r.c.key('KEY_RIGHT', repeat: true);
        final fresh = r.c.key('KEY_LEFT');
        r.link.gate!.complete();
        r.link.gate = null;
        await first;
        await fresh;

        expect(r.link.keys, ['KEY_RIGHT', 'KEY_LEFT']);
      },
    );

    test('a send that finds the TV blocked shows denied', () async {
      final r = await onRig();
      r.link.error = const TvDenied();

      await r.c.key('KEY_UP');

      expect(r.c.view.state, RemoteState.denied);
    });
  });

  group('finding the TV again', () {
    const moved = '192.168.50.51';
    const bedroom = TvInfo(
      name: 'Bedroom TV',
      model: 'UA43',
      powerOn: true,
      mac: '00:11:22:33:44:55',
    );

    test(
      'a TV gone silent at its address is found by MAC at its new one',
      () async {
        final r = await onRig();
        final notes = <String>[];
        r.c.notices.listen(notes.add);
        r.link.drop();
        r.answering.remove(_saved.ip);
        r.found = [const DiscoveredTv(moved, _q60On)];
        r.answering[moved] = _q60On;

        await r.c.tick();
        expect(r.discoverCalls, 0, reason: 'one miss is not silence');
        await r.c.tick();
        await r.settle();

        expect(r.discoverCalls, 1);
        expect(r.c.tv?.ip, moved);
        expect(r.c.tv?.token, 'tok1');
        expect((await TvStore.load()).selected?.ip, moved);
        expect(notes, ['Found the TV at its new address, $moved']);
      },
    );

    test(
      'while the TV stays silent the search runs at most every 30 s',
      () async {
        final r = await Rig.make(saved: [_saved], selected: _mac);
        await r.c.start();
        expect(r.discoverCalls, 1, reason: 'start searched already');

        await r.c.tick();
        await r.c.tick();
        expect(r.discoverCalls, 1);

        r.later(31);
        await r.c.tick();
        await r.c.tick();
        expect(r.discoverCalls, 2);
      },
    );

    test('no search while the TV is waking', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.answering[_saved.ip] = _q60Standby;
      await r.c.start();
      r.answering.remove(_saved.ip);
      await r.c.power();
      r.later(5);

      await r.c.tick();
      await r.c.tick();

      expect(r.c.view.state, RemoteState.waking);
      expect(r.discoverCalls, 0);
    });

    test('the unreachable view says where it looked and when it last '
        'connected', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      r.answering[_saved.ip] = _q60Standby;
      await r.c.start();
      r.answering.remove(_saved.ip);
      await r.c.power();
      r.later(21);
      await r.c.tick();
      await r.c.tick();

      expect(r.c.view.state, RemoteState.unreachable);
      expect(r.c.view.ip, _saved.ip);
      expect(r.c.view.answers, isFalse);
      expect(r.c.view.lastSeen, const Duration(seconds: 21));
      expect(r.c.view.canWake, isTrue);
    });

    test('check: nothing anywhere shows every step and notFound', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();

      await r.c.check();

      final c = r.c.view.check!;
      expect(c.outcome, CheckOutcome.notFound);
      expect(
        [for (final s in c.steps) s.kind],
        [CheckKind.wifi, CheckKind.address, CheckKind.search],
      );
      expect(
        [for (final s in c.steps) s.status],
        [CheckStatus.passed, CheckStatus.failed, CheckStatus.failed],
      );
      expect(c.steps[1].ip, _saved.ip);
    });

    test('check: shows each step while it runs', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();
      final gate = r.infoGate = Completer<void>();

      final done = r.c.check();
      await r.settle();
      expect(
        [for (final s in r.c.view.check!.steps) s.status],
        [CheckStatus.passed, CheckStatus.running, CheckStatus.waiting],
      );
      expect(r.c.view.check!.outcome, isNull);

      gate.complete();
      await done;
      expect(r.c.view.check!.outcome, CheckOutcome.notFound);
    });

    test('check: another TV answering is offered instead', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();
      r.found = [const DiscoveredTv('192.168.50.80', bedroom)];

      await r.c.check();

      final c = r.c.view.check!;
      expect(c.outcome, CheckOutcome.otherTv);
      expect(c.other?.info.name, 'Bedroom TV');
      expect(c.steps.last.status, CheckStatus.failed);
    });

    test(
      'check: the TV at a new address is adopted and the check ends',
      () async {
        final r = await Rig.make(
          saved: [_saved.copyWith(token: 'tok1')],
          selected: _mac,
        );
        await r.c.start();
        final notes = <String>[];
        r.c.notices.listen(notes.add);
        r.found = [const DiscoveredTv(moved, _q60On)];
        r.answering[moved] = _q60On;

        await r.c.check();
        await r.settle();

        expect(r.c.tv?.ip, moved);
        expect(r.c.view.check, isNull);
        expect(notes, ['Found the TV at its new address, $moved']);
      },
    );

    test('check: a TV that answers but will not connect is refused', () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 'tok1')],
        selected: _mac,
      );
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvUnreachable();
      await r.c.start();
      await r.settle();
      expect(r.c.view.state, RemoteState.unreachable);
      expect(r.c.view.answers, isTrue);

      await r.c.check();

      final c = r.c.view.check!;
      expect(c.outcome, CheckOutcome.refused);
      expect(
        [for (final s in c.steps) s.kind],
        [CheckKind.wifi, CheckKind.address, CheckKind.link],
      );
      expect(c.steps.last.status, CheckStatus.failed);
      expect(r.link.connects, 2, reason: 'the check connects at once');
    });

    test('check: a TV that answers and connects ends the check', () async {
      final r = await Rig.make(
        saved: [_saved.copyWith(token: 'tok1')],
        selected: _mac,
      );
      r.answering[_saved.ip] = _q60On;
      r.link.connectError = const TvUnreachable();
      await r.c.start();
      await r.settle();
      r.link.connectError = null;

      await r.c.check();

      expect(r.c.view.state, RemoteState.on);
      expect(r.c.view.check, isNull);
    });

    test('check: a TV in standby ends the check on the off card', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();
      r.answering[_saved.ip] = _q60Standby;

      await r.c.check();

      expect(r.c.view.state, RemoteState.off);
      expect(r.c.view.check, isNull);
    });

    test('check: no Wi-Fi stops at the first step', () async {
      final r = await Rig.make(saved: [_saved], selected: _mac);
      await r.c.start();
      r.phoneIp = null;

      await r.c.check();

      expect(r.c.view.state, RemoteState.noWifi);
      expect(r.c.view.check, isNull);
      expect(r.discoverCalls, 1);
    });

    test('removing a TV that is not current keeps the current one', () async {
      const other = SavedTv(
        ip: '192.168.50.80',
        name: 'Bedroom TV',
        model: 'UA43',
        mac: '00:11:22:33:44:55',
      );
      final r = await onRig();
      await r.store.upsert(other);

      await r.c.forget(other);

      expect(r.c.knownTvs.map((t) => t.name), [_saved.name]);
      expect(r.c.tv?.mac, _mac);
      expect(r.c.view.state, RemoteState.on);
    });

    test('removing the current TV moves to the next saved one', () async {
      const other = SavedTv(
        ip: '192.168.50.80',
        name: 'Bedroom TV',
        model: 'UA43',
        mac: '00:11:22:33:44:55',
      );
      final r = await onRig();
      await r.store.upsert(other);

      await r.c.forget(r.c.tv!);

      expect(r.c.tv?.name, 'Bedroom TV');
      expect(r.c.knownTvs, hasLength(1));
      expect(r.link.closes, greaterThan(0));
    });

    test('removing the last TV offers what a search finds, '
        'rather than picking it again', () async {
      final r = await onRig();
      r.found = [const DiscoveredTv('192.168.50.36', _q60On)];

      await r.c.forget(r.c.tv!);

      expect(r.c.tv, isNull);
      expect(r.c.knownTvs, isEmpty);
      expect(r.c.choices, hasLength(1));
      expect(r.c.view.state, RemoteState.start);
      expect((await TvStore.load()).tvs, isEmpty);
    });

    test('removing the last TV with nothing found is noTv', () async {
      final r = await onRig();

      await r.c.forget(r.c.tv!);

      expect(r.c.view.state, RemoteState.noTv);
    });

    test('a saved TV that is not answering can still be chosen', () async {
      const other = SavedTv(
        ip: '192.168.50.80',
        name: 'Bedroom TV',
        model: 'UA43',
        mac: '00:11:22:33:44:55',
      );
      final r = await onRig();
      await r.store.upsert(other);
      await r.store.select(_mac);

      await r.c.selectSaved(other);

      expect(r.c.tv?.name, 'Bedroom TV');
      expect(r.c.view.state, RemoteState.off);
      expect(r.link.closes, greaterThan(0));
    });
  });
}

String _cmd(Map<String, dynamic> c) {
  final p = c['params'] as Map;
  return '${p['Cmd']} ${p['DataOfCmd']}';
}

List<String> _cmds(FakeLink link) => [
  for (final c in link.sent)
    if ((c['params'] as Map)['TypeOfRemote'] == 'SendRemoteKey') _cmd(c),
];

List<String> _texts(FakeLink link) => [
  for (final c in link.sent)
    if ((c['params'] as Map)['TypeOfRemote'] == 'SendInputString')
      utf8.decode(base64.decode((c['params'] as Map)['Cmd'] as String)),
];
