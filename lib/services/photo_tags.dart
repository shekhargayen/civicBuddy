/// Tags a surveyor adds to one photo: what garbage it shows, how clean the
/// spot looks in this photo, and a nearby landmark.
class PhotoTags {
  PhotoTags({List<String>? garbageTypes, this.cleanliness, this.landmark = ''})
    : garbageTypes = garbageTypes ?? [];

  /// "Clean" means no garbage in the photo; it excludes the other types.
  static const String clean = 'Clean';

  static const List<String> garbageTypeOptions = [
    clean,
    'Plastic',
    'Paper',
    'Glass',
    'Metal',
    'Organic/Food',
    'Construction/Debris',
    'E-waste',
    'Cloth',
    'Other',
  ];

  // Same wording as the point's "Visual Cleanliness" question (plus Other),
  // so map colours, exports and model labels stay consistent.
  static const List<String> cleanlinessOptions = [
    'Very Clean',
    'Mildly Dirty',
    'Very Dirty',
    'Other',
  ];

  final List<String> garbageTypes;

  final String? cleanliness;

  final String landmark;

  bool get isTagged =>
      garbageTypes.isNotEmpty ||
      cleanliness != null ||
      landmark.trim().isNotEmpty;

  /// "Very Dirty · Plastic, Metal · near bus stand", or '' if untagged.
  String get summary => [
    ?cleanliness,
    if (garbageTypes.isNotEmpty) garbageTypes.join(', '),
    if (landmark.trim().isNotEmpty) landmark.trim(),
  ].join(' · ');

  Map<String, dynamic> toJson() => {
    'garbage_types': garbageTypes,
    'cleanliness': cleanliness,
    'landmark': landmark.trim(),
  };

  /// Reads tags saved by [toJson]; missing or broken values become empty.
  static PhotoTags fromJson(Object? json) {
    if (json is! Map) return PhotoTags();
    final types = json['garbage_types'];
    final cleanliness = json['cleanliness']?.toString();
    return PhotoTags(
      garbageTypes: [
        if (types is List)
          for (final t in types)
            if (t != null && '$t'.isNotEmpty) '$t',
      ],
      cleanliness: (cleanliness == null || cleanliness.isEmpty)
          ? null
          : cleanliness,
      landmark: json['landmark']?.toString() ?? '',
    );
  }
}
