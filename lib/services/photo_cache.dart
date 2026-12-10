import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'survey_service.dart';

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
    if (!_noThumb.contains(path)) {
      try {
        return await _download(_thumbs, thumb);
      } catch (_) {
        _noThumb.add(path);
      }
    }
    return _download(_full, path);
  });

  /// The full photo at [path].
  static Future<File> full(String path) => _once('f:$path', () async {
    final cached = await _full.getFileFromCache(path);
    if (cached != null) return cached.file;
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

  static Future<File> _once(String key, Future<File> Function() load) =>
      _loading[key] ??= load().whenComplete(() => _loading.remove(key));

  static Future<File> _download(CacheManager cache, String path) async {
    final url = await Supabase.instance.client.storage
        .from(SurveyService.photoBucket)
        .createSignedUrl(path, 600);
    final info = await cache.downloadFile(url, key: path);
    return info.file;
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
  late Future<File> _file = _load();

  Future<File> _load() => widget.full
      ? PhotoCache.full(widget.path)
      : PhotoCache.thumbnail(widget.path);

  @override
  void didUpdateWidget(SurveyPhotoImage old) {
    super.didUpdateWidget(old);
    if (old.path != widget.path || old.full != widget.full) _file = _load();
  }

  Widget _error(BuildContext context) =>
      widget.error?.call(context) ??
      const Center(child: Icon(Icons.broken_image_outlined));

  @override
  Widget build(BuildContext context) {
    // Thumbnails are decoded about the size they are shown (1.5x, so a wide
    // photo still fills a square), which keeps memory low when a full photo
    // stands in for a missing thumbnail.
    final width = widget.width;
    final decodeWidth = !widget.full && width != null
        ? (width * MediaQuery.devicePixelRatioOf(context) * 1.5).round()
        : null;

    return FutureBuilder<File>(
      future: _file,
      builder: (context, snapshot) {
        if (snapshot.hasError) return _error(context);
        if (!snapshot.hasData) {
          return widget.loading?.call(context) ??
              const Center(child: CircularProgressIndicator(strokeWidth: 2));
        }
        return Image.file(
          snapshot.data!,
          width: widget.width,
          height: widget.height,
          fit: widget.fit,
          cacheWidth: decodeWidth,
          errorBuilder: (context, _, _) => _error(context),
        );
      },
    );
  }
}
