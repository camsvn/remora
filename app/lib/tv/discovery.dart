import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'tv_info.dart';

/// A network interface, reduced to what discovery needs.
typedef Iface = ({String name, List<String> ipv4});

/// A Samsung TV that answered on the local network.
class DiscoveredTv {
  const DiscoveredTv(this.ip, this.info);
  final String ip;
  final TvInfo info;
}

bool _isPrivate(String ip) {
  final p = ip.split('.').map(int.tryParse).toList();
  if (p.length != 4 || p.contains(null)) return false;
  final a = p[0]!, b = p[1]!;
  return a == 10 || (a == 172 && b >= 16 && b <= 31) || (a == 192 && b == 168);
}

final _notHomeNetwork = RegExp(r'^(rmnet|ccmni|pdp|tun)', caseSensitive: false);

/// The phone's address on the home Wi-Fi: a private IPv4 on `wlan*`, else on
/// any interface that isn't mobile data or a VPN tunnel. Null when the phone
/// has no home-network address (e.g. on mobile data only).
String? pickWifiIp(List<Iface> ifaces) {
  for (final i in ifaces) {
    if (i.name.toLowerCase().startsWith('wlan')) {
      for (final ip in i.ipv4) {
        if (_isPrivate(ip)) return ip;
      }
    }
  }
  for (final i in ifaces) {
    if (_notHomeNetwork.hasMatch(i.name)) continue;
    for (final ip in i.ipv4) {
      if (_isPrivate(ip)) return ip;
    }
  }
  return null;
}

Future<String?> localWifiIp() async {
  try {
    final list = await NetworkInterface.list(type: InternetAddressType.IPv4);
    return pickWifiIp([
      for (final i in list)
        (name: i.name, ipv4: [for (final a in i.addresses) a.address]),
    ]);
  } catch (_) {
    return null;
  }
}

/// Every host on [localIp]'s /24 except [localIp] itself.
List<String> subnetHosts(String localIp) {
  final prefix = localIp.substring(0, localIp.lastIndexOf('.'));
  return [
    for (var i = 1; i <= 254; i++)
      if ('$prefix.$i' != localIp) '$prefix.$i',
  ];
}

/// SSDP search for Samsung remote-control receivers. Returns the IPs that
/// answered. Often empty on home routers that filter multicast.
Future<List<String>> ssdpSearch(
  String localIp, {
  Duration timeout = const Duration(seconds: 2),
}) async {
  const msg =
      'M-SEARCH * HTTP/1.1\r\n'
      'HOST: 239.255.255.250:1900\r\n'
      'MAN: "ssdp:discover"\r\n'
      'MX: 2\r\n'
      'ST: urn:samsung.com:device:RemoteControlReceiver:1\r\n\r\n';
  final found = <String>{};
  RawDatagramSocket? socket;
  try {
    // Bound to the Wi-Fi address so the search leaves through the home network.
    socket = await RawDatagramSocket.bind(InternetAddress(localIp), 0);
    final s = socket;
    s.listen((e) {
      if (e != RawSocketEvent.read) return;
      final d = s.receive();
      if (d != null &&
          utf8
              .decode(d.data, allowMalformed: true)
              .toLowerCase()
              .contains('samsung')) {
        found.add(d.address.address);
      }
    });
    s.send(utf8.encode(msg), InternetAddress('239.255.255.250'), 1900);
    await Future<void>.delayed(timeout);
  } catch (_) {
    // No multicast on this network: the subnet scan covers it.
  } finally {
    socket?.close();
  }
  return found.toList();
}

Future<TvInfo?> _probe(String ip) =>
    fetchTvInfo(ip, timeout: const Duration(milliseconds: 800));

/// All Samsung TVs on the phone's network: SSDP answers plus a probe of every
/// host on the /24, each confirmed with [probe], deduped by IP.
Future<List<DiscoveredTv>> discoverTvs(
  String localIp, {
  Future<TvInfo?> Function(String ip) probe = _probe,
  Future<List<String>> Function(String localIp) ssdp = ssdpSearch,
  int parallel = 64,
}) async {
  final candidates = <String>{
    ...await ssdp(localIp),
    ...subnetHosts(localIp),
  }.toList();
  final found = <String, DiscoveredTv>{};
  var next = 0;

  Future<void> worker() async {
    while (next < candidates.length) {
      final ip = candidates[next++];
      final info = await probe(ip);
      if (info != null) found[ip] = DiscoveredTv(ip, info);
    }
  }

  await Future.wait([for (var i = 0; i < parallel; i++) worker()]);
  return found.values.toList();
}
