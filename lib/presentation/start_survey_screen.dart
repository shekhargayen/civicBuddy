import 'dart:io';

import 'package:camera/camera.dart';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/draft_service.dart';
import '../services/landmark_tags.dart';
import '../services/location_service.dart';
import '../services/photo_tags.dart';
import '../services/survey_uploader.dart';
import '../services/trash_service.dart';
import '../services/upload_queue.dart';

import 'camera_screen.dart';
import 'landmark_sheet.dart';
import 'location_prompt.dart';
import 'photo_tag_sheet.dart';
import 'upload_progress_view.dart';
import 'widgets/ui_kit.dart';
import '../theme/app_theme.dart';

class StartSurveyScreen extends StatefulWidget {
  const StartSurveyScreen({super.key, this.draft});

  /// A saved draft (from [DraftService]) to continue, or null for a new
  /// survey.
  final Map<String, dynamic>? draft;

  @override
  State<StartSurveyScreen> createState() {
    return _StartSurveyScreenState();
  }
}

class CitizenInterviewResult {
  final String occupation;

  final String gender;

  final int age;

  final Map<int, String> answers;

  // Where the interview took place.
  final double latitude;

  final double longitude;

  final String area;

  final DateTime locationCapturedAt;

  // GPS accuracy in metres (null for interviews saved by older versions).
  final double? accuracy;

  const CitizenInterviewResult({
    required this.occupation,

    required this.gender,

    required this.age,

    required this.answers,

    required this.latitude,

    required this.longitude,

    required this.area,

    required this.locationCapturedAt,

    this.accuracy,
  });

  /// The same interview with a looked-up area name.
  CitizenInterviewResult withArea(String area) => CitizenInterviewResult(
    occupation: occupation,
    gender: gender,
    age: age,
    answers: answers,
    latitude: latitude,
    longitude: longitude,
    area: area,
    locationCapturedAt: locationCapturedAt,
    accuracy: accuracy,
  );

  // Draft (local) format; answers keys are question indexes.
  Map<String, dynamic> toDraftJson() => {
    'occupation': occupation,
    'gender': gender,
    'age': age,
    'answers': {
      for (final entry in answers.entries) '${entry.key}': entry.value,
    },
    'latitude': latitude,
    'longitude': longitude,
    'area': area,
    'location_captured_at': locationCapturedAt.toIso8601String(),
    'accuracy_m': accuracy,
  };

  factory CitizenInterviewResult.fromDraftJson(Map<String, dynamic> json) =>
      CitizenInterviewResult(
        occupation: json['occupation']?.toString() ?? '',
        gender: json['gender']?.toString() ?? '',
        age: (json['age'] as num?)?.toInt() ?? 0,
        answers: _answersFromJson(json['answers']),
        latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
        longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
        area: json['area']?.toString() ?? '',
        locationCapturedAt:
            DateTime.tryParse(json['location_captured_at']?.toString() ?? '') ??
            DateTime.now(),
        accuracy: (json['accuracy_m'] as num?)?.toDouble(),
      );
}

Map<int, String> _answersFromJson(Object? json) => {
  if (json is Map)
    for (final entry in json.entries)
      if (int.tryParse('${entry.key}') != null)
        int.parse('${entry.key}'): '${entry.value}',
};

class _SurveyPoint {
  _SurveyPoint({
    required this.number,

    required this.capturedAt,

    required this.latitude,

    required this.longitude,

    required this.area,

    this.accuracy,
  });

  int number;

  final DateTime capturedAt;

  final double latitude;

  final double longitude;

  // "Unknown Area" when recorded offline; Refresh looks it up again.
  String area;

  // GPS accuracy in metres (null for points saved by older versions).
  final double? accuracy;

  final List<XFile> photos = [];

  // Tags per photo, by the photo's file path (untagged photos have none).
  final Map<String, PhotoTags> photoTags = {};

  // Up to 3 photos of nearby landmarks, with name and type by file path.
  final List<XFile> landmarkPhotos = [];

  final Map<String, LandmarkTags> landmarkTags = {};

  int get taggedPhotoCount =>
      photos.where((p) => photoTags[p.path]?.isTagged ?? false).length;

  final Map<int, String> answers = {};

  // Draft (local) format.
  Map<String, dynamic> toDraftJson() => {
    'number': number,
    'captured_at': capturedAt.toIso8601String(),
    'latitude': latitude,
    'longitude': longitude,
    'area': area,
    'accuracy_m': accuracy,
    'photos': [for (final photo in photos) photo.path],
    'photo_tags': {
      for (final photo in photos)
        if (photoTags[photo.path]?.isTagged ?? false)
          photo.path: photoTags[photo.path]!.toJson(),
    },
    'landmark_photos': [for (final photo in landmarkPhotos) photo.path],
    'landmark_tags': {
      for (final photo in landmarkPhotos)
        if (landmarkTags[photo.path]?.isTagged ?? false)
          photo.path: landmarkTags[photo.path]!.toJson(),
    },
    'answers': {
      for (final entry in answers.entries) '${entry.key}': entry.value,
    },
  };

  /// Photos whose files no longer exist on the phone are dropped.
  factory _SurveyPoint.fromDraftJson(Map<String, dynamic> json) {
    final point = _SurveyPoint(
      number: (json['number'] as num?)?.toInt() ?? 1,
      capturedAt:
          DateTime.tryParse(json['captured_at']?.toString() ?? '') ??
          DateTime.now(),
      latitude: (json['latitude'] as num?)?.toDouble() ?? 0,
      longitude: (json['longitude'] as num?)?.toDouble() ?? 0,
      area: json['area']?.toString() ?? '',
      accuracy: (json['accuracy_m'] as num?)?.toDouble(),
    );

    final photos = json['photos'];
    if (photos is List) {
      for (final path in photos) {
        if (path is String && File(path).existsSync()) {
          point.photos.add(XFile(path));
        }
      }
    }

    final tags = json['photo_tags'];
    if (tags is Map) {
      for (final photo in point.photos) {
        if (tags[photo.path] != null) {
          point.photoTags[photo.path] = PhotoTags.fromJson(tags[photo.path]);
        }
      }
    }

    final landmarks = json['landmark_photos'];
    final landmarkTags = json['landmark_tags'];
    if (landmarks is List) {
      for (final path in landmarks) {
        if (path is String && File(path).existsSync()) {
          point.landmarkPhotos.add(XFile(path));
          if (landmarkTags is Map && landmarkTags[path] != null) {
            point.landmarkTags[path] = LandmarkTags.fromJson(
              landmarkTags[path],
            );
          }
        }
      }
    }

    point.answers.addAll(_answersFromJson(json['answers']));
    return point;
  }
}

class _StartSurveyScreenState extends State<StartSurveyScreen> {
  final LocationService _locationService = LocationService();

  static const int _maxPhotosPerPoint = 10;

  static const int _maxLandmarkPhotos = 3;

  final List<_SurveyPoint> _points = [];

  // Citizen interviews in the order they were taken.
  final List<CitizenInterviewResult> _interviews = [];

  // A resumed draft keeps its original ID and start time.
  late final DateTime _startedAt =
      DateTime.tryParse(widget.draft?['started_at']?.toString() ?? '') ??
      DateTime.now();

  late final String _surveyId =
      widget.draft?['survey_id']?.toString() ??
      'SUR-${_startedAt.microsecondsSinceEpoch}';

  @override
  void initState() {
    super.initState();

    final draft = widget.draft;
    if (draft == null) return;

    final points = draft['points'];
    if (points is List) {
      _points.addAll(
        points.whereType<Map>().map(
          (p) => _SurveyPoint.fromDraftJson(Map<String, dynamic>.from(p)),
        ),
      );
    }

    final interviews = draft['interviews'];
    if (interviews is List) {
      _interviews.addAll(
        interviews.whereType<Map>().map(
          (i) => CitizenInterviewResult.fromDraftJson(
            Map<String, dynamic>.from(i),
          ),
        ),
      );
    }
  }

  /// Saves the survey as a draft on the phone after every change, so it
  /// survives Back, closing the app or the app being killed. An empty
  /// survey removes its draft.
  Future<void> _saveDraft() async {
    if (_surveyEnded) return;

    final userId = AuthService.getCurrentUser()?.id;
    if (userId == null) return;

    try {
      if (_points.isEmpty && _interviews.isEmpty) {
        await DraftService.delete(_surveyId);
        return;
      }

      await DraftService.save(_surveyId, {
        'version': 1,
        'user_id': userId,
        'survey_id': _surveyId,
        'started_at': _startedAt.toIso8601String(),
        'updated_at': DateTime.now().toIso8601String(),
        'points': [for (final point in _points) point.toDraftJson()],
        'interviews': [
          for (final interview in _interviews) interview.toDraftJson(),
        ],
      });
    } catch (_) {
      // A failed draft save must never block the survey itself.
    }
  }

  bool _isAddingPoint = false;

