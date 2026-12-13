import 'dart:async';

import 'package:flutter/foundation.dart';

import '../tv/discovery.dart';
import '../tv/protocol.dart';
import '../tv/tv_connection.dart';
import '../tv/tv_info.dart';
import '../tv/tv_rest.dart';
import '../tv/wake.dart';
import 'connection_check.dart';
import 'remote_actions.dart';
import 'store.dart';

export 'connection_check.dart';

/// What the remote shows. The same states as the web remote (`Hub.state()` in
/// `web/samsung_remote.py`), minus "laptop", plus three only a phone needs.
enum RemoteState {
  /// Looking for the TV, or waiting for its first answer.
  start,
  on,

  /// The TV is showing its Allow prompt for this phone.
  pairing,

  /// Nobody pressed Allow in time.
  pairTimeout,

  /// The TV has this phone blocked.
  denied,
  off,

  /// Wake-on-LAN sent; waiting up to 20 s for the TV to answer.
  waking,
  unreachable,

  /// The phone is not on a local network, so the TV can't be reached or woken.
  noWifi,

  /// No TV found, and none chosen.
  noTv,

  /// The TV presented a different certificate from the pinned one.
  certChanged,
}

/// A snapshot of everything the remote screen shows.
@immutable
class RemoteView {
  const RemoteView({
    required this.state,
    required this.name,
    this.open,
    this.volume,
    this.muted,
    this.ime = false,
    this.pairLeft,
    this.ip,
    this.answers = false,
    this.lastSeen,
    this.canWake = false,
    this.check,
  });

  final RemoteState state;

  /// The TV's name, for the header.
  final String name;

  /// App ID of the app in front on the TV, or null on the home screen.
  final String? open;

  /// The TV's own volume level; null when the TV doesn't report it.
  final int? volume;
  final bool? muted;

  /// The TV's on-screen keyboard is open.
  final bool ime;

  /// Seconds left on the TV's Allow prompt, while [state] is pairing.
  final int? pairLeft;

  /// The TV's saved address.
  final String? ip;

  /// The TV answers at [ip] (even if the remote connection fails).
  final bool answers;

  /// How long ago the TV last answered, if it has since the app started.
  final Duration? lastSeen;

  /// The TV's MAC is known, so it can be woken.
  final bool canWake;

  /// The last "Check again", while it runs or after it found nothing to fix.
  /// Only set over the unreachable and off states.
  final ConnectionCheck? check;
}

/// A refused app action, with a message to show as is.
class AppError implements Exception {
  const AppError(this.message);
  final String message;

  @override
  String toString() => message;
}

typedef LinkFactory = TvLink Function(
  SavedTv tv,
  void Function(String? token, String fingerprint) onPaired,
);

/// Messages power can return, to show as a toast.
abstract final class PowerMsg {
  static const noMac =
      'Open the app once while the TV is on, then the power button can turn it on.';
  static const wakeFailed =
      "Couldn't send the wake signal. Turn the TV on with its remote.";
}

enum _Probe { on, standby }

/// Why the link isn't open. Sticky ones stay until the user acts.
enum _LinkError { none, failed, denied, pairTimeout, certChanged }

/// The app's brain: which TV, its state, and every action a screen can take.
/// A port of the web remote's `Hub`, talking to the TV directly.
class RemoteController extends ChangeNotifier implements RemoteActions {
  RemoteController({
    required this._store,
    required this.deviceName,
    required this._linkFactory,
    this._fetchInfo = fetchTvInfo,
    this._localIp = localWifiIp,
    this._discover = discoverTvs,
    this._wake = sendWake,
    this._restFactory = _defaultRest,
    this._now = DateTime.now,
    this._pollInterval = const Duration(seconds: 2),
  });

  static TvRestApi _defaultRest(String ip) => TvRest(ip);

  static const _pairSeconds = 30;
  static const _pairingAfter = Duration(seconds: 2);
  static const _wakeFor = Duration(seconds: 20);
  static const _offHold = Duration(seconds: 4);
  static const _backoff = [1, 2, 5, 10];
  static const _missesForSilent = 2;
  static const _holdLimit = Duration(seconds: 8);
  static const _volumeRetry = Duration(seconds: 30);
  static const _volumeKeys = {'KEY_VOLUP', 'KEY_VOLDOWN', 'KEY_MUTE'};

