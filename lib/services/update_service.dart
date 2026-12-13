import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path_provider/path_provider.dart';

/// The changes of one release, as plain lines.
class VersionChanges {
  final String version;
  final List<String> changes;

  const VersionChanges(this.version, this.changes);
}

/// The newest published release and its notes (for "What's new" and the
/// Home notifications).
class ReleaseNote {
  final String version;
  final List<String> changes;
  final DateTime? publishedAt;
  final String url;

  const ReleaseNote({
    required this.version,
    required this.changes,
    required this.publishedAt,
    required this.url,
  });
}

class UpdateInfo {
  final bool updateAvailable;
  final String currentVersion;
  final String latestVersion;
  final String downloadUrl;
  final String releaseNotes;

  /// Every version newer than the installed one, newest first, with its
  /// changes: a user who skipped several releases sees all of them. Empty
  /// when the notes could not be read.
  final List<VersionChanges> skipped;

  const UpdateInfo({
    required this.updateAvailable,
    required this.currentVersion,
    required this.latestVersion,
    required this.downloadUrl,
    required this.releaseNotes,
    this.skipped = const [],
  });

  UpdateInfo withSkipped(List<VersionChanges> skipped) => UpdateInfo(
    updateAvailable: updateAvailable,
    currentVersion: currentVersion,
    latestVersion: latestVersion,
    downloadUrl: downloadUrl,
    releaseNotes: releaseNotes,
    skipped: skipped,
  );
}

class UpdateService {
  static const String _repositoryOwner = 'shekhargayen';
  static const String _repositoryName = 'civicBuddy';

  // Recent releases, newest first: the latest one to install, plus the
  // notes of every version the user skipped (one request).
  static const String _releasesUrl =
      'https://api.github.com/repos/'
      '$_repositoryOwner/$_repositoryName/releases?per_page=30';

  // Web page that redirects to /releases/tag/<tag>. Unlike the API it has no
  // 60-requests-per-hour limit, which many phones behind one mobile-network
  // IP can exhaust.
  static const String _latestReleasePageUrl =
      'https://github.com/$_repositoryOwner/$_repositoryName/releases/latest';

  /// Updates are installed from an APK, which only works on Android.
  static bool get isSupported => Platform.isAndroid;

  static Future<UpdateInfo?> checkForUpdate() async {
    if (!isSupported) {
      return null;
    }

    try {
      final packageInfo = await PackageInfo.fromPlatform();

      // Version actually installed on the phone.
      final currentVersion = packageInfo.version.trim();

      return await _checkViaApi(currentVersion) ??
          await _checkViaReleasePage(currentVersion);
    } catch (e) {
      return null;
    }
  }

  // The release list, shared by the update check, "What's new" and the
  // notifications for a few minutes, so opening them does not use up
  // GitHub's 60-requests-per-hour limit.
  static List<dynamic>? _releases;
  static DateTime? _releasesFetchedAt;
  static const Duration _releasesCacheTime = Duration(minutes: 10);

  static Future<List<dynamic>?> _fetchReleases({bool fresh = false}) async {
    final cached = _releases;
    final fetchedAt = _releasesFetchedAt;
    if (!fresh &&
        cached != null &&
        fetchedAt != null &&
        DateTime.now().difference(fetchedAt) < _releasesCacheTime) {
      return cached;
    }
    try {
      final response = await http
          .get(
            Uri.parse(_releasesUrl),
            headers: const {
              'Accept': 'application/vnd.github+json',
              'Cache-Control': 'no-cache',
            },
          )
          .timeout(const Duration(seconds: 15));

      if (response.statusCode != 200) {
        return cached;
      }

      final data = jsonDecode(response.body);
      if (data is! List) return cached;
      _releases = data;
      _releasesFetchedAt = DateTime.now();
      return data;
    } catch (e) {
      return cached;
    }
  }

  /// Preferred source: includes the release notes.
  static Future<UpdateInfo?> _checkViaApi(String currentVersion) async {
    final data = await _fetchReleases(fresh: true);
    return data == null ? null : parseReleaseList(data, currentVersion);
  }

  /// The newest published release with its change lines, on any platform.
  /// Null when GitHub cannot be reached.
  static Future<ReleaseNote?> latestReleaseNote() async {
    final data = await _fetchReleases();
    return data == null ? null : parseLatestNote(data);
  }

