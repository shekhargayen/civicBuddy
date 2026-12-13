import 'package:flutter/foundation.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'update_service.dart';

/// One message in the Home bell.
class AppNotification {
  const AppNotification({
    required this.id,
    required this.title,
    required this.summary,
    required this.note,
    required this.isUpdate,
  });

  /// Stays the same for the same message, to remember that it was read.
  final String id;

  final String title;

  /// One line shown before the message is opened.
  final String summary;

  /// The release the message is about.
  final ReleaseNote note;

  /// A newer version than the installed one is out.
  final bool isUpdate;
}

/// The Home bell: tells the user when a new version is out (and, after
/// they update, what changed). A message counts as unread until it is
/// opened; once read it is cleared from the list when the bell's sheet
/// closes. Read ones are remembered on the phone.
class AppNotifications {
  static const String _readKey = 'read_notifications';

  static final ValueNotifier<List<AppNotification>> items = ValueNotifier([]);

  static final ValueNotifier<int> unread = ValueNotifier(0);

  static Set<String> _read = {};

  static bool _loading = false;

  /// Reads the latest release from GitHub. Safe to call often: the release
  /// list is cached for a few minutes.
  static Future<void> refresh() async {
    if (_loading) return;
    _loading = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      _read = (prefs.getStringList(_readKey) ?? const []).toSet();

      final current = (await PackageInfo.fromPlatform()).version.trim();
      final note = await UpdateService.latestReleaseNote();
      if (note == null) return; // offline: keep what was shown

      final isUpdate = UpdateService.isNewer(note.version, current);
      final message = AppNotification(
        id: '${isUpdate ? 'update' : 'whats-new'}-${note.version}',
        title: isUpdate
            ? 'New version ${note.version} is available'
            : 'What’s new in version ${note.version}',
        summary: isUpdate
            ? (UpdateService.isSupported
                  ? 'Tap to see what changed and update.'
                  : 'Tap to see what changed.')
            : 'You are on the latest version. See what changed.',
        note: note,
        isUpdate: isUpdate,
      );
      // Already read: cleared, so not shown again.
      items.value = _read.contains(message.id) ? [] : [message];
      _count();
    } catch (_) {
      // Shown again on the next refresh.
    } finally {
      _loading = false;
    }
  }

  static bool isRead(AppNotification n) => _read.contains(n.id);

  static Future<void> markRead(AppNotification n) async {
    if (!_read.add(n.id)) return;
    _count();
    // Keep only the last few ids.
    final list = _read.toList();
    final keep = list.length > 20 ? list.sublist(list.length - 20) : list;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_readKey, keep);
  }

  /// Removes the messages that have been read (when the sheet closes).
  static void clearRead() {
    items.value = [
      for (final n in items.value)
        if (!_read.contains(n.id)) n,
    ];
  }

  /// Marks every message read and removes them all.
  static Future<void> clearAll() async {
    for (final n in items.value.toList()) {
      await markRead(n);
    }
    items.value = [];
    _count();
  }

  static void _count() {
    unread.value = items.value.where((n) => !_read.contains(n.id)).length;
  }
}
