import 'package:flutter/material.dart';

import '../services/app_notifications.dart';
import '../services/update_service.dart';
import '../theme/app_theme.dart';
import 'update_dialog.dart';
import 'widgets/release_notes.dart';
import 'widgets/ui_kit.dart';

/// The Home bell with the number of unread messages.
class NotificationBell extends StatelessWidget {
  const NotificationBell({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: AppNotifications.unread,
      builder: (context, unread, _) => IconButton(
        tooltip: unread == 0
            ? 'Notifications'
            : '$unread new notification${unread == 1 ? '' : 's'}',
        onPressed: () => showNotificationsSheet(context),
        icon: Badge(
          isLabelVisible: unread > 0,
          label: Text('$unread'),
          child: Icon(
            unread > 0
                ? Icons.notifications_active_outlined
                : Icons.notifications_none_rounded,
          ),
        ),
      ),
    );
  }
}

/// Lists the messages; tapping one opens it in full.
Future<void> showNotificationsSheet(BuildContext context) {
  return showModalBottomSheet<void>(
    context: context,
    useRootNavigator: true,
    isScrollControlled: true,
    showDragHandle: true,
    // Home's context: still mounted after the sheet closes.
    builder: (_) => _NotificationsSheet(
      onUpdate: () => checkForAppUpdate(context, manual: true),
    ),
    // Messages the user opened are cleared once they close the sheet.
  ).whenComplete(AppNotifications.clearRead);
}

class _NotificationsSheet extends StatefulWidget {
  const _NotificationsSheet({required this.onUpdate});

  final VoidCallback onUpdate;

  @override
  State<_NotificationsSheet> createState() => _NotificationsSheetState();
}

class _NotificationsSheetState extends State<_NotificationsSheet> {
  bool _loading = false;

  // The message shown in full, if any.
  String? _openId;

  @override
  void initState() {
    super.initState();
    if (AppNotifications.items.value.isEmpty) _reload();
  }

  Future<void> _reload() async {
    setState(() => _loading = true);
    await AppNotifications.refresh();
    if (mounted) setState(() => _loading = false);
  }

  void _toggle(AppNotification n) {
    setState(() => _openId = _openId == n.id ? null : n.id);
    AppNotifications.markRead(n);
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final maxHeight = MediaQuery.sizeOf(context).height * 0.8;

    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: ValueListenableBuilder<List<AppNotification>>(
        valueListenable: AppNotifications.items,
        builder: (context, items, _) => ListView(
          shrinkWrap: true,
          padding: EdgeInsets.fromLTRB(
            20,
            0,
            20,
            20 + MediaQuery.paddingOf(context).bottom,
          ),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Notifications',
                    style: Theme.of(context).textTheme.titleLarge,
                  ),
                ),
                if (items.isNotEmpty)
                  TextButton.icon(
                    onPressed: AppNotifications.clearAll,
                    icon: const Icon(Icons.done_all_rounded, size: 18),
                    label: const Text('Clear all'),
                  ),
              ],
            ),
            const SizedBox(height: 14),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 28),
                child: _loading
                    ? const Center(child: CircularProgressIndicator())
                    : Column(
                        children: [
                          Icon(
                            Icons.mark_email_read_outlined,
                            size: 40,
                            color: colors.onSurfaceVariant,
                          ),
                          const SizedBox(height: 10),
                          const Text(
                            'You’re all caught up',
                            style: TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            'New update news shows up here.',
                            textAlign: TextAlign.center,
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                          const SizedBox(height: 10),
                          TextButton.icon(
                            onPressed: _reload,
                            icon: const Icon(Icons.refresh_rounded),
                            label: const Text('Check again'),
                          ),
                        ],
                      ),
              )
            else
              for (final n in items)
                _NotificationCard(
                  notification: n,
                  open: _openId == n.id,
                  onTap: () => _toggle(n),
                  onUpdate: () {
                    Navigator.of(context).pop();
                    widget.onUpdate();
                  },
                ),
          ],
        ),
      ),
    );
  }
}

class _NotificationCard extends StatelessWidget {
  const _NotificationCard({
    required this.notification,
    required this.open,
    required this.onTap,
    required this.onUpdate,
  });

  final AppNotification notification;

  final bool open;

  final VoidCallback onTap;

  final VoidCallback onUpdate;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final n = notification;
    final unread = !AppNotifications.isRead(n);

    return Card(
      clipBehavior: Clip.antiAlias,
      color: unread ? colors.primaryContainer.withValues(alpha: 0.45) : null,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(14),
          child: AnimatedSize(
            duration: AppTheme.medium,
            curve: AppTheme.curve,
            alignment: Alignment.topCenter,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    IconBadge(
                      n.isUpdate
                          ? Icons.system_update_outlined
                          : Icons.auto_awesome_outlined,
                      size: 42,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            n.title,
                            style: const TextStyle(
                              fontWeight: FontWeight.w800,
                              fontSize: 15,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            n.summary,
                            style: TextStyle(
                              fontSize: 13,
                              color: colors.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (unread)
                      Container(
                        margin: const EdgeInsets.only(top: 6, left: 8),
                        width: 9,
                        height: 9,
                        decoration: BoxDecoration(
                          color: colors.error,
                          shape: BoxShape.circle,
                        ),
                      ),
                    AnimatedRotation(
                      turns: open ? 0.5 : 0,
                      duration: AppTheme.medium,
                      child: Icon(
                        Icons.expand_more_rounded,
                        color: colors.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
                if (open) ...[
                  const Divider(height: 24),
                  ReleaseNotesView(n.note),
                  if (n.isUpdate && UpdateService.isSupported) ...[
                    const SizedBox(height: 8),
                    SizedBox(
                      width: double.infinity,
                      child: FilledButton.icon(
                        onPressed: onUpdate,
                        icon: const Icon(Icons.download_rounded),
                        label: const Text('Update now'),
                      ),
                    ),
                  ],
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
