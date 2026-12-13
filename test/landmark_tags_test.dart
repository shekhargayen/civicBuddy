import 'package:flutter_test/flutter_test.dart';
import 'package:my_app/services/landmark_tags.dart';

void main() {
  test('round-trips through JSON and summarises', () {
    final tags = LandmarkTags(
      name: ' 8B bus stand ',
      type: 'Bus stop',
      garbageTypes: ['Plastic', 'Paper'],
      cleanliness: 'Mildly Dirty',
    );
    final back = LandmarkTags.fromJson(tags.toJson());
    expect(back.name, '8B bus stand');
    expect(back.type, 'Bus stop');
    expect(back.garbageTypes, ['Plastic', 'Paper']);
    expect(back.cleanliness, 'Mildly Dirty');
    expect(
      back.summary,
      '8B bus stand · Bus stop · Mildly Dirty · Plastic, Paper',
    );
  });

  test('reads an uploaded landmark entry and tolerates missing tags', () {
    final uploaded = LandmarkTags.fromJson({
      'storage_path': 'u/SUR-1/point_1/landmark_1.jpg',
      'landmark_number': 1,
      'type': 'Market',
    });
    expect(uploaded.isTagged, isTrue);
    expect(uploaded.summary, 'Market');

    expect(LandmarkTags.fromJson({'storage_path': 'x'}).isTagged, isFalse);
    expect(LandmarkTags.fromJson(null).summary, '');
  });
}
