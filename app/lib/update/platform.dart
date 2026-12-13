import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import 'updater.dart';

/// Where releases are published.
const releasesRepo = 'camsvn/remora';

/// GitHub over `dart:io`, without signing in.
class HttpUpdateNet implements UpdateNet {
  HttpUpdateNet({this.repo = releasesRepo, Uri? api})
    : api = api ?? Uri.https('api.github.com');
  final String repo;

  /// GitHub's API; tests point it at a local server.
  final Uri api;

  Future<HttpClientResponse> _get(
    HttpClient c,
    Uri url, {
    String? accept,
    bool missingOk = false,
  }) async {
    final req = await c.getUrl(url);
    req.headers.set(HttpHeaders.userAgentHeader, 'Remora');
    if (accept != null) req.headers.set(HttpHeaders.acceptHeader, accept);
    final res = await req.close();
    if (missingOk && res.statusCode == 404) return res;
    if (res.statusCode != 200) {
      await res.drain<void>();
      throw HttpException('HTTP ${res.statusCode}', uri: url);
    }
    return res;
  }

  Future<T> _with<T>(Future<T> Function(HttpClient) f) async {
    final c = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      return await f(c);
    } finally {
      c.close(force: true);
    }
  }

  @override
  Future<Map<String, Object?>> latestRelease() => _with((c) async {
    final res = await _get(
      c,
      api.resolve('/repos/$repo/releases/latest'),
      accept: 'application/vnd.github+json',
      missingOk: true,
    );
    // No release published yet: nothing to update to.
    if (res.statusCode == 404) {
      await res.drain<void>();
      return const {};
    }
    final body = await res.transform(utf8.decoder).join();
    return jsonDecode(body) as Map<String, Object?>;
  });

  @override
  Future<String> getText(Uri url) =>
      _with((c) async => (await _get(c, url)).transform(utf8.decoder).join());

  @override
  Future<void> download(
    Uri url,
    File to,
    void Function(int got, int total) progress,
  ) => _with((c) async {
    final res = await _get(c, url);
    final sink = to.openWrite();
    var got = 0;
    try {
      await for (final chunk in res) {
        sink.add(chunk);
        got += chunk.length;
        progress(got, res.contentLength);
      }
    } finally {
      await sink.close();
    }
  });
}

/// Android's side, in `MainActivity.kt`.
class ChannelUpdateHost implements UpdateHost {
  static const _channel = MethodChannel('remora/updates');

  @override
  Future<Directory> cacheDir() async =>
      Directory((await _channel.invokeMethod<String>('cacheDir'))!);

  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;

  @override
  Future<void> openInstallSettings() =>
      _channel.invokeMethod<void>('openInstallSettings');

  @override
  Future<void> install(File apk) =>
      _channel.invokeMethod<void>('install', {'path': apk.path});
}
