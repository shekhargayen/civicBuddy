/// Name and type of a landmark photo (up to 3 per survey point), e.g.
/// "8B bus stand" · Bus stop.
class LandmarkTags {
  LandmarkTags({this.name = '', this.type});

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

  bool get isTagged => name.trim().isNotEmpty || type != null;

  /// "8B bus stand · Bus stop", or '' if untagged.
  String get summary =>
      [if (name.trim().isNotEmpty) name.trim(), ?type].join(' · ');

  Map<String, dynamic> toJson() => {'name': name.trim(), 'type': type};

  static LandmarkTags fromJson(Object? json) {
    if (json is! Map) return LandmarkTags();
    final type = json['type']?.toString();
    return LandmarkTags(
      name: json['name']?.toString() ?? '',
      type: (type == null || type.isEmpty) ? null : type,
    );
  }
}
