import 'dart:io';

import 'package:camera/camera.dart';

import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/draft_service.dart';
import '../services/landmark_tags.dart';
import '../services/location_service.dart';
import '../services/photo_tags.dart';
import '../services/survey_uploader.dart';
import '../services/upload_queue.dart';

import 'camera_screen.dart';
import 'landmark_sheet.dart';
import 'location_prompt.dart';
import 'photo_tag_sheet.dart';
import 'upload_progress_view.dart';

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

      MaterialPageRoute(builder: (_) => const CameraScreen()),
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
  /// landmarks, each with a name and type.
  Widget _landmarkSection(_SurveyPoint point, ColorScheme colors) {
    final count = point.landmarkPhotos.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(height: 24),
        Row(
          children: [
            Icon(Icons.place_outlined, size: 20, color: colors.primary),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                'Landmark ($count/$_maxLandmarkPhotos)',
                style: const TextStyle(fontWeight: FontWeight.w600),
              ),
            ),
            if (!_surveyEnded)
              OutlinedButton.icon(
                onPressed: count >= _maxLandmarkPhotos
                    ? null
                    : () => _addLandmarkPhoto(point),
                icon: const Icon(Icons.add_a_photo_outlined, size: 18),
                label: const Text('Add Landmark'),
              ),
          ],
        ),
        if (count == 0)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text(
              'Optional: photograph a nearby landmark (bus stop, shop, …).',
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 13),
            ),
          ),
        for (final (i, photo) in point.landmarkPhotos.indexed)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () => _editLandmark(point, i),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: Image.file(
                      File(photo.path),
                      width: 56,
                      height: 56,
                      cacheWidth: 168,
                      fit: BoxFit.cover,
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      (point.landmarkTags[photo.path]?.isTagged ?? false)
                          ? point.landmarkTags[photo.path]!.summary
                          : 'Landmark ${i + 1}: tap to add name and type',
                      style: (point.landmarkTags[photo.path]?.isTagged ?? false)
                          ? null
                          : TextStyle(color: colors.onSurfaceVariant),
                    ),
                  ),
                  if (!_surveyEnded)
                    IconButton(
                      tooltip: 'Remove landmark photo',
                      onPressed: () => _removeLandmarkPhoto(point, i),
                      icon: const Icon(Icons.delete_outline),
                    ),
                ],
              ),
            ),
          ),
      ],
    );
  }

  Future<void> _addLandmarkPhoto(_SurveyPoint point) async {
    if (_surveyEnded || point.landmarkPhotos.length >= _maxLandmarkPhotos) {
      return;
    }

    final image = await Navigator.push<XFile>(
      context,
      MaterialPageRoute(builder: (_) => const CameraScreen()),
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
              'The survey is saved in the Upload queue on this phone. It '
              'uploads automatically when you are on Wi-Fi, or you can '
              'upload it from Upload queue on the home screen.',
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
          'Submit now on this network, or save it to the Upload queue to '
          'upload automatically on Wi-Fi?',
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
          'Saved to the Upload queue. It uploads automatically on Wi-Fi.',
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
      // Stop further draft saves, then remove the draft and its photos.
      _surveyEnded = true;
      await DraftService.delete(_surveyId);
      messenger.showSnackBar(
        const SnackBar(content: Text('Survey cancelled and deleted.')),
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

  Widget _buildSurvey(BuildContext context, ColorScheme colors) {
    return Scaffold(
      appBar: AppBar(title: const Text('Start Survey')),

      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),

                children: [
                  Container(
                    padding: const EdgeInsets.all(18),

                    decoration: BoxDecoration(
                      color: colors.primaryContainer,

                      borderRadius: BorderRadius.circular(18),
                    ),

                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,

                      children: [
                        Icon(
                          Icons.assignment_outlined,

                          color: colors.primary,

                          size: 32,
                        ),

                        const SizedBox(height: 10),

                        Text(
                          'Survey ID',

                          style: TextStyle(color: colors.onPrimaryContainer),
                        ),

                        SelectableText(
                          _surveyId,

                          style: TextStyle(
                            fontSize: 20,

                            fontWeight: FontWeight.bold,

                            color: colors.onPrimaryContainer,
                          ),
                        ),

                        const SizedBox(height: 8),

                        Text(
                          'Started: ${_formatDateTime(_startedAt)}',

                          style: TextStyle(color: colors.onPrimaryContainer),
                        ),
                      ],
                    ),
                  ),

                  const SizedBox(height: 20),

                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Survey Points (${_points.length})',

                          style: const TextStyle(
                            fontSize: 20,

                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),

                      if (!_surveyEnded)
                        FilledButton.icon(
                          onPressed: _isAddingPoint ? null : _addPoint,

                          icon: _isAddingPoint
                              ? const SizedBox(
                                  width: 16,

                                  height: 16,

                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.add_location_alt_outlined),

                          label: Text(
                            !_isAddingPoint
                                ? 'Add Point'
                                : _locatingAccuracy == null
                                ? 'Locating…'
                                : 'GPS ±${_locatingAccuracy!.round()} m…',
                          ),
                        ),
                    ],
                  ),

                  const SizedBox(height: 6),

                  Text(
                    'Each point records GPS, timestamp, up to $_maxPhotosPerPoint photos, and a 5-question surveyor questionnaire.',

                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),

                  const SizedBox(height: 12),

                  if (_points.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),

                      decoration: BoxDecoration(
                        border: Border.all(color: colors.outlineVariant),

                        borderRadius: BorderRadius.circular(16),
                      ),

                      child: const Column(
                        children: [
                          Icon(Icons.add_location_alt_outlined, size: 40),

                          SizedBox(height: 8),

                          Text(
                            'No points yet',

                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),

                          Text(
                            'Tap Add Point to record your current GPS location.',

                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),

                  // Newest point first, so a just-added point appears at the top.
                  ..._points.reversed.map(
                    (point) => Card(
                      margin: const EdgeInsets.only(bottom: 12),

                      elevation: 0,

                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),

                        side: BorderSide(color: colors.outlineVariant),
                      ),

                      child: Padding(
                        padding: const EdgeInsets.all(14),

                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,

                          children: [
                            Row(
                              children: [
                                CircleAvatar(child: Text('${point.number}')),

                                const SizedBox(width: 10),

                                Expanded(
                                  child: Text(
                                    'Point ${point.number}',

                                    style: const TextStyle(
                                      fontSize: 18,

                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ),

                                if (!_surveyEnded)
                                  IconButton(
                                    onPressed: () => _removePoint(point),

                                    icon: const Icon(Icons.delete_outline),
                                  ),
                              ],
                            ),

                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Area: ${point.area}',
                                    style: point.area == unknownArea
                                        ? TextStyle(color: colors.error)
                                        : null,
                                  ),
                                ),

                                if (!_surveyEnded)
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
                              ],
                            ),

                            if (point.accuracy != null)
                              Text(
                                'GPS accuracy: ±${point.accuracy!.round()} m',
                              ),

                            Text(
                              'Latitude: ${point.latitude.toStringAsFixed(6)}',
                            ),

                            Text(
                              'Longitude: ${point.longitude.toStringAsFixed(6)}',
                            ),

                            Text(
                              'Timestamp: ${_formatDateTime(point.capturedAt)}',
                            ),

                            const SizedBox(height: 8),

                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Photos: ${point.photos.length}/$_maxPhotosPerPoint'
                                    '${point.photos.isEmpty ? '' : ' · tagged ${point.taggedPhotoCount}/${point.photos.length}'}',
                                  ),
                                ),

                                if (!_surveyEnded)
                                  OutlinedButton.icon(
                                    onPressed:
                                        point.photos.length >=
                                            _maxPhotosPerPoint
                                        ? null
                                        : () => _addPhoto(point),

                                    icon: const Icon(Icons.camera_alt_outlined),

                                    label: const Text('Add Photo'),
                                  ),
                              ],
                            ),

                            if (point.photos.isNotEmpty) ...[
                              const SizedBox(height: 8),

                              SizedBox(
                                height: 82,

                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,

                                  itemCount: point.photos.length,

                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),

                                  itemBuilder: (_, i) => Stack(
                                    children: [
                                      // Tap a photo to add or edit its tags.
                                      GestureDetector(
                                        onTap: () => _editPhotoTags(point, i),

                                        child: ClipRRect(
                                          borderRadius: BorderRadius.circular(
                                            8,
                                          ),

                                          child: Image.file(
                                            File(point.photos[i].path),

                                            width: 82,

                                            height: 82,

                                            // Decode small: full-resolution
                                            // photos would use lots of memory.
                                            cacheWidth: 246,

                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                      ),

                                      Positioned(
                                        left: 3,

                                        bottom: 3,

                                        child: IgnorePointer(
                                          child: _TagBadge(
                                            tagged:
                                                point
                                                    .photoTags[point
                                                        .photos[i]
                                                        .path]
                                                    ?.isTagged ??
                                                false,
                                          ),
                                        ),
                                      ),

                                      if (!_surveyEnded)
                                        Positioned(
                                          top: 2,

                                          right: 2,

                                          child: Material(
                                            color: Colors.black54,

                                            shape: const CircleBorder(),

                                            child: InkWell(
                                              customBorder:
                                                  const CircleBorder(),

                                              onTap: () =>
                                                  _removePhoto(point, i),

                                              child: const Padding(
                                                padding: EdgeInsets.all(4),

                                                child: Icon(
                                                  Icons.close,

                                                  size: 16,

                                                  color: Colors.white,
                                                ),
                                              ),
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                              ),
                            ],

                            const SizedBox(height: 10),

                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    'Surveyor answers: ${point.answers.length}/${_surveyorQuestions.length}',

                                    style: TextStyle(
                                      fontWeight: FontWeight.w600,

                                      color:
                                          point.answers.length ==
                                              _surveyorQuestions.length
                                          ? colors.primary
                                          : colors.onSurface,
                                    ),
                                  ),
                                ),

                                OutlinedButton(
                                  onPressed: _surveyEnded
                                      ? null
                                      : () => _showSurveyorQuestionnaire(point),

                                  child: Text(
                                    point.answers.length ==
                                            _surveyorQuestions.length
                                        ? 'Edit Answers'
                                        : 'Questionnaire',
                                  ),
                                ),
                              ],
                            ),

                            _landmarkSection(point, colors),
                          ],
                        ),
                      ),
                    ),
                  ),

                  const SizedBox(height: 20),

                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Interviews (${_interviews.length})',

                          style: const TextStyle(
                            fontSize: 20,

                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),

                      if (!_surveyEnded)
                        FilledButton.icon(
                          onPressed: () => _showCitizenInterview(),

                          icon: const Icon(Icons.person_add_alt_1_outlined),

                          label: const Text('Add Interview'),
                        ),
                    ],
                  ),

                  const SizedBox(height: 6),

                  Text(
                    'Interview as many citizens as you like. Each records occupation, gender, age and ${_citizenQuestions.length} answers.',

                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),

                  const SizedBox(height: 12),

                  if (_interviews.isEmpty)
                    Container(
                      padding: const EdgeInsets.all(24),

                      decoration: BoxDecoration(
                        border: Border.all(color: colors.outlineVariant),

                        borderRadius: BorderRadius.circular(16),
                      ),

                      child: const Column(
                        children: [
                          Icon(Icons.record_voice_over_outlined, size: 40),

                          SizedBox(height: 8),

                          Text(
                            'No interviews yet',

                            style: TextStyle(fontWeight: FontWeight.bold),
                          ),

                          Text(
                            'Tap Add Interview to interview a citizen.',

                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),

                  // Newest interview first, like the survey points.
                  for (var i = _interviews.length - 1; i >= 0; i--)
                    Card(
                      margin: const EdgeInsets.only(bottom: 12),

                      elevation: 0,

                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),

                        side: BorderSide(color: colors.outlineVariant),
                      ),

                      child: ListTile(
                        contentPadding: const EdgeInsets.fromLTRB(14, 6, 6, 6),

                        leading: CircleAvatar(
                          backgroundColor: colors.primaryContainer,

                          child: Text('${i + 1}'),
                        ),

                        title: Text(
                          'Interview ${i + 1}',

                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),

                        subtitle: Text(
                          '${_interviews[i].occupation} · ${_interviews[i].gender} · Age\u00A0${_interviews[i].age}\n'
                          '${_interviews[i].area}\n'
                          'Answers: ${_interviews[i].answers.length}/${_citizenQuestions.length}',
                        ),

                        isThreeLine: true,

                        trailing: _surveyEnded
                            ? null
                            : Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  _areaRefreshButton(
                                    _interviews[i],
                                    _interviews[i].area,
                                    () {
                                      final interview = _interviews[i];
                                      _refreshArea(
                                        interview,
                                        latitude: interview.latitude,
                                        longitude: interview.longitude,
                                        apply: (area) {
                                          final at = _interviews.indexOf(
                                            interview,
                                          );
                                          if (at != -1) {
                                            _interviews[at] = interview
                                                .withArea(area);
                                          }
                                        },
                                      );
                                    },
                                  ),
                                  IconButton(
                                    tooltip: 'Remove interview',

                                    onPressed: () => _removeInterview(i),

                                    icon: const Icon(Icons.delete_outline),
                                  ),
                                ],
                              ),

                        onTap: _surveyEnded
                            ? null
                            : () => _showCitizenInterview(index: i),
                      ),
                    ),

                  const SizedBox(height: 10),

                  Text(
                    'Note: the questions are starter examples. Confirm the exact questions and answer options with your supervisor.',

                    style: TextStyle(
                      fontSize: 12,

                      color: colors.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),

            // Upload progress while submitting.
            if (_uploader case final uploader?)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: UploadProgressView(uploader: uploader),
              ),

            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 16),

              child: SizedBox(
                width: double.infinity,

                height: 50,

                child: FilledButton.icon(
                  onPressed:
                      (_surveyEnded || _isSavingSurvey || _checkingNetwork)
                      ? null
                      : _endSurvey,

                  icon: Icon(
                    _queued
                        ? Icons.schedule_send_outlined
                        : _surveyEnded
                        ? Icons.check_circle_outline
                        : Icons.stop_circle_outlined,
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
            ),
          ],
        ),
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

        border: OutlineInputBorder(),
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

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: Text(widget.title)),

      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),

                children: [
                  Text(
                    widget.subtitle,

                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),

                  const SizedBox(height: 12),

                  // Citizen details at the top of the interview.
                  if (widget.showDemographics) ...[
                    Text(
                      'Citizen Details',

                      style: Theme.of(context).textTheme.titleLarge
                          ?.copyWith(fontWeight: FontWeight.bold),
                    ),

                    const SizedBox(height: 12),

                    TextField(
                      controller: _occupationController,

                      textCapitalization: TextCapitalization.words,

                      decoration: const InputDecoration(
                        labelText: 'Occupation',

                        hintText: 'Enter occupation',

                        prefixIcon: Icon(Icons.work_outline),

                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 12),

                    DropdownButtonFormField<String>(
                      initialValue: _gender,

                      decoration: const InputDecoration(
                        labelText: 'Gender',

                        hintText: 'Select gender',

                        prefixIcon: Icon(Icons.person_outline),

                        border: OutlineInputBorder(),
                      ),

                      items: const [
                        DropdownMenuItem(value: 'Male', child: Text('Male')),

                        DropdownMenuItem(
                          value: 'Female',

                          child: Text('Female'),
                        ),

                        DropdownMenuItem(value: 'Other', child: Text('Other')),

                        DropdownMenuItem(
                          value: 'Prefer not to say',

                          child: Text('Prefer not to say'),
                        ),
                      ],

                      onChanged: (value) {
                        setState(() => _gender = value);
                      },
                    ),

                    const SizedBox(height: 12),

                    TextField(
                      controller: _ageController,

                      keyboardType: TextInputType.number,

                      decoration: const InputDecoration(
                        labelText: 'Age',

                        hintText: 'Enter age',

                        prefixIcon: Icon(Icons.cake_outlined),

                        border: OutlineInputBorder(),
                      ),
                    ),

                    const SizedBox(height: 12),

                    _locationField(colors),

                    const SizedBox(height: 24),

                    const Divider(),

                    const SizedBox(height: 12),
                  ],

                  Text(
                    '${_answers.length}/${widget.questions.length} answered',

                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),

                  const SizedBox(height: 12),

                  ...List.generate(widget.questions.length, (index) {
                    final question = widget.questions[index];

                    final options = List<String>.from(
                      question['options'] as List,
                    );

                    return Card(
                      margin: const EdgeInsets.only(bottom: 14),

                      elevation: 0,

                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16),

                        side: BorderSide(color: colors.outlineVariant),
                      ),

                      child: Padding(
                        padding: const EdgeInsets.all(14),

                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,

                          children: [
                            Text(
                              'Q${index + 1}. ${question['question']}',

                              style: const TextStyle(
                                fontSize: 16,

                                fontWeight: FontWeight.bold,
                              ),
                            ),

                            const SizedBox(height: 8),

                            RadioGroup<String>(
                              groupValue: _answers[index],

                              onChanged: (value) {
                                if (value == null) return;

                                setState(() {
                                  _answers[index] = value;
                                });
                              },

                              child: Column(
                                children: options.map((option) {
                                  return RadioListTile<String>(
                                    contentPadding: EdgeInsets.zero,

                                    dense: true,

                                    title: Text(option),

                                    value: option,
                                  );
                                }).toList(),
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  }),
                ],
              ),
            ),

            Padding(
              padding: const EdgeInsets.all(16),

              child: SizedBox(
                width: double.infinity,

                height: 50,

                child: FilledButton(
                  onPressed: _saveAnswers,

                  child: const Text('Save Answers'),
                ),
              ),
            ),
          ],
        ),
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
