import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:tv_remote/update/updater.dart';

final apkBytes = utf8.encode('pretend this is an APK');
final _apkSum = sha256.convert(apkBytes).toString();

Map<String, Object?> latestJson(String version, {String? digest}) => {
  'tag_name': 'v$version',
  'body': 'What changed',
  'assets': [
    {
      'name': 'remora-$version.apk',
      'size': apkBytes.length,
      'browser_download_url': 'https://example.test/remora-$version.apk',
      'digest': 'sha256:${digest ?? _apkSum}',
    },
  ],
};

class FakeNet implements UpdateNet {
  Map<String, Object?>? latest;
  Object? fail;
  List<int> bytes = apkBytes;
  int checks = 0;
  int downloads = 0;

  @override
  Future<Map<String, Object?>> latestRelease() async {
    checks++;
    if (fail != null) throw fail!;
    return latest!;
  }

  @override
  Future<String> getText(Uri url) async => '$_apkSum  remora.apk\n';

  @override
  Future<void> download(
    Uri url,
    File to,
    void Function(int got, int total) progress,
  ) async {
    downloads++;
    progress(bytes.length ~/ 2, bytes.length);
    await to.writeAsBytes(bytes);
    progress(bytes.length, bytes.length);
  }
}

class FakeHost implements UpdateHost {
  FakeHost(this.dir);
  final Directory dir;
  bool allowed = true;
  int settingsOpened = 0;
  final installed = <String>[];

  @override
  Future<Directory> cacheDir() async => dir;
  @override
  Future<bool> canInstall() async => allowed;
  @override
  Future<void> openInstallSettings() async => settingsOpened++;
  @override
  Future<void> install(File apk) async => installed.add(apk.path);
}
