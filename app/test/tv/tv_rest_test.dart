import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/tv/tv_rest.dart';

/// One request the fake TV received.
class Seen {
  Seen(this.method, this.path, this.soapAction, this.body);
  final String method, path;
  final String? soapAction;
  final String body;
}

/// A plain HTTP server standing in for the TV's :8001 REST API and its :9197
/// UPnP service. [reply] decides each answer.
class FakeHttpTv {
  FakeHttpTv._(this._server);
  final HttpServer _server;
  final List<Seen> seen = [];
  (int, String) Function(Seen s) reply = (_) => (200, 'true');

  int get port => _server.port;

  static Future<FakeHttpTv> start() async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final fake = FakeHttpTv._(server);
    server.listen((req) async {
      final body = await utf8.decoder.bind(req).join();
      final s = Seen(
        req.method,
        req.uri.path,
        req.headers.value('SOAPACTION'),
        body,
      );
      fake.seen.add(s);
      final (code, text) = fake.reply(s);
      req.response.statusCode = code;
      req.response.write(text);
      await req.response.close();
    });
    return fake;
  }

  Future<void> close() => _server.close(force: true);
}

String _soap(String tag, String value) =>
    '<?xml version="1.0"?><s:Envelope><s:Body><u:R>'
    '<$tag>$value</$tag></u:R></s:Body></s:Envelope>';

void main() {
  late FakeHttpTv tv;
  late TvRest rest;

  setUp(() async {
    tv = await FakeHttpTv.start();
    rest = TvRest('127.0.0.1', restPort: tv.port, upnpPort: tv.port);
  });
  tearDown(() => tv.close());

  test('launch POSTs to the app', () async {
    await rest.launch('111299001912');
    expect(tv.seen.single.method, 'POST');
    expect(tv.seen.single.path, '/api/v2/applications/111299001912');
  });

  test('launch throws when the TV refuses', () async {
    tv.reply = (_) => (404, '');
    await expectLater(rest.launch('1'), throwsA(isA<RestError>()));
  });

  test('appInfo reads running and visible', () async {
    tv.reply = (_) =>
        (200, '{"name":"Netflix","running":true,"visible":false}');
    final info = await rest.appInfo('3201907018807');
    expect(tv.seen.single.method, 'GET');
    expect(tv.seen.single.path, '/api/v2/applications/3201907018807');
    expect(info!.name, 'Netflix');
    expect(info.running, isTrue);
    expect(info.visible, isFalse);
  });

  test('appInfo is null when the TV does not have the app', () async {
    tv.reply = (_) => (404, '');
    expect(await rest.appInfo('1'), isNull);
  });

  test('appInfo throws on another error', () async {
    tv.reply = (_) => (500, '');
    await expectLater(rest.appInfo('1'), throwsA(isA<RestError>()));
  });

  test('getVolume reads CurrentVolume over UPnP', () async {
    tv.reply = (_) => (200, _soap('CurrentVolume', '9'));
    expect(await rest.getVolume(), 9);
    final s = tv.seen.single;
    expect(s.method, 'POST');
    expect(s.path, '/upnp/control/RenderingControl1');
    expect(s.soapAction, endsWith('#GetVolume"'));
    expect(s.body, contains('<Channel>Master</Channel>'));
  });

  test('getVolume throws when the answer has no level', () async {
    tv.reply = (_) => (200, '<nothing/>');
    await expectLater(rest.getVolume(), throwsA(isA<RestError>()));
  });

  test('getMute maps 1 to muted', () async {
    tv.reply = (_) => (200, _soap('CurrentMute', '1'));
    expect(await rest.getMute(), isTrue);
    tv.reply = (_) => (200, _soap('CurrentMute', '0'));
    expect(await rest.getMute(), isFalse);
  });

  test('setVolume sends the level', () async {
    tv.reply = (_) => (200, '');
    await rest.setVolume(42);
    expect(tv.seen.single.soapAction, endsWith('#SetVolume"'));
    expect(tv.seen.single.body, contains('<DesiredVolume>42</DesiredVolume>'));
  });

  test('nothing listening throws RestError', () async {
    await tv.close();
    await expectLater(rest.getVolume(), throwsA(isA<RestError>()));
  });
}