  /// The highest-numbered published release in GitHub's release list.
  static ReleaseNote? parseLatestNote(List<dynamic> data) {
    final releases = data
        .whereType<Map<String, dynamic>>()
        .where((r) => r['draft'] != true && r['prerelease'] != true)
        .where((r) => (r['tag_name']?.toString() ?? '').isNotEmpty)
        .toList();
    if (releases.isEmpty) return null;
    releases.sort(
      (a, b) => _compareVersions(
        _cleanVersion(b['tag_name'].toString()),
        _cleanVersion(a['tag_name'].toString()),
      ),
    );
    final latest = releases.first;
    final version = _cleanVersion(latest['tag_name'].toString());
    return ReleaseNote(
      version: version,
      changes: changeLines(latest['body']?.toString() ?? ''),
      publishedAt: DateTime.tryParse(latest['published_at']?.toString() ?? '')
          ?.toLocal(),
      url:
          latest['html_url']?.toString() ??
          'https://github.com/$_repositoryOwner/$_repositoryName/releases',
    );
  }

  /// Whether [latest] is a higher version number than [current].
  static bool isNewer(String latest, String current) =>
      _isNewerVersion(_cleanVersion(latest), _cleanVersion(current));

  /// Reads GitHub's release list: the newest published release is the one
  /// to install (never the next one after the user's version: each APK is
  /// the whole app, so any old version updates straight to the newest), and
  /// the notes of every release newer than [currentVersion] are collected.
  static UpdateInfo? parseReleaseList(
    List<dynamic> data,
    String currentVersion,
  ) {
    final releases = data
        .whereType<Map<String, dynamic>>()
        .where((r) => r['draft'] != true && r['prerelease'] != true)
        .where((r) => (r['tag_name']?.toString() ?? '').isNotEmpty)
        .toList();

    // Newest version first (by number, not by publish date).
    releases.sort(
      (a, b) => _compareVersions(
        _cleanVersion(b['tag_name'].toString()),
        _cleanVersion(a['tag_name'].toString()),
      ),
    );

    for (final latest in releases) {
      final info = parseLatestRelease(latest, currentVersion);
      if (info == null) continue; // no APK attached: try the next one
      if (!info.updateAvailable) return info;

      final latestVersion = info.latestVersion;
      return info.withSkipped([
        for (final r in releases)
          if (_compareVersions(
                    _cleanVersion(r['tag_name'].toString()),
                    currentVersion,
                  ) >
                  0 &&
              _compareVersions(
                    _cleanVersion(r['tag_name'].toString()),
                    latestVersion,
                  ) <=
                  0)
            VersionChanges(
              _cleanVersion(r['tag_name'].toString()),
              changeLines(r['body']?.toString() ?? ''),
            ),
      ]);
    }
    return null;
  }

  /// Release notes (Markdown) as plain change lines, without headings and
  /// the "Release CivicBuddy vX" version-bump line.
  static List<String> changeLines(String markdown) => markdown
      .split('\n')
      .map((line) => line.trim())
      .where((line) => line.isNotEmpty && !line.startsWith('#'))
      .map(
        (line) => line
            .replaceFirst(RegExp(r'^[-*]\s+'), '')
            .replaceAll(RegExp(r'\*\*|__|`'), ''),
      )
      .where((line) => !RegExp(r'^Release CivicBuddy v\d').hasMatch(line))
      .toList();

  /// Fallback when the API is rate-limited or unavailable.
  static Future<UpdateInfo?> _checkViaReleasePage(String currentVersion) async {
    final client = http.Client();

    try {
      var url = Uri.parse(_latestReleasePageUrl);

      // Follow redirects ourselves until one points at /releases/tag/<tag>.
      // Earlier hops can be "repository moved" redirects after a rename.
      for (var hop = 0; hop < 5; hop++) {
        final request = http.Request('GET', url)..followRedirects = false;

        final response = await client
            .send(request)
            .timeout(const Duration(seconds: 15));
        await response.stream.drain<void>();

        final location = response.headers['location'];

        if (location == null) {
          return null;
        }

        final info = parseReleaseRedirect(location, currentVersion);

        if (info != null) {
          return info;
        }

        url = url.resolve(location);
      }

      return null;
    } catch (e) {
      return null;
    } finally {
      client.close();
    }
  }