  /// While the saved address is silent, search the Wi-Fi this often at most.
  static const _refindEvery = Duration(seconds: 30);

  final String deviceName;
  final TvStore _store;
  final LinkFactory _linkFactory;
  final Future<TvInfo?> Function(String ip) _fetchInfo;
  final Future<String?> Function() _localIp;
  final Future<List<DiscoveredTv>> Function(String localIp) _discover;
  final Future<void> Function(String mac, String ip) _wake;
  final TvRestApi Function(String ip) _restFactory;
  final DateTime Function() _now;
  final Duration _pollInterval;

  // finding the TV
  List<DiscoveredTv> _choices = const [];
  List<DiscoveredTv> _discovered = const [];
  bool _searching = true;

  /// A lone TV found by a search is used without asking, except after the
  /// user removed a TV (it would only come straight back).
  bool _autoPick = true;
  bool _noWifi = false;
  int _idleTicks = 0;
  DateTime _refindAt = DateTime(0);
  DateTime? _lastSeenAt;
  ConnectionCheck? _check;
  final _notices = StreamController<String>.broadcast();

  // what the TV said
  bool _probed = false;
  _Probe? _probe;
  int _misses = 0;

  // the link
  TvLink? _link;
  String? _linkKey;
  StreamSubscription<LinkEvent>? _linkSub;
  _LinkError _linkError = _LinkError.none;
  bool _connecting = false;
  Future<void>? _connectDone;
  DateTime _connectStarted = DateTime(0);
  DateTime _retryAt = DateTime(0);
  int _backoffI = 0;
  int _inFlight = 0;

  // keys held down (Press sent, Release not yet)
  final Map<String, DateTime> _held = {};
  final List<String> _pendingRelease = [];

  // typing: one send in flight, the latest text waits
  bool _typing = false;
  String? _nextText;
  Completer<void>? _typed;

  // power
  bool _waking = false;
  DateTime _wakeAt = DateTime(0);
  bool _wakeFailed = false;
  DateTime _offUntil = DateTime(0);
  bool _powering = false;

  // the screen's extras
  bool _ime = false;
  String? _open;
  bool _scanning = false;
  int? _volume;
  bool? _muted;
  bool? _volumeSupported;
  DateTime _volumeRetryAt = DateTime(0);
  bool _volumeReading = false;
  bool _volumeAgain = false;
  TvRestApi? _restApi;
  String? _restIp;

  // lifecycle
  bool _resumed = true;
  bool _disposed = false;
  bool _starting = false;
  bool _ticking = false;
  Timer? _poll;

  @override
  SavedTv? get tv => _store.selected;
  @override
  List<SavedTv> get knownTvs => _store.tvs;

  /// Non-empty when several TVs were found and none is chosen yet.
  @override
  List<DiscoveredTv> get choices => _choices;

  /// Result of the last [rescan], for the settings screen.
  @override
  List<DiscoveredTv> get discovered => _discovered;

  @override
  PadMode get padMode => _store.padMode;

  @override
  Stream<String> get notices => _notices.stream;

  void _say(String text) {
    if (!_disposed) _notices.add(text);
  }

  @override
  RemoteView get view {
    final st = state;
    final on = st == RemoteState.on;
    return RemoteView(
      state: st,
      name: tv?.name ?? 'No TV yet',
      open: on ? _open : null,
      volume: on && _volumeSupported == true ? _volume : null,
      muted: on && _volumeSupported == true ? _muted : null,
      ime: on && _ime,
      pairLeft: st == RemoteState.pairing
          ? (_pairSeconds - _now().difference(_connectStarted).inSeconds).clamp(
              0,
              _pairSeconds,
            )
          : null,
      ip: tv?.ip,
      answers: _probe == _Probe.on,
      lastSeen: switch (_lastSeenAt) {
        final at? => _now().difference(at),
        null => null,
      },
      canWake: tv?.mac != null,
      check: st == RemoteState.unreachable || st == RemoteState.off
          ? _check
          : null,
    );
  }

