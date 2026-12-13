import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'photo_cache.dart';
import 'trash_service.dart';

class SurveyService {
  static final SupabaseClient _client = Supabase.instance.client;
  static const String photoBucket = 'survey-photos';

  /// Bumped when the signed-in user's surveys change in the database (a
  /// survey submitted or restored), so My surveys and Home reload.
  static final ValueNotifier<int> changes = ValueNotifier(0);

  // Full-resolution camera photos are several MB; ~2048 px at quality 85 is
  // about 0.5-1 MB and still sharp. Saves mobile data on submit.
  static const int _uploadMinSide = 2048;
  static const int _uploadQuality = 85;

  // Thumbnail for lists and the map: about 480 x 360 px, ~25 KB.
  static const int _thumbMinSide = 360;
  static const int _thumbQuality = 70;

  /// JPEG bytes to upload: a resized copy (orientation fixed, metadata such
  /// as embedded GPS stripped), or the original file if resizing fails.
  static Future<Uint8List> _compressForUpload(File photoFile) async {
    try {
      final compressed = await FlutterImageCompress.compressWithFile(
        photoFile.path,
        minWidth: _uploadMinSide,
        minHeight: _uploadMinSide,
        quality: _uploadQuality,
      );
      if (compressed != null && compressed.isNotEmpty) return compressed;
    } catch (_) {
      // Fall through to the original photo.
    }
    return photoFile.readAsBytes();
  }

  /// Writes the resized upload copy of [photoFile] to [outPath], so its exact
  /// size is known before uploading starts.
  static Future<File> prepareForUpload(File photoFile, String outPath) async {
    if (!await photoFile.exists()) {
      throw Exception('A captured photo could not be found on this device.');
    }
    return File(outPath).writeAsBytes(await _compressForUpload(photoFile));
  }

