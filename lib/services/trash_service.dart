import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

import 'auth_service.dart';
import 'draft_service.dart';
import 'survey_service.dart';
import 'upload_queue.dart';

/// Where a trashed survey came from, and so where Restore puts it back.
enum TrashKind { draft, queued, uploaded }

/// One survey in the Trash.
class TrashItem {
  const TrashItem({
    required this.kind,
    required this.surveyId,
    required this.deletedAt,
    required this.data,
    required this.folder,
  });

  final TrashKind kind;

  final String surveyId;

  final DateTime deletedAt;

  /// The draft (draft/queued) or the database row (uploaded).
  final Map<String, dynamic> data;

  final Directory folder;

  /// The days left until it is deleted for good.
  int get daysLeft {
    final left = TrashService.keepFor - DateTime.now().difference(deletedAt);
    return left.isNegative ? 0 : (left.inHours / 24).ceil();
  }

  /// The survey's points, photos and interviews, wherever they are stored.
  ({int points, int photos, int interviews}) get counts {
    Map? survey;
    switch (kind) {
      case TrashKind.draft:
        survey = data;
      case TrashKind.queued:
        final submission = data['submission'];
        survey = submission is Map ? submission : null;
      case TrashKind.uploaded:
        final surveyData = data['survey_data'];
        survey = surveyData is Map ? surveyData : null;
    }
    final points = survey?['points'];
    final interviews = survey?['interviews'] ?? survey?['citizens'];
    var photos = 0;
    if (points is List) {
      for (final p in points.whereType<Map>()) {
        if (p['photos'] is List) photos += (p['photos'] as List).length;
      }
    }
    return (
      points: points is List ? points.length : 0,
      photos: photos,
      interviews: interviews is List
          ? interviews.length
          : (survey?['citizen'] is Map ? 1 : 0),
    );
  }
}

/// Deleted surveys, kept on this phone for [keepFor] so a survey deleted by
/// mistake can be restored.
///
/// Each item is a folder `survey_trash/<kind>_<surveyId>/` with `trash.json`.
/// Drafts and queued surveys keep their whole draft folder (photos
/// included) under `draft/`. An uploaded survey keeps its database row in
/// `trash.json`; its photos stay in storage until the item is deleted for
/// good.
class TrashService {
  static const Duration keepFor = Duration(days: 30);

  /// Bumped whenever the trash changes (for counts on Home).
  static final ValueNotifier<int> changes = ValueNotifier(0);

  static Future<Directory> _root() async {
    final documents = await getApplicationDocumentsDirectory();
    return Directory('${documents.path}/survey_trash');
  }

  static Future<Directory> _folderFor(TrashKind kind, String surveyId) async {
    final safeId = surveyId.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return Directory('${(await _root()).path}/${kind.name}_$safeId');
  }

  static Future<void> _writeInfo(
    Directory folder,
    TrashKind kind,
    String userId,
    String surveyId, [
    Map<String, dynamic>? row,
  ]) async {
    await folder.create(recursive: true);
    await File('${folder.path}/trash.json').writeAsString(
      jsonEncode({
        'kind': kind.name,
        'user_id': userId,
        'survey_id': surveyId,
        'deleted_at': DateTime.now().toIso8601String(),
        'row': ?row,
      }),
      flush: true,
    );
  }

  /// Moves a draft or a queued survey (with its photos) to the trash.
  /// Returns false when there was nothing to move.
  static Future<bool> addLocal(String surveyId, {required bool queued}) async {
    final userId = AuthService.getCurrentUser()?.id;
    if (userId == null) return false;
    final kind = queued ? TrashKind.queued : TrashKind.draft;
    final folder = await _folderFor(kind, surveyId);
    if (await folder.exists()) await folder.delete(recursive: true);
    final moved = await DraftService.moveOut(
      surveyId,
      Directory('${folder.path}/draft'),
    );
    if (!moved) return false;
    await _writeInfo(folder, kind, userId, surveyId);
    changes.value++;
    return true;
  }