  /// `Hub.state()`: the first rule that matches wins.
  @visibleForTesting
  RemoteState get state {
    if (_noWifi) return RemoteState.noWifi;
    final t = tv;
    if (t == null) {
      return _searching || _choices.isNotEmpty
          ? RemoteState.start
          : RemoteState.noTv;
    }
    if (!_probed) return RemoteState.start;
    final now = _now();
    if (_waking) return RemoteState.waking;
    if (now.isBefore(_offUntil)) return RemoteState.off;
    switch (_linkError) {
      case _LinkError.denied:
        return RemoteState.denied;
      case _LinkError.pairTimeout:
        return RemoteState.pairTimeout;
      case _LinkError.certChanged:
        return RemoteState.certChanged;
      case _LinkError.none:
      case _LinkError.failed:
        break;
    }
    if (_connecting &&
        (t.token == null || now.difference(_connectStarted) > _pairingAfter)) {
      return RemoteState.pairing;
    }
    if (_probe == _Probe.on) {
      final open = _link?.isOpen ?? false;
      return !open && _linkError == _LinkError.failed
          ? RemoteState.unreachable
          : RemoteState.on;
    }
    if (_probe == _Probe.standby) return RemoteState.off;
    if (_wakeFailed || t.mac == null) return RemoteState.unreachable;
    return RemoteState.off;
  }

  // ---- finding the TV ----

  Future<void> start() async {
    _startPolling();
    _searching = true;
    final saved = tv;
    if (saved != null) {
      final info = await _fetchInfo(saved.ip);
      if (info != null) return _adopt(saved.ip, info, saved);
    }
    final ip = await _localIp();
    if (ip == null) {
      _noWifi = true;
      _searching = false;
      return _notify();
    }
    _noWifi = false;
    _notify();
    final found = await _discover(ip);
    _discovered = found;
    _refindAt = _now().add(_refindEvery);

    if (saved != null) {
      final match = found.where((t) => _sameTv(saved, t)).firstOrNull;
      if (match != null) return _adopt(match.ip, match.info, saved);
      _searching = false;
      _takeProbe(null);
      return _notify();
    }
    _searching = false;
    if (found.length == 1 && _autoPick) {
      return _adopt(found.single.ip, found.single.info, null);
    }
    if (found.isNotEmpty) _choices = found;
    _notify();
  }

  bool _sameTv(SavedTv saved, DiscoveredTv t) =>
      (saved.mac != null && saved.mac == t.info.mac) ||
      (saved.mac == null && saved.name == t.info.name);

  @override
  Future<void> choose(DiscoveredTv t) async {
    _choices = const [];
    final known = knownTvs.where((s) => _sameTv(s, t)).firstOrNull;
    await _adopt(t.ip, t.info, known);
  }

  @override
  Future<void> rescan() async {
    final ip = await _localIp();
    _noWifi = ip == null;
    if (ip != null) _discovered = await _discover(ip);
    _notify();
  }

  @override
  Future<bool> addByIp(String ip) async {
    final info = await _fetchInfo(ip);
    if (info == null) return false;
    _choices = const [];
    final known = knownTvs
        .where((s) => s.mac != null && s.mac == info.mac)
        .firstOrNull;
    await _adopt(ip, info, known);
    return true;
  }

  Future<void> _adopt(String ip, TvInfo info, SavedTv? base) async {
    final next = (base ?? SavedTv(ip: ip, name: info.name, model: info.model))
        .copyWith(
          ip: ip,
          name: info.name,
          model: info.model,
          mac: info.mac ?? base?.mac,
        );
    if (tv?.id != next.id) _forgetTvState();
    await _store.upsert(next);
    await _store.select(next.id);
    _searching = false;
    _noWifi = false;
    _misses = 0;
    _lastSeenAt = _now();
    _takeProbe(info.powerOn ? _Probe.on : _Probe.standby);
    if (_probe == _Probe.on) _maybeConnect();
    _notify();
  }

  /// Another TV: nothing learned about the last one applies to it.
  void _forgetTvState() {
    _linkError = _LinkError.none;
    _retryAt = DateTime(0);
    _backoffI = 0;
    _waking = false;
    _wakeFailed = false;
    _offUntil = DateTime(0);
    _ime = false;
    _open = null;
    _volume = null;
    _muted = null;
    _volumeSupported = null;
    _volumeRetryAt = DateTime(0);
    _check = null;
    _lastSeenAt = null;
    _refindAt = DateTime(0);
  }

