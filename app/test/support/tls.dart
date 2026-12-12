import 'dart:io';

/// Server-side TLS context presenting one of the certificates in test/fixtures.
/// `tv_leaf` presents the SmartViewSDK chain; `other_leaf` an unrelated cert.
SecurityContext serverContext(String certName) {
  final chain = certName == 'tv_leaf' ? 'tv_chain.pem' : '$certName.pem';
  return SecurityContext()
    ..useCertificateChain('test/fixtures/$chain')
    ..usePrivateKey('test/fixtures/$certName.key');
}
