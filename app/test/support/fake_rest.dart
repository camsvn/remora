import 'dart:async';

import 'package:tv_remote/tv/tv_rest.dart';

/// A [TvRestApi] whose answers each test scripts, with a log of every call.
class FakeRest implements TvRestApi {
  final List<String> calls = [];

  /// App ID → its state; a missing ID is "not installed" (null).
  final Map<String, AppState> apps = {};

  /// Thrown by the next app-info calls, if set.
  Object? appInfoError;

  /// Thrown by the next launch, if set.
  Object? launchError;

  int volume = 9;
  bool muted = false;

  /// Thrown by volume reads and writes, if set (a TV without UPnP).
  Object? volumeError;

  /// While set, volume reads wait for it (a slow TV).
  Completer<void>? volumeGate;

  final List<int> setLevels = [];

  @override
  Future<void> launch(String appId) async {
    calls.add('launch $appId');
    final e = launchError;
    if (e != null) throw e;
  }

  @override
  Future<AppState?> appInfo(String appId) async {
    calls.add('appInfo $appId');
    final e = appInfoError;
    if (e != null) throw e;
    return apps[appId];
  }

  @override
  Future<int> getVolume() async {
    calls.add('getVolume');
    final g = volumeGate;
    if (g != null) await g.future;
    final e = volumeError;
    if (e != null) throw e;
    return volume;
  }

  @override
  Future<bool> getMute() async {
    calls.add('getMute');
    final e = volumeError;
    if (e != null) throw e;
    return muted;
  }

  @override
  Future<void> setVolume(int level) async {
    calls.add('setVolume $level');
    final e = volumeError;
    if (e != null) throw e;
    setLevels.add(level);
    volume = level;
  }

  int count(String prefix) => calls.where((c) => c.startsWith(prefix)).length;
}
