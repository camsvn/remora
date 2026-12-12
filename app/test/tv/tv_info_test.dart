import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/tv_info.dart';

import '../support/fake_info_server.dart';

void main() {
  test('parses the Q60 info response', () async {
    final server = await startFakeInfoServer();
    addTearDown(() => server.close(force: true));

    final info = await fetchTvInfo('127.0.0.1', port: server.port);

    expect(info, isNotNull);
    expect(info!.name, '[TV] Samsung Q60 Series (55)');
    expect(info.model, 'QA55Q60TAKXXL');
    expect(info.mac, '02:AB:CD:EF:12:34');
    expect(info.powerOn, isTrue);
  });

  test('PowerState other than "on" means the TV is off', () async {
    final server = await startFakeInfoServer(powerState: 'standby');
    addTearDown(() => server.close(force: true));

    final info = await fetchTvInfo('127.0.0.1', port: server.port);

    expect(info!.powerOn, isFalse);
  });

  test('a non-Samsung answer is not a TV', () async {
    final server = await startFakeInfoServer(body: '{"hello":"world"}');
    addTearDown(() => server.close(force: true));

    expect(await fetchTvInfo('127.0.0.1', port: server.port), isNull);
  });

  test('a closed port gives null quickly', () async {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = probe.port;
    await probe.close();

    final sw = Stopwatch()..start();
    expect(await fetchTvInfo('127.0.0.1', port: port), isNull);
    expect(sw.elapsed, lessThan(const Duration(seconds: 2)));
  });

  test('a server that never answers gives null after the timeout', () async {
    final server = await startFakeInfoServer(hang: true);
    addTearDown(() => server.close(force: true));

    const timeout = Duration(milliseconds: 300);
    final sw = Stopwatch()..start();
    expect(
      await fetchTvInfo('127.0.0.1', port: server.port, timeout: timeout),
      isNull,
    );
    expect(sw.elapsed, lessThan(timeout + const Duration(milliseconds: 500)));
  });
}
