/// A version of Remora published as a GitHub Release.
class Release {
  const Release({
    required this.version,
    required this.notes,
    required this.apk,
    required this.size,
    this.sha256,
    this.sha256Url,
  });

  /// `1.2.0`: the release's tag without its `v`.
  final String version;

  /// The release notes, as written when it was published.
  final String notes;

  final Uri apk;

  /// The APK's size in bytes, for download progress.
  final int size;

  /// The APK's SHA-256 in hex, when GitHub reports it.
  final String? sha256;

  /// Otherwise, the `.sha256` file published next to the APK.
  final Uri? sha256Url;

  /// Reads a `GET /repos/{owner}/{repo}/releases/latest` reply. Null when the
  /// release has no APK attached.
  static Release? fromGitHub(Map<String, Object?> json) {
    final assets = (json['assets'] as List? ?? const [])
        .whereType<Map<String, Object?>>();
    Map<String, Object?>? named(bool Function(String) test) {
      for (final a in assets) {
        if (test(a['name'] as String? ?? '')) return a;
      }
      return null;
    }

    final apk = named((n) => n.endsWith('.apk'));
    final url = apk?['browser_download_url'] as String?;
    if (apk == null || url == null) return null;
    final digest = apk['digest'] as String?;
    final sums = named((n) => n == '${apk['name']}.sha256');
    final sumsUrl = sums?['browser_download_url'] as String?;
    return Release(
      version: _bare(json['tag_name'] as String? ?? ''),
      notes: (json['body'] as String? ?? '').replaceAll('\r\n', '\n').trim(),
      apk: Uri.parse(url),
      size: (apk['size'] as num?)?.toInt() ?? 0,
      sha256: digest != null && digest.startsWith('sha256:')
          ? digest.substring(7).toLowerCase()
          : null,
      sha256Url: sumsUrl == null ? null : Uri.parse(sumsUrl),
    );
  }

  factory Release.fromJson(Map<String, Object?> j) => Release(
    version: j['version'] as String,
    notes: j['notes'] as String? ?? '',
    apk: Uri.parse(j['apk'] as String),
    size: (j['size'] as num?)?.toInt() ?? 0,
    sha256: j['sha256'] as String?,
    sha256Url: j['sha256Url'] == null
        ? null
        : Uri.parse(j['sha256Url'] as String),
  );

  Map<String, Object?> toJson() => {
    'version': version,
    'notes': notes,
    'apk': '$apk',
    'size': size,
    'sha256': sha256,
    'sha256Url': sha256Url?.toString(),
  };
}

String _bare(String v) {
  var s = v.trim();
  if (s.startsWith('v') || s.startsWith('V')) s = s.substring(1);
  final plus = s.indexOf('+');
  return plus < 0 ? s : s.substring(0, plus);
}

/// Compares `1.10.0` and `1.9.0` number by number; a missing part counts as
/// 0, and a leading `v` and a `+build` are ignored.
int compareVersions(String a, String b) {
  List<int> parts(String v) =>
      _bare(v).split('.').map((p) => int.tryParse(p) ?? 0).toList();
  final x = parts(a), y = parts(b);
  for (var i = 0; i < x.length || i < y.length; i++) {
    final d = (i < x.length ? x[i] : 0) - (i < y.length ? y[i] : 0);
    if (d != 0) return d;
  }
  return 0;
}
