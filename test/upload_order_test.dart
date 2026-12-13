import 'package:flutter_test/flutter_test.dart';

import 'package:my_app/services/upload_queue.dart';

void main() {
  test('queued surveys upload oldest first, whatever the selection order', () {
    final queued = {
      'C': {
        'updated_at': '2026-12-13T10:30:00.000',
        'started_at': '2026-12-13T10:00:00.000',
      },
      'A': {
        'updated_at': '2026-12-12T09:00:00.000',
        'started_at': '2026-12-12T08:00:00.000',
      },
      'B': {
        'updated_at': '2026-12-13T10:30:00.000',
        'started_at': '2026-12-13T09:00:00.000',
      },
      'D': {
        'updated_at': '2026-12-13T18:45:00.000',
        'started_at': '2026-12-13T18:00:00.000',
      },
    };
    // As the queue screen lists them (newest first) and in a random pick.
    expect(UploadQueue.uploadOrder(['D', 'C', 'B', 'A'], queued), [
      'A',
      'B',
      'C',
      'D',
    ]);
    expect(UploadQueue.uploadOrder(['C', 'D', 'A'], queued), ['A', 'C', 'D']);
    // Same queue time: the survey started first goes first.
    expect(UploadQueue.uploadOrder(['C', 'B'], queued), ['B', 'C']);
    // Duplicates are uploaded once.
    expect(UploadQueue.uploadOrder(['D', 'A', 'D'], queued), ['A', 'D']);
  });
}