  /// Searches the Wi-Fi for [t] and adopts it where it answers. Fills
  /// [discovered] either way.
  Future<DiscoveredTv?> _refind(SavedTv t, {String? localIp}) async {
    _refindAt = _now().add(_refindEvery);
    final ip = localIp ?? await _localIp();
    if (ip == null) return null;
    final found = await _discover(ip);
    if (_disposed || tv?.id != t.id) return null;
    _discovered = found;
    final match = found.where((d) => _sameTv(t, d)).firstOrNull;
    if (match == null) return null;
    await _adopt(match.ip, match.info, t);
    if (match.ip != t.ip) _say('Found the TV at its new address, ${match.ip}');
    return match;
  }

  // ---- polling ----

  /// One poll round (`Hub.tick`). Public for tests; the timer runs it every
  /// 2 s while the app is in front.
  @visibleForTesting
  Future<void> tick() => _tick(force: true);

  Future<void> _tick({required bool force}) async {
    if (_ticking || _starting || _disposed) return;
    _ticking = true;
    try {
      await _releaseStuck();
      final t = tv;
      if (t == null) {
        if (_noWifi) {
          if (await _localIp() != null) await _restart();
        } else if (_choices.isEmpty && (force || ++_idleTicks % 6 == 0)) {
          // A scan probes the whole subnet: only every sixth tick.
          await _restart();
        }
        return;
      }
      final info = await _fetchInfo(t.ip);
      if (_disposed) return;
      if (info != null) {
        _noWifi = false;
        _lastSeenAt = _now();
        // Only fill in a MAC that was never learned: a different MAC at this
        // IP is another TV, not this one with a new address.
        if (info.mac != null && t.mac == null) {
          await _store.upsert(t.copyWith(mac: info.mac));
        }
        _takeProbe(info.powerOn ? _Probe.on : _Probe.standby);
      } else {
        _takeProbe(null);
        if (_probe == null) _noWifi = await _localIp() == null;
      }
      final now = _now();
      if (_waking) {
        if (_probe == _Probe.on) {
          _waking = false;
        } else if (now.difference(_wakeAt) > _wakeFor) {
          _waking = false;
          _wakeFailed = true;
        }
      }
      // Silent at its address: the router may have given it a new one.
      if (_probe == null &&
          !_noWifi &&
          !_waking &&
          !(_check?.running ?? false) &&
          !now.isBefore(_refindAt)) {
        if (await _refind(t) != null) return _notify();
        if (_disposed || tv?.id != t.id) return;
      }
      if (_probe == _Probe.on) {
        _wakeFailed = false;
        _maybeConnect();
        if (state == RemoteState.on && !_scanning) unawaited(scanOpenApp());
        await _refreshVolume();
      } else {
        _open = null;
        if (_link != null) await _closeLink();
      }
      _notify();
    } finally {
      _ticking = false;
    }
  }

  /// `Hub._take_probe`: the :8001 API answers slowly while it serves other
  /// calls, so a miss counts only while the socket is down, and only after
  /// two in a row.
  void _takeProbe(_Probe? p) {
    _probed = true;
    if (p != null) {
      _misses = 0;
      _probe = p;
    } else if ((_link?.isOpen ?? false) && _probe != _Probe.standby) {
      _probe = _Probe.on;
    } else {
      _misses++;
      if (_misses >= _missesForSilent || _probe == null) _probe = null;
    }
  }

  Future<void> _restart() async {
    _starting = true;
    try {
      await start();
    } finally {
      _starting = false;
    }
  }

  // ---- the link ----

  bool get _sticky =>
      _linkError == _LinkError.denied ||
      _linkError == _LinkError.pairTimeout ||
      _linkError == _LinkError.certChanged;

  /// Connects in the background when the TV is on and nothing stops it.
  /// [now] skips the backoff, for a press the user just made.
  void _maybeConnect({bool now = false}) {
    if (!_resumed || _disposed) return;
    final link = _linkForSelected();
    if (link == null || link.isOpen || _connecting || _sticky) return;
    if (!now && _now().isBefore(_retryAt)) return;
    _connecting = true;
    _connectStarted = _now();
    final done = _connectDone = _connectNow(link);
    unawaited(done);
  }

