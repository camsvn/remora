import 'dart:io';

import 'package:crypto/crypto.dart';

/// Lowercase hex SHA-256 of the certificate's DER bytes.
String certFingerprint(X509Certificate cert) =>
    sha256.convert(cert.der).toString();

/// Decides whether to accept a certificate that failed normal validation.
///
/// Samsung TVs present a self-signed `SmartViewSDK` chain issued for
/// 127.0.0.1, so normal validation always fails. Trust on first use: accept
/// any certificate from the selected TV's control port until a pairing pins
/// its fingerprint, then accept only that fingerprint. Anything else
/// (another host, another port) is refused.
class CertPolicy {
  CertPolicy({required this.tvIp, required this.port, this.pinnedFingerprint});

  final String tvIp;
  final int port;
  final String? pinnedFingerprint;

  String? _seen;
  bool _rejectedPin = false;

  /// Fingerprint of the last certificate this policy accepted.
  String? get seenFingerprint => _seen;

  /// True once the TV presented a certificate other than the pinned one, as
  /// opposed to the connection failing for some other reason (a Wi-Fi blip,
  /// a TV still booting).
  bool get rejectedPin => _rejectedPin;

  bool accept(X509Certificate cert, String host, int port) {
    if (host != tvIp || port != this.port) return false;
    final fp = certFingerprint(cert);
    if (pinnedFingerprint != null && fp != pinnedFingerprint) {
      _rejectedPin = true;
      return false;
    }
    _seen = fp;
    return true;
  }
}