  /// Keeps an uploaded survey's row after it was deleted from the database.
  static Future<void> addUploaded(
    String userId,
    Map<String, dynamic> row,
  ) async {
    final surveyId = row['survey_id']?.toString() ?? '${row['id']}';
    final folder = await _folderFor(TrashKind.uploaded, surveyId);
    if (await folder.exists()) await folder.delete(recursive: true);
    await _writeInfo(folder, TrashKind.uploaded, userId, surveyId, row);
    changes.value++;
  }

  /// The signed-in user's trash, most recently deleted first. Items older
  /// than [keepFor] are deleted for good first.
  static Future<List<TrashItem>> list() async {
    final userId = AuthService.getCurrentUser()?.id;
    if (userId == null) return const [];
    final root = await _root();
    if (!await root.exists()) return const [];

    final items = <TrashItem>[];
    await for (final entity in root.list()) {
      if (entity is! Directory) continue;
      final item = await _read(entity);
      if (item == null || item.$1 != userId) continue;
      items.add(item.$2);
    }

    final expired = items
        .where((i) => DateTime.now().difference(i.deletedAt) > keepFor)
        .toList();
    for (final item in expired) {
      try {
        await deleteForever(item, notify: false);
        items.remove(item);
      } catch (_) {
        // Offline (uploaded photos): tried again next time.
      }
    }

    items.sort((a, b) => b.deletedAt.compareTo(a.deletedAt));
    return items;
  }

  static Future<(String, TrashItem)?> _read(Directory folder) async {
    try {
      final info = jsonDecode(
        await File('${folder.path}/trash.json').readAsString(),
      );
      if (info is! Map<String, dynamic>) return null;
      final kind = TrashKind.values.byName(info['kind'].toString());

      Map<String, dynamic> data;
      if (kind == TrashKind.uploaded) {
        data = Map<String, dynamic>.from(info['row'] as Map);
      } else {
        final draft = jsonDecode(
          await File('${folder.path}/draft/draft.json').readAsString(),
        );
        data = Map<String, dynamic>.from(draft as Map);
      }

      return (
        info['user_id'].toString(),
        TrashItem(
          kind: kind,
          surveyId: info['survey_id'].toString(),
          deletedAt:
              DateTime.tryParse(info['deleted_at'].toString()) ??
              DateTime.now(),
          data: data,
          folder: folder,
        ),
      );
    } catch (_) {
      return null; // damaged: skipped
    }
  }

  /// Puts the survey back where it was: Drafts, the Upload queue, or (for
  /// an uploaded survey) the database. Throws with a message on failure.
  static Future<void> restore(TrashItem item) async {
    switch (item.kind) {
      case TrashKind.draft:
      case TrashKind.queued:
        await DraftService.moveIn(
          item.surveyId,
          Directory('${item.folder.path}/draft'),
        );
        if (item.kind == TrashKind.queued) UploadQueue.changes.value++;
      case TrashKind.uploaded:
        await SurveyService.restoreSurvey(item.data);
    }
    await item.folder.delete(recursive: true);
    changes.value++;
  }

  /// Restores the item just trashed (the snackbar's Undo).
  static Future<void> undo(TrashKind kind, String surveyId) async {
    for (final item in await list()) {
      if (item.kind == kind && item.surveyId == surveyId) {
        return restore(item);
      }
    }
  }

  /// Deletes the survey and its photos for good.
  static Future<void> deleteForever(
    TrashItem item, {
    bool notify = true,
  }) async {
    if (item.kind == TrashKind.uploaded) {
      await SurveyService.deletePhotosOf(item.data);
    }
    await item.folder.delete(recursive: true);
    if (notify) changes.value++;
  }

  /// Deletes every item for good. Returns how many could not be deleted
  /// (uploaded photos need the internet).
  static Future<int> empty(List<TrashItem> items) async {
    var failed = 0;
    for (final item in items) {
      try {
        await deleteForever(item, notify: false);
      } catch (_) {
        failed++;
      }
    }
    changes.value++;
    return failed;
  }
}