  // Points / interviews whose area name is being looked up.
  final Set<Object> _refreshingArea = {};

  /// Looks up the area name again from the saved latitude/longitude, e.g.
  /// for a point or interview recorded offline. [apply] stores the result.
  Future<void> _refreshArea(
    Object item, {
    required double latitude,
    required double longitude,
    required void Function(String area) apply,
  }) async {
    if (_refreshingArea.contains(item)) return;
    setState(() => _refreshingArea.add(item));

    final area = await _locationService.getAreaName(
      latitude: latitude,
      longitude: longitude,
    );

    if (!mounted) return;
    final found = area != unknownArea;
    setState(() {
      _refreshingArea.remove(item);
      if (found) apply(area);
    });

    if (found) {
      await _saveDraft();
    } else {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Could not find the area name. Make sure mobile data or Wi-Fi '
            'is on, then try again in a moment.',
          ),
        ),
      );
    }
  }

  /// Refresh button (or spinner) for an area name.
  Widget _areaRefreshButton(Object item, String area, VoidCallback onPressed) {
    if (_refreshingArea.contains(item)) {
      return const Padding(
        padding: EdgeInsets.all(12),
        child: SizedBox(
          width: 20,
          height: 20,
          child: CircularProgressIndicator(strokeWidth: 2),
        ),
      );
    }
    final colors = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: 'Find area name',
      color: area == unknownArea ? colors.error : colors.primary,
      onPressed: onPressed,
      icon: const Icon(Icons.refresh),
    );
  }

  // Accuracy (metres) of the best GPS fix while adding a point.
  double? _locatingAccuracy;

  bool _isSavingSurvey = false;

  // Checking for internet before offering Submit / Save to queue.
  bool _checkingNetwork = false;

  // Submit progress (photo count, MB, Pause/Resume) while uploading.
  SurveyUploader? _uploader;

  // Photos already uploaded in this session, so a retry after a failed
  // submit skips them.
  final Map<String, String> _uploadedPhotoPaths = {};

  // Ended by saving to the upload queue instead of submitting.
  bool _queued = false;

  /// Points or interviews that would be lost by leaving the screen.
  bool get _hasUnsavedWork =>
      !_surveyEnded && (_points.isNotEmpty || _interviews.isNotEmpty);

  bool _surveyEnded = false;

  static const List<Map<String, dynamic>> _surveyorQuestions = [
    {
      'question':
          'Visual Cleanliness: Based on the captured photo, how would you rate the cleanliness of this specific spot? Are there visible garbage heaps or betel leaf (paan) stains? '
          '(দৃশ্যমান পরিচ্ছন্নতা: তোলা ছবির ভিত্তিতে এই নির্দিষ্ট জায়গাটির পরিচ্ছন্নতা আপনি কেমন মূল্যায়ন করবেন? এখানে কি আবর্জনার স্তূপ বা পানের পিকের দাগ দেখা যাচ্ছে?)',

      'options': ['Very Clean', 'Mildly Dirty', 'Very Dirty'],
    },

    {
      'question':
          'Type of Waste: What is the primary type of garbage dumped here? '
          '(বর্জ্যের ধরন: এখানে প্রধানত কোন ধরনের আবর্জনা ফেলা হয়েছে?)',

      'options': ['Plastic waste', 'Organic/Food', 'Clean'],
    },

    {
      'question':
          'Odor Intensity: How strong is the foul smell in this immediate area? '
          '(দুর্গন্ধের তীব্রতা: এই জায়গার আশেপাশে দুর্গন্ধ কতটা তীব্র?)',

      'options': ['Mild', 'Unbearable', 'No Smell'],
    },

    {
      'question':
          'Road Blockage: Is the dumped garbage spilling over onto the main road or walking path? '
          '(রাস্তা অবরোধ: ফেলে রাখা আবর্জনা কি মূল রাস্তা বা হাঁটার পথে ছড়িয়ে পড়ছে?)',

      'options': ['Yes', 'No'],
    },

    {
      'question':
          'Dustbin Status: Is there a designated public dustbin available, and what is its condition? '
          '(ডাস্টবিনের অবস্থা: এখানে কি নির্দিষ্ট সরকারি ডাস্টবিন আছে, এবং সেটির অবস্থা কেমন?)',

      'options': [
        'Not Available',

        'Available & Clean',

        'Available but Overflowing/Broken',
      ],
    },
  ];

  static const List<Map<String, dynamic>> _citizenQuestions = [
    {
      'question':
          'Dirtiness Frequency: How often does this spot get noticeably dirty with garbage? '
          '(নোংরা হওয়ার হার: এই জায়গাটি কত ঘন ঘন আবর্জনায় স্পষ্টভাবে নোংরা হয়ে যায়?)',

      'options': ['Daily', 'Several times a week', 'Weekly', 'Rarely'],
    },

    {
      'question':
          'Sweeper Regularity: Do the municipal sweepers come to collect the garbage regularly? '
          '(সাফাইকর্মীদের নিয়মিততা: পৌরসভার সাফাইকর্মীরা কি নিয়মিত আবর্জনা সংগ্রহ করতে আসেন?)',

      'options': ['Yes', 'No'],
    },

    {
      'question':
          'Source of Garbage: In your observation, where does most of this garbage come from? '
          '(আবর্জনার উৎস: আপনার পর্যবেক্ষণে, এই আবর্জনার বেশিরভাগ কোথা থেকে আসে?)',

      'options': ['Households', 'Local Market', 'Shops', 'Outsiders'],
    },

    {
      'question':
          'Complaint Resolution: If residents report an open garbage dump to the local authorities, do they take action to clear it? '
          '(অভিযোগের সমাধান: বাসিন্দারা খোলা আবর্জনার স্তূপের কথা স্থানীয় কর্তৃপক্ষকে জানালে, তারা কি তা পরিষ্কার করার ব্যবস্থা নেয়?)',

      'options': ['Always', 'Sometimes', 'Never', 'Unaware'],
    },

    {
      'question':
          'CCTV Intervention: Do you think installing CCTV cameras would stop people from littering in this spot? '
          '(সিসিটিভি নজরদারি: আপনার কি মনে হয় সিসিটিভি ক্যামেরা বসালে মানুষ এই জায়গায় আবর্জনা ফেলা বন্ধ করবে?)',

      'options': ['Yes', 'No'],
    },

    {
      'question':
          "Municipal Rating: How would you rate the local municipality's overall efficiency in handling public hygiene? "
          '(পৌরসভার মূল্যায়ন: জনস্বাস্থ্য ও পরিচ্ছন্নতা রক্ষায় স্থানীয় পৌরসভার সামগ্রিক দক্ষতাকে আপনি কেমন মূল্যায়ন করবেন?)',

      'options': ['Good', 'Average', 'Poor'],
    },

    {
      'question':
          'Community Participation: Would you be willing to actively participate in a community cleanliness drive for your neighborhood? '
          '(সামাজিক অংশগ্রহণ: আপনি কি আপনার এলাকার পরিচ্ছন্নতা অভিযানে সক্রিয়ভাবে অংশ নিতে ইচ্ছুক?)',

      'options': ['Yes', 'No'],
    },
  ];

  String _formatDateTime(DateTime dateTime) {
    final d = dateTime.toLocal();

    String two(int n) => n.toString().padLeft(2, '0');

    return '${d.year}-${two(d.month)}-${two(d.day)} '
        '${two(d.hour)}:${two(d.minute)}:${two(d.second)}';
  }

  Future<void> _addPoint() async {
    if (_isAddingPoint || _surveyEnded) return;

    setState(() {
      _isAddingPoint = true;
      _locatingAccuracy = null;
    });

    try {
      // Asks to turn on GPS / allow location instead of failing.
      if (!await ensureLocationReady(context)) return;

      final position = await _locationService.getCurrentLocation(
        onAccuracy: (meters) {
          if (mounted) setState(() => _locatingAccuracy = meters);
        },
      );

      final area = await _locationService.getAreaName(
        latitude: position.latitude,

        longitude: position.longitude,
      );

      if (!mounted) return;

      setState(() {
        _points.add(
          _SurveyPoint(
            number: _points.length + 1,

            capturedAt: DateTime.now(),

            latitude: position.latitude,

            longitude: position.longitude,

            area: area,

            accuracy: position.accuracy,
          ),
        );
      });

      await _saveDraft();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
        );
      }
    } finally {
      if (mounted) setState(() => _isAddingPoint = false);
    }
  }

  Future<void> _addPhoto(_SurveyPoint point) async {
    if (_surveyEnded) return;

    if (point.photos.length >= _maxPhotosPerPoint) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Maximum $_maxPhotosPerPoint photos allowed per point.',
          ),
        ),
      );

      return;
    }

    final image = await Navigator.push<XFile>(
      context,
      MaterialPageRoute(
        builder: (_) => CameraScreen(
          label:
              'Point ${point.number} · photo '
              '${point.photos.length + 1}/$_maxPhotosPerPoint',
        ),
      ),
    );

    if (!mounted || image == null) return;

    // Keep the photo with the draft: the camera's cache file can be cleared.
    var photo = image;
    try {
      photo = XFile(await DraftService.storePhoto(_surveyId, image.path));
    } catch (_) {
      // Fall back to the camera's file; the photo is still usable now.
    }

    if (!mounted) return;

    setState(() => point.photos.add(photo));
    await _saveDraft();

    // Tag it right away while on the spot (Skip leaves it untagged).
    if (mounted) await _editPhotoTags(point, point.photos.length - 1);
  }

  /// Opens the tag sheet for one photo of a point; read-only once the
  /// survey is submitted or queued.
  Future<void> _editPhotoTags(_SurveyPoint point, int index) async {
    if (index < 0 || index >= point.photos.length) return;
    final path = point.photos[index].path;

    final tags = await showPhotoTagSheet(
      context,
      photoPath: path,
      initial: point.photoTags[path] ?? PhotoTags(),
      title: 'Point ${point.number} · photo ${index + 1}',
      readOnly: _surveyEnded,
    );

    if (tags == null || !mounted || _surveyEnded) return;
    setState(() => point.photoTags[path] = tags);
    await _saveDraft();
  }

  /// Removes one photo from a point (after confirming) and deletes its file.
  Future<void> _removePhoto(_SurveyPoint point, int index) async {
    if (_surveyEnded || index >= point.photos.length) return;

    final photo = point.photos[index];

    final confirmed = await showDialog<bool>(
      context: context,

      builder: (ctx) => AlertDialog(
        title: Text('Remove photo ${index + 1}?'),

        content: Column(
          mainAxisSize: MainAxisSize.min,

          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),

              child: Image.file(
                File(photo.path),

                height: 180,

                cacheHeight: 540,

                fit: BoxFit.contain,
              ),
            ),

            const SizedBox(height: 12),

            Text('This photo will be removed from Point ${point.number}.'),
          ],
        ),

        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),

            child: const Text('Cancel'),
          ),

          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,

              foregroundColor: Theme.of(ctx).colorScheme.onError,
            ),

            onPressed: () => Navigator.pop(ctx, true),

            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      point.photos.remove(photo);
      point.photoTags.remove(photo.path);
    });

    await DraftService.deletePhoto(photo.path);
    await _saveDraft();
  }

  /// "Landmark" section of a point card: up to 3 photos of nearby
  /// landmarks, each with a name and type. Tap one to edit it.
  Widget _landmarkSection(_SurveyPoint point, ColorScheme colors) {
    final count = point.landmarkPhotos.length;
    return Padding(
      padding: const EdgeInsets.only(top: 14, right: 8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.place_outlined, size: 18, color: colors.primary),
              const SizedBox(width: 6),
              Text(
                'Landmarks $count/$_maxLandmarkPhotos',
                style: const TextStyle(fontWeight: FontWeight.w700),
              ),
              Text(
                '  ·  optional',
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
          if (count == 0 && _surveyEnded)
            Padding(
              padding: const EdgeInsets.only(top: 4),
              child: Text(
                'No landmark photos.',
                style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
              ),
            ),
          const SizedBox(height: 8),
          if (!_surveyEnded && count < _maxLandmarkPhotos)
            Pressable(
              onTap: () => _addLandmarkPhoto(point),
              borderRadius: 14,
              child: Ink(
                padding: const EdgeInsets.symmetric(
                  horizontal: 12,
                  vertical: 10,
                ),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: colors.outlineVariant, width: 1.4),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.add_a_photo_outlined,
                      color: colors.primary,
                      size: 20,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        count == 0
                            ? 'Add landmark: photograph a nearby place (bus stop, shop, …)'
                            : 'Add another landmark',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 13,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          for (final (i, photo) in point.landmarkPhotos.indexed)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Pressable(
                onTap: () => _editLandmark(point, i),
                borderRadius: 14,
                child: Ink(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: colors.surfaceContainer,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(10),
                        child: Image.file(
                          File(photo.path),
                          width: 52,
                          height: 52,
                          cacheWidth: 156,
                          fit: BoxFit.cover,
                          errorBuilder: (_, _, _) => const SizedBox(
                            width: 52,
                            height: 52,
                            child: Icon(Icons.broken_image_outlined),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          (point.landmarkTags[photo.path]?.isTagged ?? false)
                              ? point.landmarkTags[photo.path]!.summary
                              : 'Landmark ${i + 1}: tap to add name and type',
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style:
                              (point.landmarkTags[photo.path]?.isTagged ??
                                  false)
                              ? const TextStyle(fontWeight: FontWeight.w600)
                              : TextStyle(color: colors.onSurfaceVariant),
                        ),
                      ),
                      if (!_surveyEnded)
                        IconButton(
                          tooltip: 'Remove landmark photo',
                          onPressed: () => _removeLandmarkPhoto(point, i),
                          icon: const Icon(Icons.delete_outline_rounded),
                        ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Future<void> _addLandmarkPhoto(_SurveyPoint point) async {
    if (_surveyEnded || point.landmarkPhotos.length >= _maxLandmarkPhotos) {
      return;
    }

    final image = await Navigator.push<XFile>(
      context,
      MaterialPageRoute(
        builder: (_) => CameraScreen(
          label:
              'Point ${point.number} · landmark '
              '${point.landmarkPhotos.length + 1}/$_maxLandmarkPhotos',
        ),
      ),
    );
    if (!mounted || image == null) return;

    var photo = image;
    try {
      photo = XFile(await DraftService.storePhoto(_surveyId, image.path));
    } catch (_) {
      // Fall back to the camera's file; the photo is still usable now.
    }
    if (!mounted) return;

    setState(() => point.landmarkPhotos.add(photo));
    await _saveDraft();

    // Name and type it right away (Skip leaves it untagged).
    if (mounted) await _editLandmark(point, point.landmarkPhotos.length - 1);
  }

  Future<void> _editLandmark(_SurveyPoint point, int index) async {
    if (index < 0 || index >= point.landmarkPhotos.length) return;
    final path = point.landmarkPhotos[index].path;

    final tags = await showLandmarkSheet(
      context,
      photoPath: path,
      initial: point.landmarkTags[path] ?? LandmarkTags(),
      title: 'Point ${point.number} · landmark ${index + 1}',
      readOnly: _surveyEnded,
    );

    if (tags == null || !mounted || _surveyEnded) return;
    setState(() => point.landmarkTags[path] = tags);
    await _saveDraft();
  }

  Future<void> _removeLandmarkPhoto(_SurveyPoint point, int index) async {
    if (_surveyEnded || index >= point.landmarkPhotos.length) return;
    final photo = point.landmarkPhotos[index];

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Remove landmark photo?'),
        content: Text(
          'Landmark ${index + 1} of Point ${point.number} and its name and '
          'type will be removed.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Remove'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    setState(() {
      point.landmarkPhotos.remove(photo);
      point.landmarkTags.remove(photo.path);
    });
    await DraftService.deletePhoto(photo.path);
    await _saveDraft();
  }

  Future<void> _removePoint(_SurveyPoint point) async {
    if (_surveyEnded) return;

    final confirmed = await showDialog<bool>(
      context: context,

      builder: (ctx) => AlertDialog(
        title: Text('Remove Point ${point.number}?'),

        content: const Text(
          'This removes the point from the current survey session.',
        ),

        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),

            child: const Text('Cancel'),
          ),

          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),

            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() {
      _points.remove(point);

      for (var i = 0; i < _points.length; i++) {
        _points[i].number = i + 1;
      }
    });

    for (final photo in [...point.photos, ...point.landmarkPhotos]) {
      await DraftService.deletePhoto(photo.path);
    }
    await _saveDraft();
  }

  Future<void> _showSurveyorQuestionnaire(_SurveyPoint point) async {
    final result = await Navigator.push<Map<int, String>>(
      context,

      MaterialPageRoute(
        builder: (_) => _QuestionnaireScreen(
          title: 'Point ${point.number} Questionnaire',

          subtitle: 'Surveyor observations',

          questions: _surveyorQuestions,

          initialAnswers: point.answers,
        ),
      ),
    );

    if (!mounted || result == null) return;

    setState(() {
      point.answers
        ..clear()
        ..addAll(result);
    });

    await _saveDraft();
  }

  /// Adds a new interview, or edits the one at [index].
  Future<void> _showCitizenInterview({int? index}) async {
    if (_surveyEnded) return;

    final existing = index == null ? null : _interviews[index];
    final number = (index ?? _interviews.length) + 1;

    final result = await Navigator.push<CitizenInterviewResult>(
      context,

      MaterialPageRoute(
        builder: (_) => _QuestionnaireScreen(
          title: 'Citizen Interview $number',

          subtitle: 'Citizen details and interview questions',

          questions: _citizenQuestions,

          initialAnswers: existing?.answers ?? const <int, String>{},

          showDemographics: true,

          initialOccupation: existing?.occupation ?? '',

          initialGender: existing?.gender ?? '',

          initialAge: existing?.age,

          initialInterview: existing,
        ),
      ),
    );

    if (!mounted || result == null) return;

    setState(() {
      if (index == null) {
        _interviews.add(result);
      } else {
        _interviews[index] = result;
      }
    });

    await _saveDraft();
  }

  Future<void> _removeInterview(int index) async {
    if (_surveyEnded) return;

    final confirmed = await showDialog<bool>(
      context: context,

      builder: (ctx) => AlertDialog(
        title: Text('Remove Interview ${index + 1}?'),

        content: const Text(
          'This removes the interview from the current survey session.',
        ),

        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),

            child: const Text('Cancel'),
          ),

          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),

            child: const Text('Remove'),
          ),
        ],
      ),
    );

    if (confirmed != true || !mounted) return;

    setState(() => _interviews.removeAt(index));

    await _saveDraft();
  }

  Future<void> _endSurvey() async {
    if (_surveyEnded) return;

    if (_points.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Add at least one survey point first.')),
      );

      return;
    }

    final incomplete = _points
        .where((p) => p.answers.length != _surveyorQuestions.length)
        .toList();

    if (incomplete.isNotEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Complete the surveyor questionnaire for Point ${incomplete.first.number}.',
          ),
        ),
      );

      return;
    }

    // Each saved interview is complete (the questionnaire enforces it); at
    // least one is required.
    if (_interviews.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Add at least one citizen interview before ending.'),
        ),
      );

      await _showCitizenInterview();

      if (!mounted) return;

      if (_interviews.isEmpty) return;
    }

    // Tags are optional, but remind about untagged photos once.
    final photos = _points.fold<int>(0, (sum, p) => sum + p.photos.length);
    final untagged =
        photos - _points.fold<int>(0, (sum, p) => sum + p.taggedPhotoCount);
    if (untagged > 0) {
      final submit = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          icon: const Icon(Icons.sell_outlined),
          title: const Text('Some photos have no tags'),
          content: Text(
            '$untagged of $photos photo(s) are not tagged yet. Tap a photo '
            'in a point to add garbage type, cleanliness and landmark.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Tag photos'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(ctx, true),
              child: const Text('Continue'),
            ),
          ],
        ),
      );
      if (submit != true || !mounted) return;
    }

    setState(() => _checkingNetwork = true);
    final network = await UploadQueue.checkNetwork();
    if (!mounted) return;
    setState(() => _checkingNetwork = false);

    // No internet: keep the finished survey in the upload queue.
    if (network == NetworkStatus.offline) {
      if (await _saveToQueue() && mounted) {
        await showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            icon: const Icon(Icons.cloud_off_outlined),
            title: const Text('No internet connection'),
            content: const Text(
              'The survey is saved in the Upload queue on this phone. '
              'Upload it from Upload queue on the home screen when you are '
              'online.',
            ),
            actions: [
              FilledButton(
                onPressed: () => Navigator.pop(ctx),
                child: const Text('OK'),
              ),
            ],
          ),
        );
      }
      return;
    }

    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Submit survey?'),
        content: Text(
          '${_points.length} point(s), '
          '${_points.fold<int>(0, (sum, p) => sum + p.photos.length)} '
          'photo(s) and ${_interviews.length} citizen interview(s).\n\n'
          'You are on ${network == NetworkStatus.wifi ? 'Wi-Fi' : 'mobile data'}. '
          'Submit now on this network, or save it to the Upload queue and '
          'upload it later?',
        ),
        actionsOverflowButtonSpacing: 4,
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Continue editing'),
          ),
          OutlinedButton.icon(
            onPressed: () => Navigator.pop(ctx, 'queue'),
            icon: const Icon(Icons.schedule_send_outlined),
            label: const Text('Save to queue'),
          ),
          FilledButton.icon(
            onPressed: () => Navigator.pop(ctx, 'submit'),
            icon: const Icon(Icons.cloud_upload_outlined),
            label: const Text('Submit now'),
          ),
        ],
      ),
    );

    if (!mounted) return;
    if (choice == 'queue') {
      await _saveToQueue();
    } else if (choice == 'submit') {
      await _submitNow();
    }
  }

  /// The finished survey in the format [SurveyUploader] uploads and the
  /// upload queue stores.
  Map<String, dynamic> _buildSubmission() => {
    'survey_id': _surveyId,
    'started_at': _startedAt.toIso8601String(),
    'ended_at': DateTime.now().toIso8601String(),
    'points': [
      for (final point in _points)
        {
          'point_number': point.number,
          'latitude': point.latitude,
          'longitude': point.longitude,
          'area': point.area,
          'captured_at': point.capturedAt.toUtc().toIso8601String(),
          'accuracy_m': point.accuracy,
          'photo_paths': [for (final photo in point.photos) photo.path],
          'landmark_photo_paths': [
            for (final photo in point.landmarkPhotos) photo.path,
          ],
          // Same order as landmark_photo_paths; null if not named/typed.
          'landmark_tags': [
            for (final photo in point.landmarkPhotos)
              (point.landmarkTags[photo.path]?.isTagged ?? false)
                  ? point.landmarkTags[photo.path]!.toJson()
                  : null,
          ],
          // Same order as photo_paths; null for an untagged photo.
          'photo_tags': [
            for (final photo in point.photos)
              (point.photoTags[photo.path]?.isTagged ?? false)
                  ? point.photoTags[photo.path]!.toJson()
                  : null,
          ],
          'surveyor_answers': {
            for (var i = 0; i < _surveyorQuestions.length; i++)
              _surveyorQuestions[i]['question'] as String: point.answers[i],
          },
        },
    ],
    'citizens': [
      for (var n = 0; n < _interviews.length; n++)
        {
          'interview_number': n + 1,
          'occupation': _interviews[n].occupation,
          'gender': _interviews[n].gender,
          'age': _interviews[n].age,
          'latitude': _interviews[n].latitude,
          'longitude': _interviews[n].longitude,
          'area': _interviews[n].area,
          'location_captured_at': _interviews[n].locationCapturedAt
              .toUtc()
              .toIso8601String(),
          'accuracy_m': _interviews[n].accuracy,
          'answers': {
            for (var i = 0; i < _citizenQuestions.length; i++)
              _citizenQuestions[i]['question'] as String:
                  _interviews[n].answers[i],
          },
        },
    ],
  };

  /// Ends the survey by putting it in the upload queue. Returns whether it
  /// was saved.
  Future<bool> _saveToQueue() async {
    try {
      await UploadQueue.add(_buildSubmission());
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not save to the upload queue: $e')),
        );
      }
      return false;
    }

    if (!mounted) return true;
    setState(() {
      _surveyEnded = true;
      _queued = true;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Saved to the Upload queue. Upload it from there when you are '
          'ready.',
        ),
      ),
    );
    return true;
  }

  Future<void> _submitNow() async {
    final uploader = SurveyUploader(
      _buildSubmission(),
      alreadyUploaded: _uploadedPhotoPaths,
    );

    setState(() {
      _isSavingSurvey = true;
      _uploader = uploader;
    });

    try {
      await uploader.run();

      if (!mounted) return;
      setState(() => _surveyEnded = true);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Survey submitted successfully to Supabase.'),
        ),
      );
    } catch (e) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            'Survey submission failed: ${e.toString().replaceFirst('Exception: ', '')}',
          ),
          duration: const Duration(seconds: 8),
          action: SnackBarAction(
            label: 'Save to queue',
            onPressed: _saveToQueue,
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSavingSurvey = false;
          _uploader = null;
        });
      }
    }
  }

  /// Back with unsaved work: keep the survey in Drafts, delete it, or stay.
  Future<void> _confirmLeave() async {
    final choice = await showDialog<String>(
      context: context,
      builder: (ctx) {
        final colors = Theme.of(ctx).colorScheme;
        return AlertDialog(
          icon: Icon(Icons.edit_note, size: 36, color: colors.primary),
          title: const Text('Leave this survey?'),
          content: Text(
            '${_points.length} point(s) and ${_interviews.length} '
            'interview(s) recorded.\n\n'
            'Save it to Drafts to continue later, or cancel the survey to '
            'delete it and its photos from this phone.',
          ),
          actionsOverflowButtonSpacing: 4,
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Keep editing'),
            ),
            TextButton(
              style: TextButton.styleFrom(foregroundColor: colors.error),
              onPressed: () => Navigator.pop(ctx, 'cancel'),
              child: const Text('Cancel survey'),
            ),
            FilledButton.icon(
              onPressed: () => Navigator.pop(ctx, 'draft'),
              icon: const Icon(Icons.save_outlined),
              label: const Text('Save to Drafts'),
            ),
          ],
        );
      },
    );

    if (!mounted || choice == null) return;

    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);

    if (choice == 'draft') {
      await _saveDraft();
      messenger.showSnackBar(
        const SnackBar(
          content: Text('Survey saved to Drafts. Open Drafts to continue it.'),
        ),
      );
    } else {
      // Stop further draft saves, then move the draft and its photos to
      // the Trash (restorable from Home).
      _surveyEnded = true;
      final trashed = await TrashService.addLocal(_surveyId, queued: false);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            trashed
                ? 'Survey cancelled and moved to Trash.'
                : 'Survey cancelled.',
          ),
        ),
      );
    }

    // Navigator.pop leaves even though PopScope blocks the Back gesture.
    navigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return PopScope(
      // Back asks first when there is unsaved work; blocked while uploading.
      canPop: !_isSavingSurvey && !_hasUnsavedWork,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;

        if (_isSavingSurvey) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Please wait until the survey finishes uploading.'),
            ),
          );
          return;
        }

        _confirmLeave();
      },
      child: _buildSurvey(context, colors),
    );
  }

  // ------------------------------------------------------------
  // Layout: three steps (Points → Interviews → Review)
  // ------------------------------------------------------------

  // 0 = Points, 1 = Interviews, 2 = Review.
  int _step = 0;

  // Direction of the last step change, for the slide animation.
  bool _forward = true;

  void _goToStep(int step) {
    if (step == _step) return;
    setState(() {
      _forward = step > _step;
      _step = step;
    });
  }

  int get _photoTotal =>
      _points.fold<int>(0, (sum, p) => sum + p.photos.length);

  int get _untaggedTotal =>
      _photoTotal - _points.fold<int>(0, (sum, p) => sum + p.taggedPhotoCount);

  Widget _buildSurvey(BuildContext context, ColorScheme colors) {
    final short = _surveyId.length > 10
        ? '…${_surveyId.substring(_surveyId.length - 6)}'
        : _surveyId;

    return Scaffold(
      appBar: AppBar(
        leading: IconButton(
          tooltip: 'Close',
          icon: const Icon(Icons.close_rounded),
          // Goes through PopScope, so unsaved work asks first.
          onPressed: () => Navigator.maybePop(context),
        ),
        titleSpacing: 0,
        title: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(widget.draft == null ? 'New survey' : 'Survey'),
            Text(
              '$short · started ${friendlyDate(_startedAt)}',
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: colors.onSurfaceVariant,
              ),
            ),
          ],
        ),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(62),
          child: ResponsiveCenter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
              child: _StepBar(
                step: _step,
                labels: [
                  'Points · ${_points.length}',
                  'Interviews · ${_interviews.length}',
                  'Review',
                ],
                done: [
                  _points.isNotEmpty &&
                      _points.every(
                        (p) => p.answers.length == _surveyorQuestions.length,
                      ),
                  _interviews.isNotEmpty,
                  _surveyEnded,
                ],
                onTap: _goToStep,
              ),
            ),
          ),
        ),
      ),

      body: AnimatedSwitcher(
        duration: AppTheme.medium,
        switchInCurve: AppTheme.curve,
        switchOutCurve: Curves.easeIn,
        transitionBuilder: (child, animation) {
          final incoming = child.key == ValueKey('step-$_step');
          final dx = (incoming == _forward) ? 0.06 : -0.06;
          return FadeTransition(
            opacity: animation,
            child: SlideTransition(
              position: Tween<Offset>(
                begin: Offset(dx, 0),
                end: Offset.zero,
              ).animate(animation),
              child: child,
            ),
          );
        },
        child: KeyedSubtree(
          key: ValueKey('step-$_step'),
          child: switch (_step) {
            0 => _pointsStep(colors),
            1 => _interviewsStep(colors),
            _ => _reviewStep(colors),
          },
        ),
      ),

      floatingActionButton: _surveyEnded || _step == 2
          ? null
          : _step == 0
          ? FloatingActionButton.extended(
              key: const ValueKey('fab-point'),
              heroTag: null,
              onPressed: _isAddingPoint ? null : _addPoint,
              icon: _isAddingPoint
                  ? SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: colors.onPrimary,
                      ),
                    )
                  : const Icon(Icons.add_location_alt_rounded),
              label: Text(
                !_isAddingPoint
                    ? 'Add point'
                    : _locatingAccuracy == null
                    ? 'Locating…'
                    : 'GPS ±${_locatingAccuracy!.round()} m…',
              ),
            )
          : FloatingActionButton.extended(
              key: const ValueKey('fab-interview'),
              heroTag: null,
              onPressed: () => _showCitizenInterview(),
              icon: const Icon(Icons.person_add_alt_1_rounded),
              label: const Text('Add interview'),
            ),

      bottomNavigationBar: _bottomBar(colors),
    );
  }

  Widget _bottomBar(ColorScheme colors) {
    if (_step < 2) {
      return BottomActionBar(
        children: [
          ResponsiveCenter(
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: () => _goToStep(_step + 1),
                icon: const Icon(Icons.arrow_forward_rounded),
                label: Text(_step == 0 ? 'Next: Interviews' : 'Next: Review'),
              ),
            ),
          ),
        ],
      );
    }

    return BottomActionBar(
      children: [
        ResponsiveCenter(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              // Upload progress while submitting.
              AnimatedSize(
                duration: AppTheme.medium,
                curve: AppTheme.curve,
                child: _uploader == null
                    ? const SizedBox(width: double.infinity)
                    : Padding(
                        padding: const EdgeInsets.only(bottom: 12),
                        child: UploadProgressView(uploader: _uploader!),
                      ),
              ),
              SizedBox(
                width: double.infinity,
                child: FilledButton.icon(
                  onPressed:
                      (_surveyEnded || _isSavingSurvey || _checkingNetwork)
                      ? null
                      : _endSurvey,
                  icon: Icon(
                    _queued
                        ? Icons.schedule_send_outlined
                        : _surveyEnded
                        ? Icons.check_circle_rounded
                        : Icons.task_alt_rounded,
                  ),
                  label: Text(
                    _queued
                        ? 'Saved to Upload Queue'
                        : _surveyEnded
                        ? 'Survey Completed'
                        : _checkingNetwork
                        ? 'Checking connection…'
                        : _isSavingSurvey
                        ? 'Submitting…'
                        : 'Complete & End Survey',
                  ),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- points

  Widget _pointsStep(ColorScheme colors) {
    final cards = [
      for (final point in _points.reversed) _pointCard(point, colors),
    ];
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: responsivePadding(context, bottom: 110),
      children: [
        _SurveyIdCard(id: _surveyId, started: _formatDateTime(_startedAt)),
        const SizedBox(height: 14),
        Text(
          'Each point records GPS, time, up to $_maxPhotosPerPoint photos and '
          'a ${_surveyorQuestions.length}-question surveyor questionnaire. '
          'Saved as a draft automatically.',
          style: TextStyle(color: colors.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: 14),
        if (_points.isEmpty)
          _EmptyStep(
            icon: Icons.add_location_alt_outlined,
            title: 'No points yet',
            text: 'Tap Add point to record your current GPS location.',
          ),
        // Newest point first, so a just-added point appears at the top.
        for (final (i, card) in cards.indexed)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FadeSlideIn(
              key: ObjectKey(_points.reversed.elementAt(i)),
              child: card,
            ),
          ),
      ],
    );
  }

  static String _areaText(String area) =>
      area.trim().isEmpty ? unknownArea : area.trim();

  static Color _areaColor(String area, ColorScheme colors) =>
      _areaText(area) == unknownArea ? colors.error : colors.onSurfaceVariant;

  Widget _pointCard(_SurveyPoint point, ColorScheme colors) {
    final answered = point.answers.length;
    final total = _surveyorQuestions.length;
    final complete = answered == total;
    final cleanliness = point.answers[0];

    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 8, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header: number, area, cleanliness, delete
            Row(
              children: [
                Container(
                  width: 42,
                  height: 42,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(14),
                  ),
                  child: Text(
                    '${point.number}',
                    style: TextStyle(
                      color: colors.onPrimary,
                      fontWeight: FontWeight.w800,
                      fontSize: 17,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Point ${point.number}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            size: 15,
                            color: _areaColor(point.area, colors),
                          ),
                          const SizedBox(width: 3),
                          Flexible(
                            child: Text(
                              'Area: ${_areaText(point.area)}',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                                color: _areaColor(point.area, colors),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                if (cleanliness != null)
                  StatusPill(
                    cleanliness,
                    color: AppTheme.cleanliness(cleanliness),
                  ),
                if (!_surveyEnded) ...[
                  _areaRefreshButton(
                    point,
                    point.area,
                    () => _refreshArea(
                      point,
                      latitude: point.latitude,
                      longitude: point.longitude,
                      apply: (area) => point.area = area,
                    ),
                  ),
                  IconButton(
                    tooltip: 'Remove point',
                    onPressed: () => _removePoint(point),
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ] else
                  const SizedBox(width: 8),
              ],
            ),

            // GPS details
            Padding(
              padding: const EdgeInsets.only(top: 10, right: 8),
              child: Wrap(
                spacing: 6,
                runSpacing: 6,
                children: [
                  StatusPill(
                    '${point.latitude.toStringAsFixed(6)}, '
                    '${point.longitude.toStringAsFixed(6)}',
                    color: colors.onSurfaceVariant,
                    icon: Icons.my_location_rounded,
                  ),
                  if (point.accuracy != null)
                    StatusPill(
                      '±${point.accuracy!.round()} m',
                      color: point.accuracy! <= 20
                          ? AppTheme.clean
                          : AppTheme.mild,
                      icon: Icons.gps_fixed_rounded,
                    ),
                  StatusPill(
                    _formatDateTime(point.capturedAt),
                    color: colors.onSurfaceVariant,
                    icon: Icons.schedule_rounded,
                  ),
                ],
              ),
            ),

            // Photos
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Row(
                children: [
                  Text(
                    'Photos ${point.photos.length}/$_maxPhotosPerPoint',
                    style: const TextStyle(fontWeight: FontWeight.w700),
                  ),
                  if (point.photos.isNotEmpty)
                    Text(
                      '  ·  tagged ${point.taggedPhotoCount}/${point.photos.length}',
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            SizedBox(
              height: 84,
              child: ListView(
                scrollDirection: Axis.horizontal,
                physics: const BouncingScrollPhysics(),
                children: [
                  if (!_surveyEnded && point.photos.length < _maxPhotosPerPoint)
                    _AddTile(
                      icon: Icons.add_a_photo_outlined,
                      label: 'Add',
                      onTap: () => _addPhoto(point),
                    ),
                  for (var i = point.photos.length - 1; i >= 0; i--)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: _PhotoThumb(
                        path: point.photos[i].path,
                        tagged:
                            point.photoTags[point.photos[i].path]?.isTagged ??
                            false,
                        // Tap a photo to add or edit its tags.
                        onTap: () => _editPhotoTags(point, i),
                        onRemove: _surveyEnded
                            ? null
                            : () => _removePhoto(point, i),
                      ),
                    ),
                ],
              ),
            ),

            // Questionnaire
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Container(
                padding: const EdgeInsets.fromLTRB(14, 12, 8, 12),
                decoration: BoxDecoration(
                  color: complete
                      ? colors.primaryContainer.withValues(alpha: 0.6)
                      : colors.surfaceContainer,
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            complete
                                ? 'Questions answered'
                                : 'Surveyor questions',
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 6),
                          Row(
                            children: [
                              Expanded(
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween(end: answered / total),
                                  duration: AppTheme.medium,
                                  curve: AppTheme.curve,
                                  builder: (context, v, _) =>
                                      LinearProgressIndicator(value: v),
                                ),
                              ),
                              const SizedBox(width: 10),
                              Text(
                                '$answered/$total',
                                style: TextStyle(
                                  fontWeight: FontWeight.w800,
                                  color: complete
                                      ? colors.primary
                                      : colors.onSurface,
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    complete
                        ? TextButton(
                            onPressed: _surveyEnded
                                ? null
                                : () => _showSurveyorQuestionnaire(point),
                            child: const Text('Edit'),
                          )
                        : FilledButton(
                            style: FilledButton.styleFrom(
                              minimumSize: const Size(0, 40),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                              ),
                            ),
                            onPressed: _surveyEnded
                                ? null
                                : () => _showSurveyorQuestionnaire(point),
                            child: const Text('Answer'),
                          ),
                  ],
                ),
              ),
            ),

            _landmarkSection(point, colors),
          ],
        ),
      ),
    );
  }

  // ------------------------------------------------------------ interviews

  Widget _interviewsStep(ColorScheme colors) {
    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: responsivePadding(context, bottom: 110),
      children: [
        Text(
          'Interview as many citizens as you like (at least one). Each records '
          'occupation, gender, age, location and ${_citizenQuestions.length} '
          'answers. No names are asked.',
          style: TextStyle(color: colors.onSurfaceVariant, height: 1.4),
        ),
        const SizedBox(height: 14),
        if (_interviews.isEmpty)
          _EmptyStep(
            icon: Icons.record_voice_over_outlined,
            title: 'No interviews yet',
            text: 'Tap Add interview to interview a citizen.',
          ),
        // Newest interview first, like the survey points.
        for (var i = _interviews.length - 1; i >= 0; i--)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: FadeSlideIn(
              key: ObjectKey(_interviews[i]),
              child: _interviewCard(i, colors),
            ),
          ),
        const SizedBox(height: 4),
        Text(
          'Note: the questions are starter examples. Confirm the exact '
          'questions and answer options with your supervisor.',
          style: TextStyle(fontSize: 12, color: colors.onSurfaceVariant),
        ),
      ],
    );
  }

  Widget _interviewCard(int i, ColorScheme colors) {
    final interview = _interviews[i];
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: _surveyEnded ? null : () => _showCitizenInterview(index: i),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 14),
          child: Row(
            children: [
              IconBadge(
                Icons.person_rounded,
                background: colors.secondaryContainer,
                color: colors.onSecondaryContainer,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Interview ${i + 1}',
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                      ),
                    ),
                    Text(
                      '${interview.occupation} · ${interview.gender} · '
                      'Age ${interview.age}',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        StatusPill(
                          'Area: ${_areaText(interview.area)}',
                          color: interview.area == unknownArea
                              ? colors.error
                              : colors.onSurfaceVariant,
                          icon: Icons.location_on_outlined,
                        ),
                        StatusPill(
                          '${interview.answers.length}/'
                          '${_citizenQuestions.length} answered',
                          color: AppTheme.clean,
                          icon: Icons.check_rounded,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (!_surveyEnded) ...[
                _areaRefreshButton(interview, interview.area, () {
                  _refreshArea(
                    interview,
                    latitude: interview.latitude,
                    longitude: interview.longitude,
                    apply: (area) {
                      final at = _interviews.indexOf(interview);
                      if (at != -1) {
                        _interviews[at] = interview.withArea(area);
                      }
                    },
                  );
                }),
                IconButton(
                  tooltip: 'Remove interview',
                  onPressed: () => _removeInterview(i),
                  icon: const Icon(Icons.delete_outline_rounded),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  // ---------------------------------------------------------------- review

  Widget _reviewStep(ColorScheme colors) {
    final incomplete = _points
        .where((p) => p.answers.length != _surveyorQuestions.length)
        .toList();
    final unknownAreas =
        _points.where((p) => p.area == unknownArea).length +
        _interviews.where((i) => i.area == unknownArea).length;

    Widget counter(int value, String label, IconData icon) => Expanded(
      child: Card(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
          child: Column(
            children: [
              Icon(icon, color: colors.primary, size: 22),
              const SizedBox(height: 4),
              Text(
                '$value',
                style: const TextStyle(
                  fontSize: 24,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: colors.onSurfaceVariant,
                  fontSize: 12.5,
                ),
              ),
            ],
          ),
        ),
      ),
    );

    Widget check(
      bool ok,
      String text, {
      bool optional = false,
      VoidCallback? fix,
    }) {
      final color = ok
          ? AppTheme.clean
          : optional
          ? AppTheme.mild
          : colors.error;
      return ListTile(
        shape: const RoundedRectangleBorder(),
        contentPadding: const EdgeInsets.symmetric(horizontal: 14),
        leading: Container(
          width: 30,
          height: 30,
          decoration: BoxDecoration(
            color: color.withValues(alpha: 0.15),
            shape: BoxShape.circle,
          ),
          child: Icon(
            ok
                ? Icons.check_rounded
                : optional
                ? Icons.priority_high_rounded
                : Icons.close_rounded,
            size: 18,
            color: color,
          ),
        ),
        title: Text(text, style: const TextStyle(fontSize: 14)),
        trailing: fix == null || ok || _surveyEnded
            ? null
            : Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
        onTap: ok || _surveyEnded ? null : fix,
      );
    }

    return ListView(
      physics: const BouncingScrollPhysics(),
      padding: responsivePadding(context),
      children: [
        if (_surveyEnded)
          FadeSlideIn(
            child: Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: _queued
                    ? colors.tertiaryContainer
                    : colors.primaryContainer,
                borderRadius: BorderRadius.circular(20),
              ),
              child: Row(
                children: [
                  Icon(
                    _queued
                        ? Icons.schedule_send_rounded
                        : Icons.check_circle_rounded,
                    size: 32,
                    color: _queued
                        ? colors.onTertiaryContainer
                        : colors.primary,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      _queued
                          ? 'Saved to the Upload queue. Upload it from '
                                'there when you are ready.'
                          : 'Survey submitted. Thank you!',
                      style: const TextStyle(fontWeight: FontWeight.w700),
                    ),
                  ),
                ],
              ),
            ),
          ),
        Row(
          children: [
            counter(_points.length, 'Points', Icons.location_on_outlined),
            const SizedBox(width: 10),
            counter(_photoTotal, 'Photos', Icons.photo_outlined),
            const SizedBox(width: 10),
            counter(
              _interviews.length,
              'Interviews',
              Icons.record_voice_over_outlined,
            ),
          ],
        ),
        const SizedBox(height: 18),
        const SectionLabel('Checklist'),
        Card(
          clipBehavior: Clip.antiAlias,
          child: Column(
            children: [
              check(
                _points.isNotEmpty,
                'At least one survey point',
                fix: () => _goToStep(0),
              ),
              const Divider(indent: 58),
              check(
                _points.isNotEmpty && incomplete.isEmpty,
                incomplete.isEmpty
                    ? 'All point questions answered'
                    : 'Answer the questions of Point ${incomplete.first.number}',
                fix: incomplete.isEmpty
                    ? null
                    : () => _showSurveyorQuestionnaire(incomplete.first),
              ),
              const Divider(indent: 58),
              check(
                _interviews.isNotEmpty,
                'At least one citizen interview',
                fix: () => _goToStep(1),
              ),
              const Divider(indent: 58),
              check(
                _untaggedTotal == 0,
                _untaggedTotal == 0
                    ? 'All photos tagged'
                    : '${plural(_untaggedTotal, 'photo')} not tagged (optional)',
                optional: true,
                fix: () => _goToStep(0),
              ),
              if (unknownAreas > 0) ...[
                const Divider(indent: 58),
                check(
                  false,
                  '$unknownAreas area name${unknownAreas == 1 ? '' : 's'} '
                  'not found yet (optional)',
                  optional: true,
                  fix: () => _goToStep(0),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        Text(
          'Photos upload first, then the survey. No internet? It is saved to '
          'the Upload queue, to upload from there later.',
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5),
        ),
      ],
    );
  }
}

/// Points / Interviews / Review selector under the app bar.
class _StepBar extends StatelessWidget {
  const _StepBar({
    required this.step,
    required this.labels,
    required this.done,
    required this.onTap,
  });

  final int step;
  final List<String> labels;
  final List<bool> done;
  final ValueChanged<int> onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: colors.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(16),
      ),
      child: Row(
        children: [
          for (var i = 0; i < labels.length; i++)
            Expanded(
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () => onTap(i),
                child: AnimatedContainer(
                  duration: AppTheme.medium,
                  curve: AppTheme.curve,
                  height: 40,
                  decoration: BoxDecoration(
                    color: i == step ? colors.surface : Colors.transparent,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: i == step
                        ? const [
                            BoxShadow(
                              color: Color(0x14000000),
                              blurRadius: 8,
                              offset: Offset(0, 2),
                            ),
                          ]
                        : null,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      AnimatedContainer(
                        duration: AppTheme.medium,
                        width: 20,
                        height: 20,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: done[i] || i == step
                              ? colors.primary
                              : colors.outline.withValues(alpha: 0.5),
                        ),
                        child: done[i]
                            ? Icon(
                                Icons.check_rounded,
                                size: 14,
                                color: colors.onPrimary,
                              )
                            : Text(
                                '${i + 1}',
                                style: TextStyle(
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  color: colors.onPrimary,
                                ),
                              ),
                      ),
                      const SizedBox(width: 6),
                      Flexible(
                        child: Text(
                          labels[i],
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 12.5,
                            fontWeight: i == step
                                ? FontWeight.w800
                                : FontWeight.w600,
                            color: i == step
                                ? colors.onSurface
                                : colors.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _SurveyIdCard extends StatelessWidget {
  const _SurveyIdCard({required this.id, required this.started});

  final String id;
  final String started;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          IconBadge(
            Icons.assignment_outlined,
            background: colors.surface.withValues(alpha: 0.6),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Survey ID',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    color: colors.onPrimaryContainer.withValues(alpha: 0.8),
                  ),
                ),
                SelectableText(
                  id,
                  style: TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: colors.onPrimaryContainer,
                  ),
                ),
                Text(
                  'Started $started',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colors.onPrimaryContainer.withValues(alpha: 0.8),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _EmptyStep extends StatelessWidget {
  const _EmptyStep({
    required this.icon,
    required this.title,
    required this.text,
  });

  final IconData icon;
  final String title;
  final String text;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return FadeSlideIn(
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 32, horizontal: 24),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.outlineVariant, width: 1.4),
        ),
        child: Column(
          children: [
            Container(
              width: 64,
              height: 64,
              decoration: BoxDecoration(
                color: colors.primaryContainer,
                shape: BoxShape.circle,
              ),
              child: Icon(icon, size: 30, color: colors.primary),
            ),
            const SizedBox(height: 12),
            Text(
              title,
              style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16),
            ),
            const SizedBox(height: 4),
            Text(
              text,
              textAlign: TextAlign.center,
              style: TextStyle(color: colors.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

/// Dashed-looking "add" tile at the start of a photo strip.
class _AddTile extends StatelessWidget {
  const _AddTile({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      borderRadius: 16,
      child: Ink(
        width: 84,
        height: 84,
        decoration: BoxDecoration(
          color: colors.primaryContainer.withValues(alpha: 0.45),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: colors.primary.withValues(alpha: 0.45),
            width: 1.4,
          ),
        ),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(icon, color: colors.primary),
            const SizedBox(height: 4),
            Text(
              label,
              style: TextStyle(
                color: colors.primary,
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Photo thumbnail with its tag badge and a remove button.
class _PhotoThumb extends StatelessWidget {
  const _PhotoThumb({
    required this.path,
    required this.tagged,
    required this.onTap,
    required this.onRemove,
  });

  static const double size = 84;

  final String path;
  final bool tagged;
  final VoidCallback onTap;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size,
      height: size,
      child: Stack(
        children: [
          Positioned.fill(
            child: Pressable(
              onTap: onTap,
              borderRadius: 16,
              child: ClipRRect(
                borderRadius: BorderRadius.circular(16),
                child: Image.file(
                  File(path),
                  fit: BoxFit.cover,
                  // Decode small: full-resolution photos would use lots of
                  // memory.
                  cacheWidth: (size * 3).round(),
                  errorBuilder: (_, _, _) => Container(
                    color: Theme.of(context)
                        .colorScheme
                        .surfaceContainerHighest,
                    child: const Icon(Icons.broken_image_outlined),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 5,
            bottom: 5,
            child: IgnorePointer(child: _TagBadge(tagged: tagged)),
          ),
          if (onRemove != null)
            Positioned(
              top: 4,
              right: 4,
              child: Material(
                color: Colors.black54,
                shape: const CircleBorder(),
                child: InkWell(
                  customBorder: const CircleBorder(),
                  onTap: onRemove,
                  child: const Padding(
                    padding: EdgeInsets.all(4),
                    child: Icon(Icons.close, size: 15, color: Colors.white),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

class _QuestionnaireScreen extends StatefulWidget {
  const _QuestionnaireScreen({
    required this.title,

    required this.subtitle,

    required this.questions,

    required this.initialAnswers,

    this.showDemographics = false,

    this.initialOccupation = '',

    this.initialGender = '',

    this.initialAge,

    this.initialInterview,
  });

  final String title;

  final String subtitle;

  final List<Map<String, dynamic>> questions;

  final Map<int, String> initialAnswers;

  final bool showDemographics;

  final String initialOccupation;

  final String initialGender;

  final int? initialAge;

  /// The interview being edited, if any (keeps its original location).
  final CitizenInterviewResult? initialInterview;

  @override
  State<_QuestionnaireScreen> createState() => _QuestionnaireScreenState();
}

class _QuestionnaireScreenState extends State<_QuestionnaireScreen> {
  late final Map<int, String> _answers = Map<int, String>.from(
    widget.initialAnswers,
  );

  late final TextEditingController _occupationController =
      TextEditingController(text: widget.initialOccupation);

  late final TextEditingController _ageController = TextEditingController(
    text: widget.initialAge?.toString() ?? '',
  );

  String? _gender;

  // Citizen interview location (demographics mode only).
  final LocationService _locationService = LocationService();

  double? _latitude;

  double? _longitude;

  String? _area;

  DateTime? _locationCapturedAt;

  // GPS accuracy (metres) of the captured location, and of the best fix
  // while locating.
  double? _accuracy;

  double? _locatingAccuracy;

  bool _isLocating = false;

  String? _locationError;

  @override
  void initState() {
    super.initState();

    _gender = widget.initialGender.isEmpty ? null : widget.initialGender;

    final existing = widget.initialInterview;

    if (existing != null) {
      _latitude = existing.latitude;
      _longitude = existing.longitude;
      _area = existing.area;
      _locationCapturedAt = existing.locationCapturedAt;
      _accuracy = existing.accuracy;
    } else if (widget.showDemographics) {
      // setState is not allowed during initState, so start after the first
      // frame; show the spinner until then.
      _isLocating = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _captureLocation();
      });
    }
  }

  Future<void> _captureLocation() async {
    setState(() {
      _isLocating = true;
      _locationError = null;
      _locatingAccuracy = null;
    });

    try {
      if (!await ensureLocationReady(context)) {
        if (mounted) {
          setState(
            () => _locationError =
                'Location is off or not allowed. Tap Try again.',
          );
        }
        return;
      }

      final position = await _locationService.getCurrentLocation(
        onAccuracy: (meters) {
          if (mounted) setState(() => _locatingAccuracy = meters);
        },
      );

      final area = await _locationService.getAreaName(
        latitude: position.latitude,
        longitude: position.longitude,
      );

      if (!mounted) return;

      setState(() {
        _accuracy = position.accuracy;
        _latitude = position.latitude;
        _longitude = position.longitude;
        _area = area;
        _locationCapturedAt = DateTime.now();
      });
    } catch (e) {
      if (!mounted) return;

      setState(
        () => _locationError = e.toString().replaceFirst('Exception: ', ''),
      );
    } finally {
      if (mounted) setState(() => _isLocating = false);
    }
  }

  @override
  void dispose() {
    _occupationController.dispose();

    _ageController.dispose();

    super.dispose();
  }

  void _saveAnswers() {
    if (widget.showDemographics) {
      final occupation = _occupationController.text.trim();

      final age = int.tryParse(_ageController.text.trim());

      if (occupation.isEmpty ||
          _gender == null ||
          age == null ||
          age < 1 ||
          age > 120) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Enter occupation, select gender, and enter a valid age (1–120).',
            ),
          ),
        );

        return;
      }

      if (_latitude == null || _longitude == null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              _isLocating
                  ? 'Getting the current location, please wait…'
                  : 'Current location is required. Tap Try again.',
            ),
          ),
        );

        return;
      }

      if (_answers.length != widget.questions.length) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Please answer all interview questions.'),
          ),
        );

        return;
      }

      Navigator.pop(
        context,

        CitizenInterviewResult(
          occupation: occupation,

          gender: _gender!,

          age: age,

          answers: Map<int, String>.from(_answers),

          latitude: _latitude!,

          longitude: _longitude!,

          area: _area ?? unknownArea,

          locationCapturedAt: _locationCapturedAt ?? DateTime.now(),

          accuracy: _accuracy,
        ),
      );

      return;
    }

    if (_answers.length != widget.questions.length) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Please answer all questions.')),
      );

      return;
    }

    Navigator.pop(context, Map<int, String>.from(_answers));
  }

  /// Read-only "Location" box styled like the other fields, with a button to
  /// capture the current position again.
  Widget _locationField(ColorScheme colors) {
    final Widget content;

    if (_isLocating) {
      content = Row(
        children: [
          const SizedBox(
            width: 16,

            height: 16,

            child: CircularProgressIndicator(strokeWidth: 2),
          ),

          const SizedBox(width: 10),

          Expanded(
            child: Text(
              _locatingAccuracy == null
                  ? 'Getting exact GPS location…'
                  : 'Getting exact GPS location… ±${_locatingAccuracy!.round()} m',
            ),
          ),
        ],
      );
    } else if (_latitude != null && _longitude != null) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.start,

        children: [
          Text(
            _area ?? unknownArea,

            style: const TextStyle(fontWeight: FontWeight.w600),
          ),

          Text(
            '${_latitude!.toStringAsFixed(6)}, ${_longitude!.toStringAsFixed(6)}',

            style: TextStyle(color: colors.onSurfaceVariant),
          ),

          if (_accuracy != null)
            Text(
              'GPS accuracy: ±${_accuracy!.round()} m',

              style: TextStyle(color: colors.onSurfaceVariant),
            ),
        ],
      );
    } else {
      content = Text(
        _locationError ?? 'Location not captured.',

        style: TextStyle(color: colors.error),
      );
    }

    final hasLocation = _latitude != null && !_isLocating;

    return InputDecorator(
      decoration: const InputDecoration(
        labelText: 'Current location',

        prefixIcon: Icon(Icons.location_on_outlined),
      ),

      child: Row(
        children: [
          Expanded(child: content),

          if (!_isLocating)
            hasLocation
                ? IconButton(
                    tooltip: 'Update location',

                    onPressed: _captureLocation,

                    icon: const Icon(Icons.my_location),
                  )
                : TextButton(
                    onPressed: _captureLocation,

                    child: const Text('Try again'),
                  ),
        ],
      ),
    );
  }

  /// Splits "English text (বাংলা লেখা)" into its English and Bengali parts.
  static (String, String?) _splitQuestion(String question) {
    final match = RegExp(r'\s*\(([ঀ-৿][^]*)\)\s*$').firstMatch(question);
    if (match == null) return (question, null);
    return (question.substring(0, match.start).trim(), match.group(1));
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final total = widget.questions.length;
    final answered = _answers.length;

    Widget card({required Widget child}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Card(
        child: Padding(padding: const EdgeInsets.all(16), child: child),
      ),
    );

    final children = <Widget>[
      Text(widget.subtitle, style: TextStyle(color: colors.onSurfaceVariant)),
      const SizedBox(height: 14),

      // Citizen details at the top of the interview.
      if (widget.showDemographics)
        card(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SectionLabel('About the citizen'),
              TextField(
                controller: _occupationController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Occupation',
                  hintText: 'e.g. Shopkeeper',
                  prefixIcon: Icon(Icons.work_outline_rounded),
                ),
              ),
              const SizedBox(height: 14),
              Text(
                'Gender',
                style: TextStyle(
                  fontWeight: FontWeight.w700,
                  color: colors.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final g in const [
                    'Male',
                    'Female',
                    'Other',
                    'Prefer not to say',
                  ])
                    ChoiceChip(
                      label: Text(g),
                      selected: _gender == g,
                      onSelected: (_) => setState(() => _gender = g),
                    ),
                ],
              ),
              const SizedBox(height: 14),
              TextField(
                controller: _ageController,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Age',
                  hintText: 'Enter age',
                  prefixIcon: Icon(Icons.cake_outlined),
                ),
              ),
              const SizedBox(height: 14),
              _locationField(colors),
            ],
          ),
        ),

      if (widget.showDemographics) const SectionLabel('Interview questions'),

      for (var index = 0; index < total; index++)
        Builder(
          builder: (context) {
            final question = widget.questions[index];
            final options = List<String>.from(question['options'] as List);
            final (english, bengali) = _splitQuestion(
              question['question'] as String,
            );
            final done = _answers[index] != null;

            return card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      AnimatedContainer(
                        duration: AppTheme.medium,
                        width: 26,
                        height: 26,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: done
                              ? colors.primary
                              : colors.surfaceContainerHighest,
                        ),
                        child: done
                            ? Icon(
                                Icons.check_rounded,
                                size: 16,
                                color: colors.onPrimary,
                              )
                            : Text(
                                '${index + 1}',
                                style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w800,
                                  color: colors.onSurfaceVariant,
                                ),
                              ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          english,
                          style: const TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w700,
                            height: 1.35,
                          ),
                        ),
                      ),
                    ],
                  ),
                  if (bengali != null)
                    Padding(
                      padding: const EdgeInsets.only(left: 36, top: 4),
                      child: Text(
                        bengali,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          height: 1.45,
                        ),
                      ),
                    ),
                  const SizedBox(height: 12),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final option in options)
                        ChoiceChip(
                          label: Text(option),
                          selected: _answers[index] == option,
                          onSelected: (_) =>
                              setState(() => _answers[index] = option),
                        ),
                    ],
                  ),
                ],
              ),
            );
          },
        ),
    ];

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.title),
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(30),
          child: ResponsiveCenter(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: TweenAnimationBuilder<double>(
                      tween: Tween(end: total == 0 ? 0 : answered / total),
                      duration: AppTheme.medium,
                      curve: AppTheme.curve,
                      builder: (context, v, _) =>
                          LinearProgressIndicator(value: v),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Text(
                    '$answered/$total',
                    style: const TextStyle(fontWeight: FontWeight.w800),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: responsivePadding(context),
        children: [
          for (final (i, c) in children.indexed)
            FadeSlideIn(index: i, child: c),
        ],
      ),
      bottomNavigationBar: BottomActionBar(
        children: [
          ResponsiveCenter(
            child: SizedBox(
              width: double.infinity,
              child: FilledButton.icon(
                onPressed: _saveAnswers,
                icon: const Icon(Icons.check_rounded),
                label: Text(
                  widget.showDemographics ? 'Save interview' : 'Save answers',
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Small badge on a photo thumbnail: green tag when tagged, grey when not.
class _TagBadge extends StatelessWidget {
  const _TagBadge({required this.tagged});

  final bool tagged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: tagged ? const Color(0xFF2E9E50) : Colors.black54,
        shape: BoxShape.circle,
      ),
      child: Icon(
        tagged ? Icons.sell : Icons.sell_outlined,
        size: 12,
        color: Colors.white,
      ),
    );
  }
}
