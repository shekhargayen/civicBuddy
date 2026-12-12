/// Tags of a landmark photo (up to 3 per survey point): name and type, plus
/// the same garbage types and cleanliness as garbage photos, e.g.
/// "8B bus stand · Bus stop · Mildly Dirty · Plastic".
class LandmarkTags {
  LandmarkTags({
    this.name = '',
    this.type,
    List<String>? garbageTypes,
    this.cleanliness,
  }) : garbageTypes = garbageTypes ?? [];

  static const List<String> typeOptions = [
    'Bus stop',
    'Market',
    'School',
    'Temple/Mosque/Church',
    'Hospital',
    'Park',
    'Shop',
    'Road junction',
    'Other',
  ];

  final String name;

  final String? type;

  final List<String> garbageTypes;

  final String? cleanliness;

  bool get isTagged =>
      name.trim().isNotEmpty ||
      type != null ||
      garbageTypes.isNotEmpty ||
      cleanliness != null;

  /// "8B bus stand · Bus stop · Mildly Dirty · Plastic", or '' if untagged.
  String get summary => [
    if (name.trim().isNotEmpty) name.trim(),
    ?type,
    ?cleanliness,
    if (garbageTypes.isNotEmpty) garbageTypes.join(', '),
  ].join(' · ');

  Map<String, dynamic> toJson() => {
    'name': name.trim(),
    'type': type,
    'garbage_types': garbageTypes,
    'cleanliness': cleanliness,
  };

  static LandmarkTags fromJson(Object? json) {
    if (json is! Map) return LandmarkTags();
    final type = json['type']?.toString();
    final cleanliness = json['cleanliness']?.toString();
    final types = json['garbage_types'];
    return LandmarkTags(
      name: json['name']?.toString() ?? '',
      type: (type == null || type.isEmpty) ? null : type,
      garbageTypes: [
        if (types is List)
          for (final t in types)
            if (t != null && '$t'.isNotEmpty) '$t',
      ],
      cleanliness: (cleanliness == null || cleanliness.isEmpty)
          ? null
          : cleanliness,
    );
  }
}
