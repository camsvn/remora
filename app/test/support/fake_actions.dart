import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:tv_remote/state/remote_actions.dart';
import 'package:tv_remote/state/remote_controller.dart';
import 'package:tv_remote/state/store.dart';
import 'package:tv_remote/tv/discovery.dart';
import 'package:tv_remote/tv/protocol.dart';

/// Records what the screens ask for; state is set directly by tests.
class FakeActions extends ChangeNotifier implements RemoteActions {
  @override
  RemoteView view = const RemoteView(
    state: RemoteState.on,
    name: '[TV] Samsung Q60 Series (55)',
  );
  @override
  SavedTv? tv = const SavedTv(
    ip: '192.168.50.36',
    name: '[TV] Samsung Q60 Series (55)',
    model: 'QA55Q60TAKXXL',
  );
  @override
  List<DiscoveredTv> choices = [];
  @override
  List<DiscoveredTv> discovered = [];
  @override
  List<SavedTv> knownTvs = [];
  @override
  PadMode padMode = PadMode.buttons;
  @override
  List<RowApp> apps = builtInApps;

  /// Every key sent, as (key, cmd, repeat).
  final List<(String, KeyCmd, bool)> sent = [];
  final List<String> texts = [];
  final List<String> launched = [];
  final List<String> addedIps = [];
  final List<String> addedApps = [];
  final List<String> removedApps = [];
  final List<int> volumes = [];
  final List<DiscoveredTv> chosen = [];
  final List<SavedTv> selected = [];
  final _notices = StreamController<String>.broadcast(sync: true);
  int checks = 0;
  int powers = 0, rescans = 0, pairAgains = 0, reconnects = 0, textEnds = 0;
  bool addByIpResult = true;
  String? powerResult;
  String? launchResult;

  /// Thrown by [addApp] and [removeApp] when set.
  AppError? appError;

  /// Keys only, in order.
  List<String> get keys => [for (final s in sent) s.$1];

  void update() => notifyListeners();

  /// Sends a one-off message, as the controller does.
  void notice(String text) => _notices.add(text);

  @override
  Stream<String> get notices => _notices.stream;

  @override
  Future<void> check() async => checks++;

  @override
  Future<void> selectSaved(SavedTv t) async => selected.add(t);

  final List<SavedTv> forgotten = [];

  @override
  Future<void> forget(SavedTv t) async {
    forgotten.add(t);
    knownTvs = [
      for (final k in knownTvs)
        if (k.id != t.id) k,
    ];
    notifyListeners();
  }

  void show(RemoteView v) {
    view = v;
    notifyListeners();
  }

  @override
  Future<void> key(
    String key, {
    KeyCmd cmd = KeyCmd.click,
    bool repeat = false,
  }) async => sent.add((key, cmd, repeat));

  @override
  Future<String?> power() async {
    powers++;
    return powerResult;
  }

  @override
  Future<void> reconnect() async => reconnects++;

  @override
  Future<void> typeText(String value) async => texts.add(value);

  @override
  Future<void> textEnd() async => textEnds++;

  @override
  Future<String?> launch(String appId) async {
    launched.add(appId);
    return launchResult;
  }

  @override
  Future<RowApp> addApp(String id) async {
    addedApps.add(id);
    final e = appError;
    if (e != null) throw e;
    final app = RowApp('App $id', id, added: true);
    apps = [...apps, app];
    notifyListeners();
    return app;
  }

  @override
  Future<void> removeApp(String id) async {
    removedApps.add(id);
    final e = appError;
    if (e != null) throw e;
    apps = [
      for (final a in apps)
        if (a.appId != id) a,
    ];
    notifyListeners();
  }

  @override
  Future<void> setVolume(int level) async => volumes.add(level);

  @override
  Future<void> choose(DiscoveredTv t) async => chosen.add(t);

  @override
  Future<void> rescan() async => rescans++;

  @override
  Future<bool> addByIp(String ip) async {
    addedIps.add(ip);
    return addByIpResult;
  }

  @override
  Future<void> pairAgain() async => pairAgains++;

  @override
  Future<void> setPadMode(PadMode m) async {
    padMode = m;
    notifyListeners();
  }
}
