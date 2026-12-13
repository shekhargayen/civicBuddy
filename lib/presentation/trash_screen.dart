import 'package:flutter/material.dart';

import '../services/trash_service.dart';
import '../theme/app_theme.dart';
import 'widgets/ui_kit.dart';

/// Deleted surveys from this phone, kept for 30 days: restore one, delete it
/// for good, or empty the whole trash.
class TrashScreen extends StatefulWidget {
  const TrashScreen({super.key});

  @override
  State<TrashScreen> createState() => _TrashScreenState();
}

class _TrashScreenState extends State<TrashScreen> {
  List<TrashItem>? _items;

  // Surveys being restored or deleted (show a spinner, block double taps).
  final Set<String> _busy = {};

  bool _emptying = false;

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final items = await TrashService.list();
    if (mounted) setState(() => _items = items);
  }

  String _key(TrashItem item) => '${item.kind.name}-${item.surveyId}';

  String _error(Object e) => e.toString().replaceFirst('Exception: ', '');

  static String _whereTo(TrashKind kind) => switch (kind) {
    TrashKind.draft => 'Drafts',
    TrashKind.queued => 'the Upload queue',
    TrashKind.uploaded => 'My surveys',
  };

  Future<void> _restore(TrashItem item) async {
    setState(() => _busy.add(_key(item)));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await TrashService.restore(item);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Restored ${item.surveyId} to ${_whereTo(item.kind)}.'),
        ),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not restore: ${_error(e)}'),
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(_key(item)));
      await _reload();
    }
  }

  Future<void> _deleteForever(TrashItem item) async {
    final confirmed = await confirmAction(
      context,
      icon: Icons.delete_forever_outlined,
      title: 'Delete for good?',
      message:
          '${item.surveyId}\n\nThis permanently deletes the survey and its '
          'photos. It cannot be restored afterwards.',
      confirmLabel: 'Delete forever',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _busy.add(_key(item)));
    final messenger = ScaffoldMessenger.of(context);
    try {
      await TrashService.deleteForever(item);
      messenger.showSnackBar(
        SnackBar(content: Text('Deleted ${item.surveyId} for good.')),
      );
    } catch (e) {
      messenger.showSnackBar(
        SnackBar(
          content: Text('Could not delete: ${_error(e)}'),
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _busy.remove(_key(item)));
      await _reload();
    }
  }

  Future<void> _empty() async {
    final items = _items ?? const [];
    if (items.isEmpty) return;
    final confirmed = await confirmAction(
      context,
      icon: Icons.delete_sweep_outlined,
      title: 'Empty Trash?',
      message:
          'This permanently deletes ${plural(items.length, 'survey')} and '
          'their photos. They cannot be restored afterwards.',
      confirmLabel: 'Empty Trash',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _emptying = true);
    final messenger = ScaffoldMessenger.of(context);
    final failed = await TrashService.empty(items);
    if (!mounted) return;
    setState(() => _emptying = false);
    messenger.showSnackBar(
      SnackBar(
        content: Text(
          failed == 0
              ? 'Trash emptied.'
              : '${plural(failed, 'survey')} could not be deleted. Check your '
                    'internet connection and try again.',
        ),
      ),
    );
    await _reload();
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final items = _items;

    Widget body;
    if (items == null) {
      body = const Center(child: CircularProgressIndicator());
    } else if (items.isEmpty) {
      body = const EmptyState(
        icon: Icons.delete_outline_rounded,
        title: 'Trash is empty',
        message:
            'Deleted surveys stay here for 30 days, so you can restore one '
            'deleted by mistake.',
      );
    } else {
      body = RefreshIndicator(
        onRefresh: _reload,
        child: ListView(
          physics: const AlwaysScrollableScrollPhysics(
            parent: BouncingScrollPhysics(),
          ),
          padding: responsivePadding(context, horizontal: 16, top: 4),
          children: [
            FadeSlideIn(
              index: 0,
              child: Container(
                padding: const EdgeInsets.all(14),
                margin: const EdgeInsets.only(bottom: 14),
                decoration: BoxDecoration(
                  color: colors.surfaceContainerHighest.withValues(alpha: 0.6),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.info_outline_rounded,
                      color: colors.onSurfaceVariant,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        'Surveys are deleted for good after '
                        '${TrashService.keepFor.inDays} days. The Trash is '
                        'kept on this phone only.',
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
            for (final (i, item) in items.indexed)
              FadeSlideIn(
                index: i + 1,
                child: _TrashCard(
                  item: item,
                  busy: _busy.contains(_key(item)) || _emptying,
                  onRestore: () => _restore(item),
                  onDelete: () => _deleteForever(item),
                ),
              ),
          ],
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Trash'),
        actions: [
          if (items != null && items.isNotEmpty)
            TextButton.icon(
              onPressed: _emptying ? null : _empty,
              icon: _emptying
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.delete_sweep_outlined),
              label: const Text('Empty'),
              style: TextButton.styleFrom(foregroundColor: colors.error),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: AnimatedSwitcher(duration: AppTheme.medium, child: body),
    );
  }
}

class _TrashCard extends StatelessWidget {
  const _TrashCard({
    required this.item,
    required this.busy,
    required this.onRestore,
    required this.onDelete,
  });

  final TrashItem item;

  final bool busy;

  final VoidCallback onRestore;

  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final counts = item.counts;
    final days = item.daysLeft;

    final (label, icon, color) = switch (item.kind) {
      TrashKind.draft => ('Draft', Icons.edit_note_rounded, AppTheme.mild),
      TrashKind.queued => (
        'Upload queue',
        Icons.cloud_upload_outlined,
        AppTheme.info,
      ),
      TrashKind.uploaded => (
        'Uploaded',
        Icons.cloud_done_outlined,
        AppTheme.clean,
      ),
    };

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 14, 16, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(icon, color: color, size: 42),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.surveyId,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 15,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Deleted ${friendlyDate(item.deletedAt)}',
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                StatusPill(label, color: color),
                StatusPill(
                  plural(counts.points, 'point'),
                  color: colors.onSurfaceVariant,
                  icon: Icons.place_outlined,
                ),
                StatusPill(
                  plural(counts.photos, 'photo'),
                  color: colors.onSurfaceVariant,
                  icon: Icons.photo_outlined,
                ),
                if (counts.interviews > 0)
                  StatusPill(
                    plural(counts.interviews, 'interview'),
                    color: colors.onSurfaceVariant,
                    icon: Icons.record_voice_over_outlined,
                  ),
                StatusPill(
                  days <= 1 ? 'Deleted for good soon' : '$days days left',
                  color: days <= 3 ? colors.error : colors.onSurfaceVariant,
                  icon: Icons.timer_outlined,
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: busy ? null : onDelete,
                    icon: const Icon(Icons.delete_forever_outlined),
                    label: const Text('Delete', maxLines: 1),
                    style: OutlinedButton.styleFrom(
                      foregroundColor: colors.error,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: busy ? null : onRestore,
                    icon: busy
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.restore_rounded),
                    label: const Text('Restore', maxLines: 1),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
