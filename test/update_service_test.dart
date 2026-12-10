import 'package:flutter_test/flutter_test.dart';

import 'package:my_app/services/update_service.dart';

Map<String, dynamic> _release(String tag, List<String> assetNames) => {
  'tag_name': tag,
  'body': 'Notes',
  'assets': [
    for (final name in assetNames)
      {'name': name, 'browser_download_url': 'https://example.com/$name'},
  ],
};

void main() {
  test('prefers garbage_detection_v<version>.apk', () {
    final info = UpdateService.parseLatestRelease(
      _release('v1.7.1', ['app-release.apk', 'garbage_detection_v1.7.1.apk']),
      '1.7.0',
    );

    expect(info!.updateAvailable, isTrue);
    expect(info.latestVersion, '1.7.1');
    expect(info.downloadUrl, endsWith('/garbage_detection_v1.7.1.apk'));
  });

  test('falls back to any APK when the expected name is missing', () {
    final info = UpdateService.parseLatestRelease(
      _release('v1.7.1', ['app-release.apk']),
      '1.7.0',
    );

    expect(info!.downloadUrl, endsWith('/app-release.apk'));
  });

  test('returns null when the release has no APK', () {
    final info = UpdateService.parseLatestRelease(
      _release('v1.7.1', ['notes.txt']),
      '1.7.0',
    );

    expect(info, isNull);
  });

  test('reads the version from the release page redirect', () {
    final info = UpdateService.parseReleaseRedirect(
      'https://github.com/shekhargayen/civicBuddy/releases/tag/v1.7.4',
      '1.7.3',
    );

    expect(info!.updateAvailable, isTrue);
    expect(info.latestVersion, '1.7.4');
    expect(
      info.downloadUrl,
      'https://github.com/shekhargayen/civicBuddy'
      '/releases/download/v1.7.4/garbage_detection_v1.7.4.apk',
    );
  });

  test('ignores redirects that are not a release tag', () {
    expect(
      UpdateService.parseReleaseRedirect(
        'https://github.com/shekhargayen/civicBuddy/releases',
        '1.7.3',
      ),
      isNull,
    );
  });

  test('compares versions numerically', () {
    bool newer(String latest, String current) =>
        UpdateService.parseLatestRelease(
          _release('v$latest', ['a.apk']),
          current,
        )!.updateAvailable;

    expect(newer('1.10.0', '1.9.0'), isTrue);
    expect(newer('1.7.0', '1.7.0'), isFalse);
    expect(newer('1.6.2', '1.7.0'), isFalse);
    expect(newer('2.0.0', '1.7.0'), isTrue);
  });

  group('release list', () {
    Map<String, dynamic> rel(String tag, String body, {bool pre = false}) => {
      ..._release(tag, ['garbage_detection_$tag.apk']),
      'body': body,
      'prerelease': pre,
      'draft': false,
    };

    final list = [
      rel('v1.8.28', '## Changes\n- Release CivicBuddy v1.8.28\n- Thumbnails'),
      rel('v1.8.29', '## Changes\n- Beta only', pre: true),
      rel('v1.8.26', '## Changes\n- Photo tags'),
      rel('v1.8.27', '## Changes\n- Landmarks\n- `Code` **bold**'),
      rel('v1.8.25', '## Changes\n- Already installed'),
    ];

    test('offers the newest version, not the next one', () {
      final info = UpdateService.parseReleaseList(list, '1.8.25')!;

      expect(info.updateAvailable, isTrue);
      expect(info.latestVersion, '1.8.28');
      expect(info.downloadUrl, endsWith('/garbage_detection_v1.8.28.apk'));
    });

    test('collects the changes of every skipped version, newest first', () {
      final info = UpdateService.parseReleaseList(list, '1.8.25')!;

      expect(info.skipped.map((v) => v.version), [
        '1.8.28',
        '1.8.27',
        '1.8.26',
      ]);
      expect(info.skipped.first.changes, ['Thumbnails']);
      expect(info.skipped[1].changes, ['Landmarks', 'Code bold']);
    });

    test('up to date: no update and nothing skipped', () {
      final info = UpdateService.parseReleaseList(list, '1.8.28')!;

      expect(info.updateAvailable, isFalse);
      expect(info.skipped, isEmpty);
    });

    test('skips a newest release that has no APK', () {
      final info = UpdateService.parseReleaseList([
        {...rel('v1.9.0', 'x'), 'assets': <dynamic>[]},
        ...list,
      ], '1.8.25')!;

      expect(info.latestVersion, '1.8.28');
    });
  });
}
