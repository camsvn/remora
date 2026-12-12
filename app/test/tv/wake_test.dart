import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/wake.dart';

void main() {
  test('magicPacket is 6 x 0xFF then the MAC 16 times', () {
    final p = magicPacket('02:AB:CD:EF:12:34');
    const mac = [0x02, 0xAB, 0xCD, 0xEF, 0x12, 0x34];

    expect(p, hasLength(102));
    expect(p.sublist(0, 6), List.filled(6, 0xFF));
    for (var i = 0; i < 16; i++) {
      expect(p.sublist(6 + i * 6, 12 + i * 6), mac);
    }
  });

  test('magicPacket accepts dashes, lowercase and no separators', () {
    final expected = magicPacket('02:AB:CD:EF:12:34');
    expect(magicPacket('02-ab-cd-ef-12-34'), expected);
    expect(magicPacket('02ABCDEF1234'), expected);
  });

  test('magicPacket rejects anything that is not 12 hex digits', () {
    expect(() => magicPacket('xyz'), throwsFormatException);
    expect(() => magicPacket('02:AB:CD:EF:12'), throwsFormatException);
  });

  test('sendWake delivers 102-byte packets to the TV address', () async {
    final rx = await RawDatagramSocket.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(rx.close);
    final packets = <int>[];
    final got = Completer<void>();
    rx.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = rx.receive();
      if (d == null) return;
      packets.add(d.data.length);
      if (packets.length >= 3 && !got.isCompleted) got.complete();
    });

    await sendWake('02:AB:CD:EF:12:34', '127.0.0.1', port: rx.port);
    await got.future.timeout(const Duration(seconds: 2));

    expect(packets.every((n) => n == 102), isTrue);
  });
}
