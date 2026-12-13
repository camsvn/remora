import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/update/platform.dart';

void main() {
  late HttpServer server;
  var status = 200;
  final apk = List<int>.generate(50000, (i) => i % 251);

  setUp(() async {
    status = 200;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      expect(req.headers.value('user-agent'), 'Remora');
      req.response.statusCode = status;
      if (req.uri.path == '/repos/o/r/releases/latest') {
        req.response.write(jsonEncode({'tag_name': 'v9.0.0'}));
      } else if (req.uri.path == '/a.apk') {
        req.response.contentLength = apk.length;
        req.response.add(apk);
      }
      await req.response.close();
    });
  });
  tearDown(() => server.close(force: true));

  HttpUpdateNet net() => HttpUpdateNet(
    repo: 'o/r',
    api: Uri.parse('http://127.0.0.1:${server.port}'),
  );

  test('reads the latest release', () async {
    expect((await net().latestRelease())['tag_name'], 'v9.0.0');
  });

  test('no release published yet reads as no release', () async {
    status = 404;
    expect(await net().latestRelease(), isEmpty);
  });

  test('any other answer is an error', () async {
    status = 403;
    await expectLater(net().latestRelease(), throwsA(isA<HttpException>()));
  });

  test('downloads a file, reporting progress', () async {
    final dir = Directory.systemTemp.createTempSync('remora_net');
    addTearDown(() => dir.deleteSync(recursive: true));
    final to = File('${dir.path}/a.apk');
    final seen = <int>[];
    await net().download(
      Uri.parse('http://127.0.0.1:${server.port}/a.apk'),
      to,
      (got, total) {
        expect(total, apk.length);
        seen.add(got);
      },
    );
    expect(to.readAsBytesSync(), apk);
    expect(seen.last, apk.length);
  });
}
