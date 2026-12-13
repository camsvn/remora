import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../tv/protocol.dart';

const _keep = Object();

/// A TV this phone knows, with its pairing.
class SavedTv {
  const SavedTv({
    required this.ip,
    required this.name,
    required this.model,
    this.mac,
    this.token,
    this.fingerprint,
    this.apps = const [],
  });

  final String ip;
  final String name;
  final String model;
  final String? mac;
  final String? token;

  /// SHA-256 of the TV's certificate, pinned at pairing.
  final String? fingerprint;

  /// Apps added to this TV's row from this phone (the **+** tile).
  final List<RowApp> apps;

  /// Stable identity: the MAC once known (IPs change), else the IP.
  String get id => mac ?? ip;

  /// Pass `null` explicitly to clear a nullable field.
  SavedTv copyWith({
    String? ip,
    String? name,
    String? model,
    Object? mac = _keep,
    Object? token = _keep,
    Object? fingerprint = _keep,
    List<RowApp>? apps,
  }) => SavedTv(
    ip: ip ?? this.ip,
    name: name ?? this.name,
    model: model ?? this.model,
    mac: identical(mac, _keep) ? this.mac : mac as String?,
    token: identical(token, _keep) ? this.token : token as String?,
    fingerprint: identical(fingerprint, _keep)
        ? this.fingerprint
        : fingerprint as String?,
    apps: apps ?? this.apps,
  );

  Map<String, dynamic> toJson() => {
    'ip': ip,
    'name': name,
    'model': model,
    'mac': mac,
    'token': token,
    'fingerprint': fingerprint,
    'apps': [
      for (final a in apps) {'name': a.name, 'appId': a.appId},
    ],
  };

  factory SavedTv.fromJson(Map<String, dynamic> j) => SavedTv(
    ip: j['ip'] as String,
    name: j['name'] as String? ?? 'Samsung TV',
    model: j['model'] as String? ?? '',
    mac: j['mac'] as String?,
    token: j['token'] as String?,
    fingerprint: j['fingerprint'] as String?,
    apps: _appsFromJson(j['apps']),
  );

  /// Added apps from a save; entries without a valid ID are dropped, and a
  /// save from before apps existed has none.
  static List<RowApp> _appsFromJson(Object? raw) => [
    if (raw is List)
      for (final a in raw)
        if (a is Map &&
            a['appId'] is String &&
            isValidAppId(a['appId'] as String))
          RowApp(
            '${a['name'] ?? a['appId']}',
            a['appId'] as String,
            added: true,
          ),
  ];
}

enum PadMode { buttons, swipe }

/// Everything the app keeps between launches (spec: Persistence).
class TvStore {
  TvStore._(this._prefs, this._tvs, this._selectedId, this._padMode);

  static const _kTvs = 'tvs', _kSelected = 'selectedTv', _kPad = 'padMode';

  final SharedPreferences _prefs;
  List<SavedTv> _tvs;
  String? _selectedId;
  PadMode _padMode;

  static Future<TvStore> load() async {
    final prefs = await SharedPreferences.getInstance();
    var tvs = <SavedTv>[];
    try {
      final raw = prefs.getString(_kTvs);
      if (raw != null) {
        tvs = [
          for (final j in jsonDecode(raw) as List)
            SavedTv.fromJson(j as Map<String, dynamic>),
        ];
      }
    } catch (_) {
      tvs = [];
    }
    final pad = PadMode.values
        .where((m) => m.name == prefs.getString(_kPad))
        .firstOrNull;
    return TvStore._(
      prefs,
      tvs,
      prefs.getString(_kSelected),
      pad ?? PadMode.swipe,
    );
  }

  List<SavedTv> get tvs => List.unmodifiable(_tvs);

  SavedTv? get selected => _tvs.where((t) => t.id == _selectedId).firstOrNull;

  PadMode get padMode => _padMode;

  /// Adds [tv] or updates the entry for the same TV: same id, same MAC with a
  /// new IP, or an IP-only entry whose MAC is now known. Keeps the existing
  /// pairing when [tv] carries none.
  Future<void> upsert(SavedTv tv) async {
    final i = _tvs.indexWhere(
      (t) =>
          t.id == tv.id ||
          (tv.mac != null && t.mac == tv.mac) ||
          (t.mac == null && tv.mac != null && t.ip == tv.ip),
    );
    if (i < 0) {
      _tvs = [..._tvs, tv];
    } else {
      final old = _tvs[i];
      final merged = tv.copyWith(
        mac: tv.mac ?? old.mac,
        token: tv.token ?? old.token,
        fingerprint: tv.fingerprint ?? old.fingerprint,
        apps: tv.apps.isEmpty ? old.apps : tv.apps,
      );
      if (_selectedId == old.id) _selectedId = merged.id;
      _tvs = [..._tvs]..[i] = merged;
    }
    await _saveTvs();
  }

  Future<void> select(String id) async {
    _selectedId = id;
    await _prefs.setString(_kSelected, id);
  }

  /// Drops the TV with [id], and the selection if it was that TV.
  Future<void> remove(String id) async {
    _tvs = [
      for (final t in _tvs)
        if (t.id != id) t,
    ];
    if (_selectedId == id) {
      _selectedId = null;
      await _prefs.remove(_kSelected);
    }
    await _saveTvs();
  }

  Future<void> forgetPairing(String id) async {
    _tvs = [
      for (final t in _tvs)
        t.id == id ? t.copyWith(token: null, fingerprint: null) : t,
    ];
    await _saveTvs();
  }

  /// Replaces the added apps of the TV with [tvId].
  Future<void> setApps(String tvId, List<RowApp> apps) async {
    _tvs = [for (final t in _tvs) t.id == tvId ? t.copyWith(apps: apps) : t];
    await _saveTvs();
  }

  Future<void> setPadMode(PadMode m) async {
    _padMode = m;
    await _prefs.setString(_kPad, m.name);
  }

  Future<void> _saveTvs() async {
    await _prefs.setString(
      _kTvs,
      jsonEncode([for (final t in _tvs) t.toJson()]),
    );
    final id = _selectedId;
    if (id != null) await _prefs.setString(_kSelected, id);
  }
}
