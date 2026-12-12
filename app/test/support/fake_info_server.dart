import 'dart:convert';
import 'dart:io';

/// The JSON shape the household Q60 returns from `GET :8001/api/v2/`
/// (trimmed to the fields the app reads, plus a few it ignores).
Map<String, dynamic> q60InfoJson({String powerState = 'on'}) => {
  'device': {
    'PowerState': powerState,
    'TokenAuthSupport': 'true',
    'modelName': 'QA55Q60TAKXXL',
    'name': '[TV] Samsung Q60 Series (55)',
    'networkType': 'wireless',
    'wifiMac': '02:AB:CD:EF:12:34',
    'OS': 'Tizen',
  },
  'name': '[TV] Samsung Q60 Series (55)',
  'type': 'Samsung SmartTV',
  'version': '2.0.25',
};

/// Serves [body] (default: the Q60's info JSON) at `/api/v2/` on 127.0.0.1.
/// With [hang], accepts requests but never answers.
Future<HttpServer> startFakeInfoServer({
  String powerState = 'on',
  String? body,
  bool hang = false,
}) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((req) async {
    if (hang) return;
    if (req.uri.path != '/api/v2/') {
      req.response.statusCode = 404;
      await req.response.close();
      return;
    }
    req.response.headers.contentType = ContentType.json;
    req.response.write(body ?? jsonEncode(q60InfoJson(powerState: powerState)));
    await req.response.close();
  });
  return server;
}
