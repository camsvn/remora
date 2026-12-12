import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// What the TV reports about itself at `http://<tv>:8001/api/v2/`.
/// The TV only answers while it is on.
class TvInfo {
  const TvInfo({
    required this.name,
    required this.model,
    required this.powerOn,
    this.mac,
  });

  final String name;
  final String model;
  final bool powerOn;

  /// Wi-Fi MAC, needed for Wake-on-LAN.
  final String? mac;
}

/// Asks [ip] whether it is a Samsung TV. Null if it doesn't answer in time,
/// errors, or isn't a Samsung TV.
Future<TvInfo?> fetchTvInfo(
  String ip, {
  int port = 8001,
  Duration timeout = const Duration(milliseconds: 1500),
}) async {
  final client = HttpClient()..connectionTimeout = timeout;
  try {
    return await _fetch(client, ip, port).timeout(timeout);
  } catch (_) {
    return null;
  } finally {
    client.close(force: true);
  }
}

Future<TvInfo?> _fetch(HttpClient client, String ip, int port) async {
  final req = await client.getUrl(
    Uri(scheme: 'http', host: ip, port: port, path: '/api/v2/'),
  );
  final res = await req.close();
  final body = await res.transform(utf8.decoder).join();
  if (!body.toLowerCase().contains('samsung')) return null;
  final data = jsonDecode(body);
  if (data is! Map) return null;
  final device = data['device'] is Map ? data['device'] as Map : const {};
  return TvInfo(
    name: '${device['name'] ?? data['name'] ?? 'Samsung TV'}',
    model: '${device['modelName'] ?? ''}',
    powerOn: (device['PowerState'] ?? 'on') == 'on',
    mac: device['wifiMac'] as String?,
  );
}