  /// Reads the tag from a ".../releases/tag/v1.2.3" redirect. CI attaches
  /// `garbage_detection_v<version>.apk` to every release, so the download URL
  /// can be built from the tag. Release notes are not available this way.
  static UpdateInfo? parseReleaseRedirect(
    String location,
    String currentVersion,
  ) {
    final match = RegExp(r'/releases/tag/([^/?#]+)').firstMatch(location);

    if (match == null) {
      return null;
    }

    final tag = Uri.decodeComponent(match.group(1)!);
    final latestVersion = _cleanVersion(tag);

    if (!RegExp(r'^\d+\.\d+\.\d+$').hasMatch(latestVersion)) {
      return null;
    }

    return UpdateInfo(
      updateAvailable: _isNewerVersion(latestVersion, currentVersion),
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      downloadUrl:
          'https://github.com/$_repositoryOwner/$_repositoryName'
          '/releases/download/$tag/garbage_detection_v$latestVersion.apk',
      releaseNotes: '',
    );
  }

  /// Reads a GitHub "latest release" response. Returns null when the
  /// release has no tag or no APK attached.
  static UpdateInfo? parseLatestRelease(
    Map<String, dynamic> data,
    String currentVersion,
  ) {
    final tagName = data['tag_name']?.toString() ?? '';

    if (tagName.isEmpty) {
      return null;
    }

    final latestVersion = _cleanVersion(tagName);

    // Find APK.
    final assets = data['assets'];

    if (assets is! List) {
      return null;
    }

    // Prefer garbage_detection_v<version>.apk (the name v1.4.0 and older
    // look for), but fall back to any other .apk attached to the release.
    final expectedName = 'garbage_detection_v$latestVersion.apk';

    String? downloadUrl;
    String? fallbackUrl;

    for (final asset in assets) {
      if (asset is! Map<String, dynamic>) {
        continue;
      }

      final name = (asset['name']?.toString() ?? '').toLowerCase();
      final url = asset['browser_download_url']?.toString() ?? '';

      if (url.isEmpty || !name.endsWith('.apk')) {
        continue;
      }

      if (name == expectedName.toLowerCase()) {
        downloadUrl = url;
        break;
      }

      fallbackUrl ??= url;
    }

    downloadUrl ??= fallbackUrl;

    if (downloadUrl == null) {
      return null;
    }

    return UpdateInfo(
      updateAvailable: _isNewerVersion(latestVersion, currentVersion),
      currentVersion: currentVersion,
      latestVersion: latestVersion,
      downloadUrl: downloadUrl,
      releaseNotes: data['body']?.toString().trim() ?? '',
    );
  }

  static String _cleanVersion(String version) {
    return version.trim().replaceFirst(RegExp(r'^v', caseSensitive: false), '');
  }

  static bool _isNewerVersion(String latest, String current) =>
      _compareVersions(latest, current) > 0;

  /// Negative, zero or positive as [a] is older than, equal to or newer
  /// than [b].
  static int _compareVersions(String a, String b) {
    final aParts = _versionParts(a);
    final bParts = _versionParts(b);

    for (int i = 0; i < 3; i++) {
      if (aParts[i] != bParts[i]) {
        return aParts[i].compareTo(bParts[i]);
      }
    }

    return 0;
  }

  static List<int> _versionParts(String version) {
    final cleaned = _cleanVersion(version);
    final parts = cleaned.split('.');

    return List<int>.generate(3, (index) {
      if (index >= parts.length) {
        return 0;
      }

      return int.tryParse(parts[index].replaceAll(RegExp(r'[^0-9]'), '')) ?? 0;
    });
  }

  static Future<File> downloadApk(
    String downloadUrl, {
    void Function(int received, int total)? onProgress,
  }) async {
    final client = http.Client();

    try {
      final request = http.Request('GET', Uri.parse(downloadUrl));

      request.headers['Cache-Control'] = 'no-cache';

      final response = await client.send(request);

      if (response.statusCode != 200) {
        throw Exception('APK download failed: ${response.statusCode}');
      }

      final directory = await getTemporaryDirectory();

      final file = File('${directory.path}/garbage_detection_update.apk');

      if (await file.exists()) {
        await file.delete();
      }

      final sink = file.openWrite();

      int received = 0;
      final total = response.contentLength ?? -1;

      await for (final chunk in response.stream) {
        received += chunk.length;

        sink.add(chunk);

        onProgress?.call(received, total);
      }

      await sink.close();

      if (!await file.exists()) {
        throw Exception('Downloaded APK file was not found.');
      }

      final fileSize = await file.length();

      if (fileSize == 0) {
        throw Exception('Downloaded APK is empty.');
      }

      return file;
    } finally {
      client.close();
    }
  }
}
