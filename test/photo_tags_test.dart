import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/services/photo_tags.dart';

void main() {
  test('round-trips through JSON', () {
    final tags = PhotoTags(
      garbageTypes: ['Plastic', 'Metal'],
      cleanliness: 'Very Dirty',
      landmark: ' near 8B bus stand ',
    );
    final back = PhotoTags.fromJson(tags.toJson());

    expect(back.garbageTypes, ['Plastic', 'Metal']);
    expect(back.cleanliness, 'Very Dirty');
    expect(back.landmark, 'near 8B bus stand');
    expect(back.summary, 'Very Dirty · Plastic, Metal · near 8B bus stand');
  });

  test('reads an uploaded photo entry and tolerates old ones', () {
    final uploaded = PhotoTags.fromJson({
      'storage_path': 'u/SUR-1/point_1/photo_1.jpg',
      'photo_number': 1,
      'garbage_types': ['Glass'],
      'cleanliness': 'Mildly Dirty',
      'landmark': '',
    });
    expect(uploaded.isTagged, isTrue);
    expect(uploaded.summary, 'Mildly Dirty · Glass');

    // Photos from before v1.8.25 have no tags.
    final old = PhotoTags.fromJson({'storage_path': 'x', 'photo_number': 1});
    expect(old.isTagged, isFalse);
    expect(old.summary, '');
    expect(PhotoTags.fromJson(null).isTagged, isFalse);
  });
}
