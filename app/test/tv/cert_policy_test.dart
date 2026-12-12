import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/cert_policy.dart';

import '../support/tls.dart';

/// Starts a TLS server presenting [certName]; returns it and keeps clients open.
Future<SecureServerSocket> _server(String certName) async {
  final s = await SecureServerSocket.bind(
    InternetAddress.loopbackIPv4,
    0,
    serverContext(certName),
  );
  s.listen((_) {}, onError: (_) {});
  return s;
}

/// Connects with [policy] deciding bad certificates; returns the cert seen,
/// or throws if the handshake is refused.
Future<X509Certificate> _connect(int port, CertPolicy policy) async {
  final sock = await SecureSocket.connect(
    '127.0.0.1',
    port,
    onBadCertificate: (c) => policy.accept(c, '127.0.0.1', port),
  );
  final cert = sock.peerCertificate!;
  await sock.close();
  return cert;
}

void main() {
  test('unpinned policy accepts the TV and records its fingerprint', () async {
    final server = await _server('tv_leaf');
    addTearDown(server.close);
    final policy = CertPolicy(tvIp: '127.0.0.1', port: server.port);

    final cert = await _connect(server.port, policy);

    expect(policy.seenFingerprint, certFingerprint(cert));
    expect(policy.seenFingerprint, matches(RegExp(r'^[0-9a-f]{64}$')));
  });

  test('a different host is refused', () async {
    final server = await _server('tv_leaf');
    addTearDown(server.close);
    final policy = CertPolicy(tvIp: '10.0.0.9', port: server.port);

    await expectLater(
      _connect(server.port, policy),
      throwsA(isA<HandshakeException>()),
    );
    expect(policy.seenFingerprint, isNull);
  });

  test('the right host on another port is refused', () async {
    final server = await _server('tv_leaf');
    addTearDown(server.close);
    final policy = CertPolicy(tvIp: '127.0.0.1', port: server.port + 1);

    await expectLater(
      _connect(server.port, policy),
      throwsA(isA<HandshakeException>()),
    );
  });

  test('a pinned fingerprint accepts only that certificate', () async {
    final tv = await _server('tv_leaf');
    addTearDown(tv.close);
    final learn = CertPolicy(tvIp: '127.0.0.1', port: tv.port);
    await _connect(tv.port, learn);
    final pin = learn.seenFingerprint!;

    final other = await _server('other_leaf');
    addTearDown(other.close);
    await expectLater(
      _connect(
        other.port,
        CertPolicy(tvIp: '127.0.0.1', port: other.port, pinnedFingerprint: pin),
      ),
      throwsA(isA<HandshakeException>()),
    );

    final again = CertPolicy(
      tvIp: '127.0.0.1',
      port: tv.port,
      pinnedFingerprint: pin,
    );
    await _connect(tv.port, again);
    expect(again.seenFingerprint, pin);
  });
}
