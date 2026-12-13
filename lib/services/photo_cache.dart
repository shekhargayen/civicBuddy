import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'survey_service.dart';

/// Thrown instead of downloading a full photo while low-data mode is on.
class PhotoPausedException implements Exception {
  const PhotoPausedException();
}

/// Survey photos kept on this phone, so each one is downloaded from Supabase
/// once instead of every time a screen shows it (the free plan allows 5 GB of
/// downloads a month).
///
/// Lists and the map show a small thumbnail (`photo_1.thumb.jpg`, about
/// 25 KB, stored next to the photo); the full photo is only downloaded when
/// it is opened. Photos do not change after upload, so they are cached by
/// their storage path, not by the signed link, which is new every time.
class PhotoCache {
  PhotoCache._();

  static final CacheManager _thumbs = CacheManager(
    Config(
      'civicbuddyThumbs',
      stalePeriod: const Duration(days: 90),
      maxNrOfCacheObjects: 3000,
    ),
  );

  static final CacheManager _full = CacheManager(
    Config(
      'civicbuddyPhotos',
      stalePeriod: const Duration(days: 30),
      maxNrOfCacheObjects: 250,
    ),
  );

  static final Map<String, Future<File>> _loading = {};

  // Photos from before thumbnails existed, until the backup makes theirs.
  static final Set<String> _noThumb = {};

  // Low-data mode (egress watch, Dashboard/supabase/setup.sql section 7):
  // when CivicBuddy has used 95% of its monthly download allowance, only
  // thumbnails and photos already on the phone are shown until it resets.
  static bool _lowData = false;
  static DateTime? _lowDataUntil;
  static DateTime _statusAt = DateTime.fromMillisecondsSinceEpoch(0);
  static Future<void>? _statusCheck;

  static bool get isLowData => _lowData;

  /// The day the monthly allowance resets (UTC), while low-data mode is on.
  static DateTime? get lowDataUntil => _lowDataUntil;

  // Downloaded bytes not yet added to the egress count.
  static int _pendingBytes = 0;
  static Timer? _flushTimer;

  /// Where the thumbnail of the photo at [path] is stored.
  static String thumbPathOf(String path) => path.endsWith('.jpg')
      ? '${path.substring(0, path.length - 4)}.thumb.jpg'
      : '$path.thumb.jpg';

  /// The thumbnail of [path]; the full photo if it has none yet.
  static Future<File> thumbnail(String path) => _once('t:$path', () async {
    final thumb = thumbPathOf(path);
    final cached =
        await _thumbs.getFileFromCache(thumb) ??
        await _full.getFileFromCache(path);
    if (cached != null) return cached.file;
    await _checkStatus();
    if (!_noThumb.contains(path)) {
      try {
        return await _download(_thumbs, thumb);
      } catch (_) {
        _noThumb.add(path);
      }
    }
    if (_lowData) throw const PhotoPausedException();
    return _download(_full, path);
  });

  /// The full photo at [path]; throws [PhotoPausedException] in low-data
  /// mode unless it is already on the phone.
  static Future<File> full(String path) => _once('f:$path', () async {
    final cached = await _full.getFileFromCache(path);
    if (cached != null) return cached.file;
    await _checkStatus();
    if (_lowData) throw const PhotoPausedException();
    return _download(_full, path);
  });

  /// Keeps a just-uploaded thumbnail, so the surveyor's own photos never need
  /// downloading.
  static Future<void> rememberThumbnail(String thumbPath, Uint8List bytes) =>
      _thumbs.putFile(thumbPath, bytes, key: thumbPath, fileExtension: 'jpg');

  /// Deletes every cached photo (on sign-out).
  static Future<void> clear() async {
    _noThumb.clear();
    await Future.wait([_thumbs.emptyCache(), _full.emptyCache()]);
  }

  // The block body matters: `() => _loading.remove(key)` would return the
  // removed future itself, and whenComplete would then wait for the future it
  // is completing, forever (photos stuck loading in v1.8.28 to v1.8.30).
  static Future<File> _once(String key, Future<File> Function() load) =>
      _loading[key] ??= load().whenComplete(() {
        _loading.remove(key);
      });

  /// A signed link to the file at [path], valid for an hour.
  static Future<String> signedUrl(String path) => Supabase
      .instance
      .client
      .storage
      .from(SurveyService.photoBucket)
      .createSignedUrl(path, 3600);

  static Future<File> _download(CacheManager cache, String path) async {
    final url = await signedUrl(path);
    final info = await cache.downloadFile(url, key: path);
    _count(await info.file.length());
    return info.file;
  }

  /// Asks Supabase whether low-data mode is on, at most every 10 minutes.
  static Future<void> _checkStatus() {
    final check = _statusCheck;
    if (check != null &&
        DateTime.now().difference(_statusAt) < const Duration(minutes: 10)) {
      return check;
    }
    _statusAt = DateTime.now();
    return _statusCheck = _loadStatus();
  }

