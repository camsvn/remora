import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/protocol.dart';
import 'package:tv_remote/tv/tv_connection.dart';

import '../support/fake_tv_server.dart';

/// Waits (briefly) until [cond] holds.
Future<void> _until(
  bool Function() cond, {
  Duration max = const Duration(seconds: 2),
}) async {
  final sw = Stopwatch()..start();
  while (!cond() && sw.elapsed < max) {
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late FakeTvServer server;
  final paired = <(String?, String)>[];

  TvConnection conn({
    String? token,
    String? pinned,
    Duration allowTimeout = const Duration(seconds: 30),
    int? port,
  }) {
    final c = TvConnection(
      ip: '127.0.0.1',
      deviceName: 'Remora (Test Phone)',
      token: token,
      pinnedFingerprint: pinned,
      onPaired: (t, fp) => paired.add((t, fp)),
      port: port ?? server.port,
      allowTimeout: allowTimeout,
    );
    addTearDown(c.close);
    return c;
  }

  setUp(() => paired.clear());
  tearDown(() => server.close());

  group('connect and events', () {
    test('connect pairs without sending a key', () async {
      server = await FakeTvServer.start();
      final c = conn();
      expect(c.isOpen, isFalse);

      await c.connect();

      expect(c.isOpen, isTrue);
      expect(paired.single.$1, 'tok1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(server.received, isEmpty);
    });

    test('the TV keyboard opening and closing comes out as events', () async {
      server = await FakeTvServer.start();
      final c = conn();
      final events = <LinkEvent>[];
      c.events.listen(events.add);
      await c.connect();

      server.sendToClients({'event': 'ms.remote.imeStart'});
      server.sendToClients({'event': 'ms.remote.imeEnd'});
      await _until(() => events.length == 2);

      expect(events.map((e) => (e as ImeChanged).open), [true, false]);
    });

    test(
      'a dropped socket reports LinkDropped and is no longer open',
      () async {
        server = await FakeTvServer.start();
        final c = conn();
        final events = <LinkEvent>[];
        c.events.listen(events.add);
        await c.connect();

        await server.dropClients();
        await _until(() => events.isNotEmpty);

        expect(events.single, isA<LinkDropped>());
        expect(c.isOpen, isFalse);
      },
    );

    test('closing the link is not reported as a drop', () async {
      server = await FakeTvServer.start();
      final c = conn();
      final events = <LinkEvent>[];
      c.events.listen(events.add);
      await c.connect();

      await c.close();
      await Future<void>.delayed(const Duration(milliseconds: 100));

      expect(events, isEmpty);
      expect(c.isOpen, isFalse);
    });

    test('connect throws TvDenied when the TV blocks the phone', () async {
      server = await FakeTvServer.start(mode: FakeMode.unauthorized);
      await expectLater(conn().connect(), throwsA(isA<TvDenied>()));
    });
  });

  test(
    'first send pairs, reports token and fingerprint, and delivers the key',
    () async {
      server = await FakeTvServer.start();
      final c = conn();

      await c.send(keyCommand('KEY_UP'));
      await _until(() => server.received.isNotEmpty);

      expect(server.received.single, keyCommand('KEY_UP'));
      expect(paired.single.$1, 'tok1');
      expect(paired.single.$2, matches(RegExp(r'^[0-9a-f]{64}$')));
      expect(
        server.connectUris.first.queryParameters.containsKey('token'),
        isFalse,
      );
      expect(c.isPairing, isFalse);
    },
  );

  test('a stored token is sent on connect', () async {
    server = await FakeTvServer.start();
    await conn(token: 'tok1').send(keyCommand('KEY_UP'));

    expect(server.connectUris.single.queryParameters['token'], 'tok1');
  });

  test('blocked on the TV throws TvDenied', () async {
    server = await FakeTvServer.start(mode: FakeMode.unauthorized);
    await expectLater(
      conn().send(keyCommand('KEY_UP')),
      throwsA(isA<TvDenied>()),
    );
  });

  test(
    'TV reporting that nobody pressed Allow throws TvAllowTimeout',
    () async {
      server = await FakeTvServer.start(mode: FakeMode.timeOut);
      await expectLater(
        conn().send(keyCommand('KEY_UP')),
        throwsA(isA<TvAllowTimeout>()),
      );
    },
  );

  test(
    'no answer within allowTimeout throws TvAllowTimeout, and isPairing is true meanwhile',
    () async {
      server = await FakeTvServer.start(mode: FakeMode.silent);
      final c = conn(allowTimeout: const Duration(milliseconds: 400));

      final sw = Stopwatch()..start();
      final pending = expectLater(
        c.send(keyCommand('KEY_UP')),
        throwsA(isA<TvAllowTimeout>()),
      );
      await _until(() => c.isPairing);
      expect(c.isPairing, isTrue);
      await pending;

      expect(sw.elapsed, lessThan(const Duration(seconds: 1)));
      expect(c.isPairing, isFalse);
    },
  );

  test('a dropped connection is re-opened and the command delivered', () async {
    server = await FakeTvServer.start();
    final c = conn();
    await c.send(keyCommand('KEY_UP'));
    await _until(() => server.received.length == 1);

    await server.dropClients();
    // Let the close reach the client, as it does when a TV restarts between
    // presses. (A press racing the close frame itself is undetectable: the TV
    // never acknowledges key commands.)
    await Future<void>.delayed(const Duration(milliseconds: 200));
    await c.send(keyCommand('KEY_DOWN'));
    await _until(() => server.received.length == 2);

    expect(server.received.last, keyCommand('KEY_DOWN'));
    expect(server.connectUris, hasLength(2));
    expect(server.connectUris.last.queryParameters['token'], 'tok1');
  });

  test(
    'a certificate other than the pinned one throws TvCertChanged',
    () async {
      server = await FakeTvServer.start();
      await conn().send(keyCommand('KEY_UP'));
      final pin = paired.single.$2;
      await server.close();

      server = await FakeTvServer.start(certName: 'other_leaf');
      await expectLater(
        conn(pinned: pin).send(keyCommand('KEY_UP')),
        throwsA(isA<TvCertChanged>()),
      );
      expect(server.received, isEmpty);
    },
  );

  test('nothing listening throws TvUnreachable', () async {
    server = await FakeTvServer.start();
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final closedPort = probe.port;
    await probe.close();

    await expectLater(
      conn(port: closedPort).send(keyCommand('KEY_UP')),
      throwsA(isA<TvUnreachable>()),
    );
  });

  // ---- final review fixes ----

  test(
    'closing while the Allow prompt is up abandons that press: '
    'Allow afterwards neither delivers it nor pairs, and the socket closes',
    () async {
      server = await FakeTvServer.start(mode: FakeMode.silent);
      final c = conn();

      final sending = c.send(keyCommand('KEY_POWER'));
      await _until(() => c.isPairing);
      await c.close();
      await expectLater(sending, throwsA(isA<TvUnreachable>()));

      server.acceptPending();
      await Future<void>.delayed(const Duration(milliseconds: 300));

      expect(server.received, isEmpty);
      expect(paired, isEmpty);
      expect(server.closedClients, 1);
    },
  );

  test('a closed link refuses further sends instead of reconnecting', () async {
    server = await FakeTvServer.start();
    final c = conn();
    await c.send(keyCommand('KEY_UP'));
    await c.close();

    await expectLater(
      c.send(keyCommand('KEY_DOWN')),
      throwsA(isA<TvUnreachable>()),
    );
    expect(server.connectUris, hasLength(1));
  });

  test(
    'isConnecting is true from the first press until the TV answers',
    () async {
      server = await FakeTvServer.start(mode: FakeMode.silent);
      final c = conn();
      expect(c.isConnecting, isFalse);

      final sending = c.send(keyCommand('KEY_UP'));
      expect(c.isConnecting, isTrue);
      await _until(() => c.isPairing);
      expect(c.isConnecting, isTrue);

      server.acceptPending();
      await sending;
      expect(c.isConnecting, isFalse);
      expect(c.isPairing, isFalse);
    },
  );

  test('a pinned TV that drops the connection mid-handshake is unreachable, '
      'not a changed certificate', () async {
    server = await FakeTvServer.start();
    final dropper = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(dropper.close);
    dropper.listen((s) => s.destroy());

    await expectLater(
      conn(pinned: 'ab' * 32, port: dropper.port).send(keyCommand('KEY_UP')),
      throwsA(isA<TvUnreachable>()),
    );
  });
}
