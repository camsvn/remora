import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:package_info_plus/package_info_plus.dart';

import 'app.dart';
import 'state/remote_controller.dart';
import 'state/store.dart';
import 'tv/protocol.dart';
import 'tv/tv_connection.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(SystemUiOverlayStyle.light);

  final store = await TvStore.load();
  final deviceName = remoteName(await _phoneModel());
  final controller = RemoteController(
    store: store,
    deviceName: deviceName,
    linkFactory: (tv, onPaired) => TvConnection(
      ip: tv.ip,
      deviceName: deviceName,
      token: tv.token,
      pinnedFingerprint: tv.fingerprint,
      onPaired: onPaired,
    ),
  );
  final pkg = await PackageInfo.fromPlatform();
  runApp(
    TvRemoteApp(
      controller: controller,
      appVersion: '${pkg.version}+${pkg.buildNumber}',
    ),
  );
}

/// "Pixel 7", "SM-S918B"…: tells family phones apart in the TV's device list.
Future<String> _phoneModel() async {
  try {
    final info = DeviceInfoPlugin();
    if (Platform.isAndroid) return (await info.androidInfo).model;
    if (Platform.isIOS) return (await info.iosInfo).name;
  } catch (_) {}
  return 'Phone';
}