  Future<void> _connectNow(TvLink link) async {
    try {
      await link.connect();
      _linkError = _LinkError.none;
      _lastSeenAt = _now();
      _backoffI = 0;
      _retryAt = DateTime(0);
      await _releasePending(link);
      _volumeSupported = await _readVolume();
      _volumeRetryAt = _now().add(_volumeRetry);
    } on TvError catch (e) {
      _onLinkError(e);
    } finally {
      _connecting = false;
      _notify();
    }
  }

  void _onLinkError(TvError e) {
    _linkError = switch (e) {
      TvDenied() => _LinkError.denied,
      TvAllowTimeout() => _LinkError.pairTimeout,
      TvCertChanged() => _LinkError.certChanged,
      TvUnreachable() => _LinkError.failed,
    };
    if (_linkError == _LinkError.failed) _failLater();
    _notify();
  }

  void _failLater() {
    _retryAt = _now().add(
      Duration(seconds: _backoff[_backoffI.clamp(0, _backoff.length - 1)]),
    );
    _backoffI++;
  }

  TvLink? _linkForSelected() {
    final t = tv;
    if (t == null) return null;
    final key = '${t.id}@${t.ip}';
    if (_link == null || _linkKey != key) {
      if (_link != null) unawaited(_closeLink());
      _linkKey = key;
      final link = _linkFactory(t, (token, fp) => _onPaired(t.id, token, fp));
      _link = link;
      _linkSub = link.events.listen(_onLinkEvent);
    }
    return _link;
  }

  void _onLinkEvent(LinkEvent e) {
    switch (e) {
      case ImeChanged(:final open):
        _ime = open;
      case LinkDropped():
        _ime = false;
        // The TV may still think these are held: release them on reconnect.
        _pendingRelease.addAll(
          _held.keys.where((k) => !_pendingRelease.contains(k)),
        );
        _held.clear();
        _failLater();
    }
    _notify();
  }

  Future<void> _onPaired(String id, String? token, String fingerprint) async {
    final t = knownTvs.where((s) => s.id == id).firstOrNull;
    if (t == null) return;
    await _store.upsert(
      t.copyWith(token: token ?? t.token, fingerprint: fingerprint),
    );
  }

  Future<void> _closeLink() async {
    final link = _link;
    final sub = _linkSub;
    _link = null;
    _linkKey = null;
    _linkSub = null;
    _ime = false;
    unawaited(sub?.cancel());
    await link?.close();
  }

  /// Sends one command; false if it was dropped or failed.
  Future<bool> _command(Map<String, dynamic> cmd) async {
    if (!_resumed) return false;
    final link = _linkForSelected();
    if (link == null) return false;
    if (!link.isOpen || _connecting || link.isConnecting) {
      // Not connected: start connecting rather than queue the press to fire
      // late (the TV may be off, or the Allow prompt about to show).
      if (_probe == _Probe.on) _maybeConnect(now: true);
      return false;
    }
    _inFlight++;
    try {
      await link.send(cmd);
      return true;
    } on TvError catch (e) {
      _onLinkError(e);
      return false;
    } finally {
      _inFlight--;
    }
  }

  // ---- actions ----

  /// Sends [key]. A [repeat] is dropped while an earlier send is still in
  /// flight, so repeats never pile up.
  @override
  Future<void> key(
    String key, {
    KeyCmd cmd = KeyCmd.click,
    bool repeat = false,
  }) async {
    if (!isValidKey(key)) return;
    if (repeat && _inFlight > 0) return;
    if (!await _command(keyCommand(key, cmd: cmd))) return;
    if (_volumeKeys.contains(key) &&
        cmd != KeyCmd.press &&
        _volumeSupported == true) {
      // The screen shows the TV's real level, never a count of taps.
      _readVolumeSoon();
    }
    switch (cmd) {
      case KeyCmd.press:
        _held[key] = _now();
      case KeyCmd.release:
        _held.remove(key);
      case KeyCmd.click:
        break;
    }
  }

