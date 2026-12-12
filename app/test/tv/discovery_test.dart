import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/discovery.dart';
import 'package:tv_remote/tv/tv_info.dart';

const _tv = TvInfo(
  name: '[TV] Samsung Q60 Series (55)',
  model: 'QA55Q60TAKXXL',
  powerOn: true,
);

void main() {
  group('pickWifiIp', () {
    test('mobile data only gives null (Review Focus 1)', () {
      expect(
        pickWifiIp([
          (name: 'rmnet_data0', ipv4: ['10.12.0.5']),
        ]),
        isNull,
      );
    });

    test('prefers the wlan interface over cellular', () {
      expect(
        pickWifiIp([
          (name: 'rmnet0', ipv4: ['100.64.1.2']),
          (name: 'wlan0', ipv4: ['192.168.50.50']),
        ]),
        '192.168.50.50',
      );
    });

    test('a public address is not a home network', () {
      expect(
        pickWifiIp([
          (name: 'wlan0', ipv4: ['8.8.8.8']),
        ]),
        isNull,
      );
    });

    test('falls back to another private interface, skipping VPN tunnels', () {
      expect(
        pickWifiIp([
          (name: 'tun0', ipv4: ['10.8.0.2']),
          (name: 'eth0', ipv4: ['172.20.1.9']),
        ]),
        '172.20.1.9',
      );
    });
  });

  test('subnetHosts covers the /24 except this phone', () {
    final hosts = subnetHosts('192.168.50.42');
    expect(hosts, hasLength(253));
    expect(hosts, containsAll(['192.168.50.1', '192.168.50.254']));
    expect(hosts, isNot(contains('192.168.50.42')));
  });

  test(
    'discoverTvs merges SSDP and the scan, deduped, at most 64 probes at once',
    () async {
      var inFlight = 0, peak = 0;
      Future<TvInfo?> probe(String ip) async {
        inFlight++;
        peak = inFlight > peak ? inFlight : peak;
        await Future<void>.delayed(const Duration(milliseconds: 5));
        inFlight--;
        return ip.endsWith('.36') || ip.endsWith('.77') ? _tv : null;
      }

      final found = await discoverTvs(
        '192.168.50.42',
        probe: probe,
        ssdp: (_) async => ['192.168.50.36'],
      );

      expect(
        found.map((t) => t.ip),
        unorderedEquals(['192.168.50.36', '192.168.50.77']),
      );
      expect(found.first.info.model, 'QA55Q60TAKXXL');
      expect(peak, lessThanOrEqualTo(64));
      expect(peak, greaterThan(1));
    },
  );
}
