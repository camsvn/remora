import 'dart:io';
import 'dart:typed_data';

/// Wake-on-LAN magic packet: 6 x 0xFF followed by the MAC 16 times.
/// Accepts `:`/`-` separators or none; throws [FormatException] otherwise.
Uint8List magicPacket(String mac) {
  final hex = mac.replaceAll(RegExp(r'[:\-]'), '');
  if (!RegExp(r'^[0-9a-fA-F]{12}$').hasMatch(hex)) {
    throw FormatException('Not a MAC address', mac);
  }
  final macBytes = [
    for (var i = 0; i < 12; i += 2)
      int.parse(hex.substring(i, i + 2), radix: 16),
  ];
  return Uint8List.fromList([
    ...List.filled(6, 0xFF),
    for (var i = 0; i < 16; i++) ...macBytes,
  ]);
}

/// Sends the magic packet to the LAN broadcast address and to the TV
/// directly, three times each. Needs "Power On with Mobile" on the TV.
Future<void> sendWake(String mac, String tvIp, {int port = 9}) async {
  final packet = magicPacket(mac);
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket.broadcastEnabled = true;
  try {
    final targets = [InternetAddress('255.255.255.255'), InternetAddress(tvIp)];
    for (var i = 0; i < 3; i++) {
      for (final target in targets) {
        await _sendDatagram(socket, packet, target, port);
      }
    }
  } finally {
    socket.close();
  }
}

/// `RawDatagramSocket.send` returns 0 when the socket isn't ready yet (common
/// right after bind); retry briefly so the packet actually leaves.
Future<void> _sendDatagram(
  RawDatagramSocket socket,
  List<int> data,
  InternetAddress to,
  int port,
) async {
  for (var attempt = 0; attempt < 20; attempt++) {
    try {
      if (socket.send(data, to, port) > 0) return;
    } catch (_) {
      return; // e.g. broadcast refused on this network; the direct packet may still land
    }
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}