  /// `Hub._release_stuck`: a key still held 8 s after its Press (a lost
  /// finger-up) gets its Release, so the TV stops repeating it.
  Future<void> _releaseStuck() async {
    final now = _now();
    final stuck = [
      for (final e in _held.entries)
        if (now.difference(e.value) >= _holdLimit) e.key,
    ];
    for (final k in stuck) {
      _held.remove(k);
      await _command(keyCommand(k, cmd: KeyCmd.release));
    }
  }

  Future<void> _releasePending(TvLink link) async {
    final keys = List.of(_pendingRelease);
    _pendingRelease.clear();
    for (final k in keys) {
      try {
        await link.send(keyCommand(k, cmd: KeyCmd.release));
      } on TvError {
        // The link is gone again; the TV dropped the hold with it.
      }
    }
  }

  /// Replaces the TV's text with [value]. While one send is in flight, only
  /// the latest value waits; the ones in between are never sent.
  @override
  Future<void> typeText(String value) async {
    if (_typing) {
      _nextText = value;
      return;
    }
    _typing = true;
    final done = _typed = Completer<void>();
    try {
      String? next = value;
      while (next != null) {
        await _command(textCommand(next));
        next = _nextText;
        _nextText = null;
      }
    } finally {
      _typing = false;
      done.complete();
    }
  }

  /// Ends typing once the text still on its way has reached the TV.
  @override
  Future<void> textEnd() async {
    final typing = _typed;
    if (_typing && typing != null) await typing.future;
    await _command(textEndCommand());
  }

  // ---- apps ----

  TvRestApi _rest() {
    final ip = tv!.ip;
    if (_restApi == null || _restIp != ip) {
      _restApi = _restFactory(ip);
      _restIp = ip;
    }
    return _restApi!;
  }

  @override
  List<RowApp> get apps => [...builtInApps, ...?tv?.apps];

  @override
  Future<String?> launch(String appId) async {
    final app = apps.where((a) => a.appId == appId).firstOrNull;
    if (app == null || tv == null) return 'Unknown app';
    try {
      await _rest().launch(appId);
      return null;
    } catch (_) {
      return "Couldn't open ${app.name}";
    }
  }

  /// `Hub.add_app`: checks [id] with the TV before adding it to the row.
  @override
  Future<RowApp> addApp(String id) async {
    final t = tv;
    if (!isValidAppId(id)) {
      throw const AppError("That doesn't look like an app ID");
    }
    final existing = apps.where((a) => a.appId == id).firstOrNull;
    if (existing != null) return existing;
    if (t == null) throw const AppError('No TV selected');
    final AppState? info;
    try {
      info = await _rest().appInfo(id);
    } catch (_) {
      throw const AppError("Couldn't reach the TV to check that app");
    }
    if (info == null) throw const AppError("The TV doesn't have that app");
    final name = info.name.length > 40 ? info.name.substring(0, 40) : info.name;
    final app = RowApp(name, id, added: true);
    await _store.setApps(t.id, [...t.apps, app]);
    _notify();
    return app;
  }

  @override
  Future<void> removeApp(String id) async {
    if (builtInApps.any((a) => a.appId == id)) {
      throw const AppError("Built-in apps can't be removed");
    }
    final t = tv;
    if (t == null) return;
    await _store.setApps(t.id, [
      for (final a in t.apps)
        if (a.appId != id) a,
    ]);
    if (_open == id) _open = null;
    _notify();
  }

  /// `Hub.scan_open_app`: one pass over the row asking which app is on
  /// screen. The app open last time is asked first; an error ends the pass
  /// and keeps the last answer. The TV answers about one call a second.
  @visibleForTesting
  Future<void> scanOpenApp() async {
    if (_scanning) return;
    _scanning = true;
    try {
      if (state != RemoteState.on) {
        _open = null;
        return;
      }
      final ids = [
        for (final a in apps)
          if (a.appId != null) a.appId!,
      ];
      final open = _open;
      if (open != null && ids.remove(open)) ids.insert(0, open);
      final rest = _rest();
      for (final id in ids) {
        final AppState? info;
        try {
          info = await rest.appInfo(id);
        } catch (_) {
          return;
        }
        if (info != null && info.visible) {
          _open = id;
          return;
        }
      }
      _open = null;
    } finally {
      _scanning = false;
      _notify();
    }
  }

