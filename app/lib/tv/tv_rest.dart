import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A REST or UPnP call to the TV failed: no answer, a timeout, or an
/// unexpected reply.
class RestError implements Exception {
  const RestError(this.reason);
  final String reason;

  @override
  String toString() => 'RestError: $reason';
}

/// What the TV says about one app (`GET :8001/api/v2/applications/<id>`).
class AppState {
  const AppState({
    required this.name,
    required this.running,
    required this.visible,
  });
  final String name;
  final bool running;

  /// The app is the one on screen. Checked on the Q60: true while Netflix
  /// was showing, false after a full exit.
  final bool visible;
}

/// The TV's plain-HTTP side: app launch and app state on :8001, volume over
/// UPnP on :9197. Mirrors `TV` in `web/samsung_remote.py`.
abstract class TvRestApi {
  /// Opens the app. The Q60 ignores the WebSocket launch event, so this is
  /// the only way that works. Takes about 3 s.
  Future<void> launch(String appId);

  /// Null when the TV doesn't have the app; throws [RestError] on any other
  /// failure.
  Future<AppState?> appInfo(String appId);

  Future<int> getVolume();
  Future<bool> getMute();
  Future<void> setVolume(int level);
}

class TvRest implements TvRestApi {
  TvRest(this.ip, {this.restPort = 8001, this.upnpPort = 9197});

  final String ip;
  final int restPort;
  final int upnpPort;

  static const _service = 'urn:schemas-upnp-org:service:RenderingControl:1';

  @override
  Future<void> launch(String appId) async {
    final (code, _) = await _call(
      'POST',
      Uri(
        scheme: 'http',
        host: ip,
        port: restPort,
        path: '/api/v2/applications/$appId',
      ),
      timeout: const Duration(seconds: 10),
    );
    if (code != 200) throw RestError('launch answered $code');
  }

  @override
  Future<AppState?> appInfo(String appId) async {
    final (code, body) = await _call(
      'GET',
      Uri(
        scheme: 'http',
        host: ip,
        port: restPort,
        path: '/api/v2/applications/$appId',
      ),
      timeout: const Duration(seconds: 4),
    );
    if (code == 404) return null;
    if (code != 200) throw RestError('app info answered $code');
    try {
      final j = jsonDecode(body);
      if (j is! Map) throw const RestError('app info: not an object');
      return AppState(
        name: '${j['name'] ?? appId}',
        running: j['running'] == true,
        visible: j['visible'] == true,
      );
    } on FormatException {
      throw const RestError('app info: not JSON');
    }
  }

  @override
  Future<int> getVolume() => _value('GetVolume', 'CurrentVolume');

  @override
  Future<bool> getMute() async => await _value('GetMute', 'CurrentMute') == 1;

  @override
  Future<void> setVolume(int level) async {
    await _upnp('SetVolume', {
      'InstanceID': 0,
      'Channel': 'Master',
      'DesiredVolume': level,
    });
  }

  Future<int> _value(String action, String tag) async {
    final xml = await _upnp(action, {'InstanceID': 0, 'Channel': 'Master'});
    final m = RegExp('<$tag>\\s*(\\d+)\\s*</$tag>').firstMatch(xml);
    if (m == null) throw RestError('UPnP $action: no $tag');
    return int.parse(m.group(1)!);
  }

  Future<String> _upnp(String action, Map<String, Object> args) async {
    final inner = args.entries.map((e) => '<${e.key}>${e.value}</${e.key}>');
    final body =
        '<?xml version="1.0" encoding="utf-8"?>'
        '<s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" '
        's:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/"><s:Body>'
        '<u:$action xmlns:u="$_service">${inner.join()}</u:$action>'
        '</s:Body></s:Envelope>';
    final (code, reply) = await _call(
      'POST',
      Uri(
        scheme: 'http',
        host: ip,
        port: upnpPort,
        path: '/upnp/control/RenderingControl1',
      ),
      timeout: const Duration(seconds: 2),
      body: body,
      headers: {
        'Content-Type': 'text/xml; charset="utf-8"',
        'SOAPACTION': '"$_service#$action"',
      },
    );
    if (code != 200) throw RestError('UPnP $action answered $code');
    return reply;
  }

  Future<(int, String)> _call(
    String method,
    Uri uri, {
    required Duration timeout,
    String? body,
    Map<String, String> headers = const {},
  }) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      return await () async {
        final req = await client.openUrl(method, uri);
        headers.forEach(req.headers.set);
        if (body != null) req.add(utf8.encode(body));
        final res = await req.close();
        return (res.statusCode, await res.transform(utf8.decoder).join());
      }().timeout(timeout);
    } on RestError {
      rethrow;
    } catch (e) {
      throw RestError('$method ${uri.path}: $e');
    } finally {
      client.close(force: true);
    }
  }
}