  static Future<void> _loadStatus() async {
    try {
      final status = await Supabase.instance.client
          .rpc('egress_status')
          .timeout(const Duration(seconds: 5));
      if (status is Map) {
        _lowData = status['low_data'] == true;
        _lowDataUntil = DateTime.tryParse(
          status['resets_on']?.toString() ?? '',
        );
      }
    } catch (_) {
      // Not set up, or offline: keep the last answer.
    }
  }

  /// Adds downloaded bytes to the monthly download estimate (sent in one
  /// request every 30 seconds).
  static void _count(int bytes) {
    _pendingBytes += bytes;
    _flushTimer ??= Timer(const Duration(seconds: 30), _flush);
  }

  static Future<void> _flush() async {
    _flushTimer = null;
    final bytes = _pendingBytes;
    _pendingBytes = 0;
    if (bytes <= 0) return;
    try {
      await Supabase.instance.client.rpc(
        'egress_add',
        params: {'p_source': 'app', 'p_bytes': bytes},
      );
    } catch (_) {
      // Best effort.
    }
  }
}

/// A survey photo from [PhotoCache]: the thumbnail, or the full photo when
/// [full] is true.
class SurveyPhotoImage extends StatefulWidget {
  const SurveyPhotoImage({
    super.key,
    required this.path,
    this.full = false,
    this.fit = BoxFit.cover,
    this.width,
    this.height,
    this.loading,
    this.error,
  });

  final String path;
  final bool full;
  final BoxFit fit;
  final double? width;
  final double? height;
  final WidgetBuilder? loading;
  final WidgetBuilder? error;

  @override
  State<SurveyPhotoImage> createState() => _SurveyPhotoImageState();
}

class _SurveyPhotoImageState extends State<SurveyPhotoImage> {
  late Future<_PhotoSource> _source = _load();

  Future<_PhotoSource> _load() async {
    try {
      final file = widget.full
          ? await PhotoCache.full(widget.path)
          : await PhotoCache.thumbnail(widget.path);
      return _PhotoSource(file: file);
    } on PhotoPausedException {
      rethrow;
    } catch (error, stack) {
      debugPrint('CivicBuddy: photo cache failed for ${widget.path}: $error');
      debugPrintStack(stackTrace: stack, maxFrames: 8);
      return _network();
    }
  }

  // The way photos were shown before the cache (v1.8.27): a signed link,
  // straight from the network. Used when the cache fails on this phone, so a
  // photo always shows. The thumbnail is tried first; Supabase refuses to
  // sign a link to a file that does not exist.
  Future<_PhotoSource> _network() async {
    if (!widget.full) {
      try {
        return _PhotoSource(
          url: await PhotoCache.signedUrl(PhotoCache.thumbPathOf(widget.path)),
        );
      } catch (_) {
        // No thumbnail yet: the full photo below.
      }
    }
    return _PhotoSource(url: await PhotoCache.signedUrl(widget.path));
  }

  void _fallBackToNetwork() {
    if (!mounted) return;
    final source = _network();
    // Block body: setState rejects a callback that returns a Future.
    setState(() {
      _source = source;
    });
  }

  @override
  void didUpdateWidget(SurveyPhotoImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.full != widget.full) {
      _source = _load();
    }
  }

  Widget _error(BuildContext context) =>
      widget.error?.call(context) ??
      const Center(child: Icon(Icons.broken_image_outlined));

  Widget _loading(BuildContext context) =>
      widget.loading?.call(context) ??
      const Center(child: CircularProgressIndicator(strokeWidth: 2));

  @override
  Widget build(BuildContext context) {
    // Thumbnails are decoded about the size they are shown (1.5x, so a wide
    // photo still fills a square), which keeps memory low when a full photo
    // stands in for a missing thumbnail.
    final width = widget.width;
    final decodeWidth = !widget.full && width != null
        ? (width * MediaQuery.devicePixelRatioOf(context) * 1.5).round()
        : null;

    return FutureBuilder<_PhotoSource>(
      future: _source,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error(context);
        final source = snapshot.data;
        if (source == null) return _loading(context);

        final file = source.file;
        if (file != null) {
          return Image.file(
            file,
            width: widget.width,
            height: widget.height,
            fit: widget.fit,
            cacheWidth: decodeWidth,
            errorBuilder: (context, error, _) {
              // A cached file this phone cannot show: try the network.
              debugPrint('CivicBuddy: cached photo unreadable: $error');
              WidgetsBinding.instance.addPostFrameCallback(
                (_) => _fallBackToNetwork(),
              );
              return _loading(context);
            },
          );
        }

        return Image.network(
          source.url!,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth: decodeWidth,
          loadingBuilder: (context, child, progress) =>
              progress == null ? child : _loading(context),
          errorBuilder: (context, _, _) => _error(context),
        );
      },
    );
  }
}

/// Where a [SurveyPhotoImage] shows its photo from: a file in the cache, or a
/// signed link when the cache does not work on this phone.
class _PhotoSource {
  const _PhotoSource({this.file, this.url});

  final File? file;
  final String? url;
}