  // ---- volume ----

  /// Reads the TV's level; false if the TV doesn't answer over UPnP.
  Future<bool> _readVolume() async {
    if (tv == null) return false;
    try {
      final rest = _rest();
      final level = await rest.getVolume();
      final muted = await rest.getMute();
      _volume = level;
      _muted = muted;
      _notify();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// Every tick while connected: refresh a supported level, or look for the
  /// volume service again every 30 s while it's missing.
  Future<void> _refreshVolume() async {
    if (!(_link?.isOpen ?? false) || _connecting) return;
    if (_volumeSupported == true) {
      await _readVolume();
    } else if (!_now().isBefore(_volumeRetryAt)) {
      _volumeRetryAt = _now().add(_volumeRetry);
      if (await _readVolume()) _volumeSupported = true;
    }
  }

  /// Reads the level after a volume key. Keys arriving during a read ask
  /// for one more read after it, not one each.
  void _readVolumeSoon() {
    if (_volumeReading) {
      _volumeAgain = true;
      return;
    }
    _volumeReading = true;
    unawaited(() async {
      try {
        do {
          _volumeAgain = false;
          await _readVolume();
        } while (_volumeAgain);
      } finally {
        _volumeReading = false;
      }
    }());
  }

  @override
  Future<void> setVolume(int level) async {
    if (_volumeSupported != true || tv == null) return;
    final n = level.clamp(0, 100);
    try {
      await _rest().setVolume(n);
    } catch (_) {
      return;
    }
    _volume = n;
    _notify();
  }

  /// `Hub.power`: TV on → KEY_POWER and 4 s of "off"; otherwise Wake-on-LAN.
  /// Taps while waking, during a power call, in the off hold or without
  /// Wi-Fi are ignored. Returns a message to show, or null.
  @override
  Future<String?> power() async {
    final t = tv;
    if (t == null || _noWifi || _waking || _powering) return null;
    if (_now().isBefore(_offUntil)) return null;
    _powering = true;
    try {
      final info = await _fetchInfo(t.ip);
      if (info != null) {
        _misses = 0;
        _probe = info.powerOn ? _Probe.on : _Probe.standby;
      }
      final on =
          (info?.powerOn ?? false) ||
          (info == null && (_link?.isOpen ?? false));
      if (on) {
        final link = _linkForSelected();
        if (link == null) return null;
        try {
          await link.send(keyCommand('KEY_POWER'));
        } on TvError catch (e) {
          _onLinkError(e);
          return null;
        }
        _offUntil = _now().add(_offHold);
        _open = null;
        return null;
      }
      final mac = t.mac;
      if (mac == null) return PowerMsg.noMac;
      try {
        await _wake(mac, t.ip);
      } catch (_) {
        return PowerMsg.wakeFailed;
      }
      _waking = true;
      _wakeAt = _now();
      _wakeFailed = false;
      return null;
    } finally {
      _powering = false;
      _notify();
    }
  }

  /// "Try again" / "Ask again" on a card: forget the last failure and
  /// connect now.
  @override
  Future<void> reconnect() async {
    if (_linkError != _LinkError.certChanged) _linkError = _LinkError.none;
    _wakeFailed = false;
    _retryAt = DateTime(0);
    _backoffI = 0;
    await tick();
  }

  /// "Check again" on the can't-reach card: Wi-Fi, then the saved address,
  /// then either the remote connection or a search of the Wi-Fi, each shown
  /// as it runs. Ends cleared when it fixed things.
  @override
  Future<void> check() async {
    final t = tv;
    if (t == null || (_check?.running ?? false)) return;
    var steps = [
      const CheckStep(CheckKind.wifi, CheckStatus.running),
      CheckStep(CheckKind.address, CheckStatus.waiting, ip: t.ip),
      const CheckStep(CheckKind.search, CheckStatus.waiting),
    ];
    void show({CheckOutcome? outcome, DiscoveredTv? other}) {
      _check = ConnectionCheck(steps: steps, outcome: outcome, other: other);
      _notify();
    }

    void end() {
      _check = null;
      _notify();
    }

    bool gone() => _disposed || tv?.id != t.id;

    show();
    final local = await _localIp();
    if (gone()) return;
    if (local == null) {
      _noWifi = true;
      return end();
    }
    _noWifi = false;
    steps = [
      steps[0].as(CheckStatus.passed),
      steps[1].as(CheckStatus.running),
      steps[2],
    ];
    show();

    final info = await _fetchInfo(t.ip);
    if (gone()) return;
    if (info == null) {
      _takeProbe(null);
      steps = [
        steps[0],
        steps[1].as(CheckStatus.failed),
        steps[2].as(CheckStatus.running),
      ];
      show();
      if (await _refind(t, localIp: local) != null) return end();
      if (gone()) return;
      final other = _discovered.where((d) => !_sameTv(t, d)).firstOrNull;
      steps = [
        steps[0],
        steps[1],
        steps[2].as(CheckStatus.failed, name: other?.info.name),
      ];
      return show(
        outcome: other != null ? CheckOutcome.otherTv : CheckOutcome.notFound,
        other: other,
      );
    }

    _lastSeenAt = _now();
    _takeProbe(info.powerOn ? _Probe.on : _Probe.standby);
    if (!info.powerOn) return end();
    steps = [
      steps[0],
      steps[1].as(CheckStatus.passed),
      const CheckStep(CheckKind.link, CheckStatus.running),
    ];
    show();
    if (_linkError != _LinkError.certChanged) _linkError = _LinkError.none;
    _wakeFailed = false;
    _retryAt = DateTime(0);
    _backoffI = 0;
    _maybeConnect(now: true);
    await _connectDone;
    if (gone()) return;
    if ((_link?.isOpen ?? false) || _sticky) return end();
    steps = [steps[0], steps[1], steps[2].as(CheckStatus.failed)];
    show(outcome: CheckOutcome.refused);
  }

  /// Makes a saved TV the current one, whether or not it answers.
  @override
  Future<void> selectSaved(SavedTv t) async {
    _choices = const [];
    if (tv?.id == t.id) return;
    await _closeLink();
    _forgetTvState();
    await _store.select(t.id);
    _probe = null;
    _misses = 0;
    _probed = false;
    _notify();
    await tick();
  }

  /// Removes a saved TV and its pairing. Removing the current one moves to
  /// the next saved TV, or searches and offers what it finds.
  @override
  Future<void> forget(SavedTv t) async {
    final current = tv?.id == t.id;
    await _store.remove(t.id);
    if (!current) return _notify();
    await _closeLink();
    _forgetTvState();
    _probe = null;
    _misses = 0;
    _probed = false;
    final next = knownTvs.firstOrNull;
    if (next != null) {
      await _store.select(next.id);
      _notify();
      return tick();
    }
    _autoPick = false;
    _searching = true;
    _notify();
    await _restart();
  }

  @override
  Future<void> pairAgain() async {
    final t = tv;
    if (t == null) return;
    await _store.forgetPairing(t.id);
    await _closeLink();
    _linkError = _LinkError.none;
    _retryAt = DateTime(0);
    _backoffI = 0;
    await tick();
  }

  @override
  Future<void> setPadMode(PadMode m) async {
    await _store.setPadMode(m);
    _notify();
  }

  // ---- lifecycle ----

  /// The app went to the background: release anything held (a call came
  /// in mid-hold), then close the link and stop polling.
  void onPaused() {
    _resumed = false;
    _poll?.cancel();
    _poll = null;
    unawaited(_pause());
  }

  Future<void> _pause() async {
    final link = _link;
    final held = List.of(_held.keys);
    _held.clear();
    if (link != null && link.isOpen) {
      for (final k in held) {
        try {
          await link.send(keyCommand(k, cmd: KeyCmd.release));
        } on TvError {
          break;
        }
      }
    }
    await _closeLink();
  }

  void onResumed() {
    _resumed = true;
    unawaited(tick());
    _startPolling();
  }

  void _startPolling() {
    if (!_resumed || _disposed || _poll != null) return;
    _poll = Timer.periodic(_pollInterval, (_) => _tick(force: false));
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _poll?.cancel();
    unawaited(_notices.close());
    unawaited(_closeLink());
    super.dispose();
  }
}
