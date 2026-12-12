import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'tls.dart';

/// How the fake TV answers a new control-channel connection.
enum FakeMode {
  /// Sends `ms.channel.connect` with a token, as after pressing Allow.
  accept,

  /// Sends `ms.channel.unauthorized`, as when the phone is blocked on the TV.
  unauthorized,

  /// Sends `ms.channel.timeOut`, as when nobody pressed Allow.
  timeOut,

  /// Sends nothing, as while the Allow prompt is still on screen.
  silent,
}

/// A TLS WebSocket server on 127.0.0.1 that speaks the TV's control channel.
class FakeTvServer {
  FakeTvServer._(this._server, this.mode, this.issuedToken, this.answerApps);

  final HttpServer _server;
  FakeMode mode;
  final String issuedToken;
  final bool answerApps;

  final List<Map<String, dynamic>> received = [];
  final List<Uri> connectUris = [];
  final List<WebSocket> _clients = [];

  /// Client sockets that have since closed (from either side).
  int closedClients = 0;

  int get port => _server.port;

  static Future<FakeTvServer> start({
    FakeMode mode = FakeMode.accept,
    String issuedToken = 'tok1',
    String certName = 'tv_leaf',
    bool answerApps = true,
  }) async {
    final http = await HttpServer.bindSecure(
      InternetAddress.loopbackIPv4,
      0,
      serverContext(certName),
    );
    final fake = FakeTvServer._(http, mode, issuedToken, answerApps);
    http.listen(fake._handle, onError: (_) {});
    return fake;
  }

  Future<void> _handle(HttpRequest req) async {
    connectUris.add(req.uri);
    final ws = await WebSocketTransformer.upgrade(req);
    _clients.add(ws);
    ws.done.then((_) => closedClients++, onError: (_) => closedClients++);
    switch (mode) {
      case FakeMode.accept:
        ws.add(
          jsonEncode({
            'event': 'ms.channel.connect',
            'data': {'token': issuedToken, 'clients': []},
          }),
        );
      case FakeMode.unauthorized:
        ws.add(jsonEncode({'event': 'ms.channel.unauthorized'}));
      case FakeMode.timeOut:
        ws.add(jsonEncode({'event': 'ms.channel.timeOut'}));
      case FakeMode.silent:
        break;
    }
    ws.listen((data) {
      final msg = jsonDecode(data as String) as Map<String, dynamic>;
      received.add(msg);
      final params = msg['params'];
      if (answerApps &&
          params is Map &&
          params['event'] == 'ed.installedApp.get') {
        ws.add(
          jsonEncode({
            'event': 'ed.installedApp.get',
            'from': 'host',
            'data': {
              'data': [
                {'name': 'Netflix', 'appId': '3201907018807', 'app_type': 2},
                {
                  'name': 'Browser',
                  'appId': 'org.tizen.browser',
                  'app_type': 4,
                },
              ],
            },
          }),
        );
      }
    }, onError: (_) {});
  }

  /// Sends `ms.channel.connect` to every open client, as when someone finally
  /// presses Allow on a prompt that was waiting ([FakeMode.silent]).
  void acceptPending() {
    for (final ws in _clients) {
      if (ws.readyState != WebSocket.open) continue;
      ws.add(
        jsonEncode({
          'event': 'ms.channel.connect',
          'data': {'token': issuedToken, 'clients': []},
        }),
      );
    }
  }

  /// Sends [msg] to every open client, as the TV does for its own events
  /// (for example `ms.remote.imeStart` when its keyboard opens).
  void sendToClients(Map<String, dynamic> msg) {
    for (final ws in _clients) {
      if (ws.readyState == WebSocket.open) ws.add(jsonEncode(msg));
    }
  }

  /// Closes every client connection, as when the TV restarts its server.
  Future<void> dropClients() async {
    final clients = List.of(_clients);
    _clients.clear();
    await Future.wait(clients.map((c) => c.close()));
  }

  Future<void> close() async {
    await dropClients();
    await _server.close(force: true);
  }
}