  /// Uploads a photo prepared by [prepareForUpload].
  static Future<String> uploadPhoto({
    required String surveyId,
    required int pointNumber,
    required File preparedFile,
    required int photoIndex,
    // "photo" for garbage photos, "landmark" for landmark photos.
    String kind = 'photo',
  }) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in to upload survey photos.');
    }

    final safeSurveyId = surveyId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    final path =
        '${user.id}/$safeSurveyId/point_$pointNumber/${kind}_$photoIndex.jpg';

    await _client.storage
        .from(photoBucket)
        .uploadBinary(
          path,
          await preparedFile.readAsBytes(),
          fileOptions: const FileOptions(
            upsert: true,
            contentType: 'image/jpeg',
          ),
        );
    await _uploadThumbnail(path, preparedFile);
    return path;
  }

  /// Uploads the small copy shown in lists and on the map (see [PhotoCache]).
  /// If this fails the survey still goes through: the full photo is shown
  /// until the weekly backup makes the thumbnail.
  static Future<void> _uploadThumbnail(String path, File preparedFile) async {
    try {
      final thumb = await FlutterImageCompress.compressWithFile(
        preparedFile.path,
        minWidth: _thumbMinSide,
        minHeight: _thumbMinSide,
        quality: _thumbQuality,
      );
      if (thumb == null || thumb.isEmpty) return;
      final thumbPath = PhotoCache.thumbPathOf(path);
      await _client.storage
          .from(photoBucket)
          .uploadBinary(
            thumbPath,
            thumb,
            fileOptions: const FileOptions(
              upsert: true,
              contentType: 'image/jpeg',
            ),
          );
      await PhotoCache.rememberThumbnail(thumbPath, thumb);
    } catch (_) {
      // Only the thumbnail is missing; see above.
    }
  }

  static Future<void> saveSurvey({
    required String surveyId,
    required DateTime startedAt,
    required DateTime endedAt,
    required Map<String, dynamic> surveyData,
  }) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in to save a survey.');
    }

    await _client.from('surveys').upsert({
      'user_id': user.id,
      'survey_id': surveyId,
      'status': 'completed',
      'started_at': startedAt.toUtc().toIso8601String(),
      'ended_at': endedAt.toUtc().toIso8601String(),
      'survey_data': surveyData,
    }, onConflict: 'user_id,survey_id');
    changes.value++;
  }

  static Future<List<Map<String, dynamic>>> getPreviousSurveys() async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in to view surveys.');
    }
    final rows = await _client
        .from('surveys')
        .select(
          'id, survey_id, status, started_at, ended_at, created_at, survey_data',
        )
        .eq('user_id', user.id)
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  /// Every surveyor's surveys for the map, newest first, for any signed-in
  /// user (also ones who have not submitted a survey yet).
  ///
  /// Uses the database function `map_surveys`; until it exists, falls back
  /// to the surveys table, which Supabase only fully opens to surveyors.
  static Future<List<Map<String, dynamic>>> getAllSurveys() async {
    if (_client.auth.currentUser == null) {
      throw Exception('You must be signed in to view surveys.');
    }
    try {
      final rows = await _client.rpc('map_surveys');
      return List<Map<String, dynamic>>.from(rows as List);
    } on PostgrestException catch (e) {
      // Function not created yet: PGRST202 (not found) / 42883.
      if (e.code != 'PGRST202' && e.code != '42883') rethrow;
    }
    final rows = await _client
        .from('surveys')
        .select(
          'id, user_id, survey_id, status, started_at, ended_at, created_at, '
          'survey_data',
        )
        .order('created_at', ascending: false);
    return List<Map<String, dynamic>>.from(rows);
  }

  /// Storage paths of every photo in a survey row from [getPreviousSurveys].
  static List<String> photoPathsOf(Map<String, dynamic> survey) {
    final data = survey['survey_data'];
    final points = data is Map ? data['points'] : null;

    return [
      if (points is List)
        for (final point in points.whereType<Map>())
          if (point['photos'] is List)
            for (final photo in (point['photos'] as List).whereType<Map>())
              if ((photo['storage_path']?.toString() ?? '').isNotEmpty)
                photo['storage_path'].toString(),
    ];
  }

  /// Moves an uploaded survey to the Trash: the row is deleted from the
  /// database, but kept on the phone and its photos stay in storage until
  /// the trash is emptied, so [restoreSurvey] can bring it back.
  static Future<void> trashSurvey(Map<String, dynamic> survey) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in to delete surveys.');
    }
    await deleteSurveyRow(survey);
    await TrashService.addUploaded(user.id, survey);
  }

  /// Uploads a survey from the Trash again (same survey id and data).
  static Future<void> restoreSurvey(Map<String, dynamic> survey) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in to restore surveys.');
    }
    await _client.from('surveys').upsert({
      'user_id': user.id,
      'survey_id': survey['survey_id'],
      'status': survey['status'] ?? 'completed',
      'started_at': survey['started_at'],
      'ended_at': survey['ended_at'],
      if (survey['created_at'] != null) 'created_at': survey['created_at'],
      'survey_data': survey['survey_data'],
    }, onConflict: 'user_id,survey_id');
    changes.value++;
  }

  /// Removes the photos of a survey whose row is already deleted. Throws
  /// when storage cannot be reached, so the trash can try again later.
  static Future<void> deletePhotosOf(Map<String, dynamic> survey) async {
    final paths = photoPathsOf(survey);
    if (paths.isEmpty) return;
    await _client.storage.from(photoBucket).remove([
      ...paths,
      ...paths.map(PhotoCache.thumbPathOf),
    ]);
  }

  /// Deletes only the database row of the signed-in user's survey.
  static Future<void> deleteSurveyRow(Map<String, dynamic> survey) async {
    final user = _client.auth.currentUser;
    if (user == null) {
      throw Exception('You must be signed in to delete surveys.');
    }
    final deleted = await _client
        .from('surveys')
        .delete()
        .eq('id', survey['id'])
        .eq('user_id', user.id)
        .select('id');
    if (deleted.isEmpty) {
      throw Exception(
        'This survey could not be deleted. Deleting surveys is not enabled '
        'in the database yet.',
      );
    }
  }

  /// Permanently deletes a survey and its photos (no Trash).
  static Future<void> deleteSurvey(Map<String, dynamic> survey) async {
    await deleteSurveyRow(survey);
    try {
      await deletePhotosOf(survey);
    } catch (_) {
      // The survey is already gone; leftover files are only wasted storage.
    }
  }
}
