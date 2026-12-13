import 'package:flutter_test/flutter_test.dart';
import 'package:tv_remote/update/release.dart';

Map<String, Object?> _json({
  String tag = 'v1.2.0',
  List<Map<String, Object?>>? assets,
}) => {
  'tag_name': tag,
  'body': 'Find the TV again.\r\nGlass settings.',
  'assets':
      assets ??
      [
        {
          'name': 'remora-1.2.0.apk',
          'size': 8000000,
          'browser_download_url': 'https://example.test/remora-1.2.0.apk',
          'digest': 'sha256:${'ab' * 32}',
        },
      ],
};

void main() {
  group('compareVersions', () {
    test('compares number by number, not as text', () {
      expect(compareVersions('1.10.0', '1.9.0'), greaterThan(0));
      expect(compareVersions('1.2.0', '1.2.0'), 0);
      expect(compareVersions('1.2', '1.2.0'), 0);
      expect(compareVersions('1.1.1', '1.2.0'), lessThan(0));
      expect(compareVersions('2.0.0', '1.99.99'), greaterThan(0));
    });

    test('ignores a build number and a leading v', () {
      expect(compareVersions('v1.2.0', '1.2.0+7'), 0);
    });
  });

  group('Release.fromGitHub', () {
    test('reads the version, notes, APK and its checksum', () {
      final r = Release.fromGitHub(_json())!;
      expect(r.version, '1.2.0');
      expect(r.notes, 'Find the TV again.\nGlass settings.');
      expect(r.apk.toString(), 'https://example.test/remora-1.2.0.apk');
      expect(r.size, 8000000);
      expect(r.sha256, 'ab' * 32);
      expect(r.sha256Url, isNull);
    });

    test('without a digest, points at the .sha256 asset', () {
      final r = Release.fromGitHub(
        _json(
          assets: [
            {
              'name': 'remora-1.2.0.apk',
              'size': 1,
              'browser_download_url': 'https://example.test/a.apk',
            },
            {
              'name': 'remora-1.2.0.apk.sha256',
              'size': 90,
              'browser_download_url': 'https://example.test/a.apk.sha256',
            },
          ],
        ),
      )!;
      expect(r.sha256, isNull);
      expect(r.sha256Url.toString(), 'https://example.test/a.apk.sha256');
    });

    test('is null when the release has no APK', () {
      expect(Release.fromGitHub(_json(assets: [])), isNull);
    });

    test('survives a round trip through storage', () {
      final r = Release.fromGitHub(_json())!;
      final back = Release.fromJson(r.toJson());
      expect(back.version, r.version);
      expect(back.notes, r.notes);
      expect(back.apk, r.apk);
      expect(back.sha256, r.sha256);
    });
  });
}
