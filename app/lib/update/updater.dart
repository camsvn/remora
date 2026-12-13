import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'release.dart';

export 'release.dart';

/// Talks to GitHub. [HttpUpdateNet] is the real one; tests use a fake.
abstract interface class UpdateNet {
  /// The latest release's JSON. Throws when GitHub can't be reached or
  /// doesn't answer 200.
  Future<Map<String, Object?>> latestRelease();

  Future<String> getText(Uri url);

  /// Writes [url] to [to], reporting bytes received of the total.
  Future<void> download(
    Uri url,
    File to,
    void Function(int got, int total) progress,
  );
}

/// What the phone does: where files go and Android's installer.
abstract interface class UpdateHost {
  Future<Directory> cacheDir();

  /// Whether Android lets Remora install apps.
  Future<bool> canInstall();

  /// Opens Android's "Install unknown apps" setting for Remora.
  Future<void> openInstallSettings();

  /// Hands [apk] to Android's installer, which asks the user to confirm.
  Future<void> install(File apk);
}

enum UpdateStage {
  idle,
  checking,
  upToDate,
  available,
  downloading,

  /// Android doesn't yet let Remora install apps; its setting was opened.
  needsPermission,

  /// Android's installer was opened.
  installing,
  failed,
}

const _kLastCheck = 'update.lastCheck';
const _kRelease = 'update.release';
const _kAnnounced = 'update.announced';

/// Finds a newer Remora on GitHub and installs it, with one tap.
class Updater extends ChangeNotifier {
  Updater({
    required this.current,
    required this._net,
    required this._host,
    required this._prefs,
    DateTime Function()? now,
  }) : _now = now ?? DateTime.now {
    final saved = _prefs.getString(_kRelease);
    if (saved != null) {
      try {
        final r = Release.fromJson(jsonDecode(saved) as Map<String, Object?>);
        if (compareVersions(r.version, current) > 0) {
          _release = r;
          _stage = UpdateStage.available;
        }
      } catch (_) {}
    }
  }

  /// How often the app checks by itself.
  static const every = Duration(hours: 12);

  /// This app's version, e.g. `1.1.1`.
  final String current;
  final UpdateNet _net;
  final UpdateHost _host;
  final SharedPreferences _prefs;
  final DateTime Function() _now;

  UpdateStage _stage = UpdateStage.idle;
  Release? _release;
  double? _progress;
  String? _error;

  UpdateStage get stage => _stage;

  /// A release newer than this app, once one is known.
  Release? get release => _release;

  /// 0 to 1 while downloading.
  double? get progress => _progress;
  String? get error => _error;

  /// A newer version is waiting to be installed.
  bool get ready => _release != null;

  bool get busy =>
      _stage == UpdateStage.checking || _stage == UpdateStage.downloading;

  void _set(UpdateStage s, {String? error}) {
    _stage = s;
    _error = error;
    notifyListeners();
  }

  /// Checks quietly if the last check was [every] ago or longer.
  Future<void> checkIfDue() async {
    final last = _prefs.getInt(_kLastCheck);
    final at = DateTime.fromMillisecondsSinceEpoch(last ?? 0);
    if (last != null && _now().difference(at) < every) return;
    await check(quiet: true);
  }

  /// Asks GitHub for the latest release. [quiet] keeps a failure off the
  /// screen, for the checks the app makes by itself.
  Future<void> check({bool quiet = false}) async {
    if (busy) return;
    final before = _stage;
    _set(UpdateStage.checking);
    try {
      final r = Release.fromGitHub(await _net.latestRelease());
      await _prefs.setInt(_kLastCheck, _now().millisecondsSinceEpoch);
      if (r != null && compareVersions(r.version, current) > 0) {
        _release = r;
        await _prefs.setString(_kRelease, jsonEncode(r.toJson()));
        _set(UpdateStage.available);
      } else {
        _release = null;
        await _prefs.remove(_kRelease);
        _set(UpdateStage.upToDate);
      }
    } catch (_) {
      if (quiet) {
        _set(before);
      } else {
        _set(
          UpdateStage.failed,
          error:
              "Couldn't reach GitHub. Check this phone's internet and try "
              'again.',
        );
      }
    }
  }

  /// The release to tell the user about, the first time only.
  Release? takeAnnouncement() {
    final r = _release;
    if (r == null || _prefs.getString(_kAnnounced) == r.version) return null;
    _prefs.setString(_kAnnounced, r.version);
    return r;
  }

  /// Downloads the release (once), checks it, and opens Android's installer.
  Future<void> update() async {
    final r = _release;
    if (r == null || busy) return;
    final File apk;
    try {
      apk = await _fetch(r);
    } on _Damaged {
      _set(UpdateStage.failed, error: 'The download was damaged. Try again.');
      return;
    } catch (_) {
      _progress = null;
      _set(
        UpdateStage.failed,
        error:
            "Couldn't download the update. Check this phone's internet "
            'and try again.',
      );
      return;
    }
    try {
      if (!await _host.canInstall()) {
        await _host.openInstallSettings();
        _set(UpdateStage.needsPermission);
        return;
      }
      await _host.install(apk);
      _set(UpdateStage.installing);
    } catch (_) {
      _set(UpdateStage.failed, error: "Android couldn't open the installer.");
    }
  }

  /// The checked APK in the cache, downloading it if it isn't there yet.
  Future<File> _fetch(Release r) async {
    final dir = Directory('${(await _host.cacheDir()).path}/updates');
    await dir.create(recursive: true);
    final apk = File('${dir.path}/remora-${r.version}.apk');
    final want = r.sha256 ?? await _sumFrom(r.sha256Url);
    if (await apk.exists() && await _sum(apk) == want) return apk;

    await for (final f in dir.list()) {
      await f.delete(recursive: true);
    }
    _progress = 0;
    _set(UpdateStage.downloading);
    final part = File('${apk.path}.part');
    await _net.download(r.apk, part, (got, total) {
      final size = total > 0 ? total : r.size;
      if (size <= 0) return;
      _progress = (got / size).clamp(0.0, 1.0);
      notifyListeners();
    });
    _progress = null;
    if (await _sum(part) != want) {
      await part.delete();
      throw _Damaged();
    }
    return part.rename(apk.path);
  }

  Future<String?> _sumFrom(Uri? url) async {
    if (url == null) return null;
    final text = (await _net.getText(url)).trim();
    return text.split(RegExp(r'\s+')).first.toLowerCase();
  }

  static Future<String> _sum(File f) async =>
      (await sha256.bind(f.openRead()).first).toString();
}

class _Damaged implements Exception {}
