import 'package:flutter/material.dart';

import '../services/survey_uploader.dart';
import '../services/trash_service.dart';
import '../services/upload_queue.dart';
import '../theme/app_theme.dart';
import 'upload_progress_view.dart';
import 'widgets/ui_kit.dart';

/// Finished surveys waiting to be uploaded: select some to upload or
/// delete, or delete one with its own button.
class UploadQueueScreen extends StatefulWidget {
  const UploadQueueScreen({super.key});

  @override
  State<UploadQueueScreen> createState() => _UploadQueueScreenState();
}

class _UploadQueueScreenState extends State<UploadQueueScreen> {
  List<Map<String, dynamic>>? _queued;

  final Set<String> _selected = {};

  bool _uploading = false;

  @override
  void initState() {
    super.initState();
    _load();
    // Reload when a survey is uploaded (also automatically, on Wi-Fi).
    UploadQueue.changes.addListener(_load);
  }

  @override
  void dispose() {
    UploadQueue.changes.removeListener(_load);
    super.dispose();
  }

  Future<void> _load() async {
    final queued = await UploadQueue.list();
    if (!mounted) return;
    setState(() {
      _queued = queued;
      // Forget selections of surveys that are gone.
      _selected.retainAll(queued.map(_idOf));
    });
  }

  static String _idOf(Map<String, dynamic> entry) =>
      entry['survey_id'].toString();

  static Map<String, dynamic> _submissionOf(Map<String, dynamic> entry) =>
      entry['submission'] is Map
      ? Map<String, dynamic>.from(entry['submission'] as Map)
      : const {};

  ({int points, int photos, int interviews}) _counts(
    Map<String, dynamic> entry,
  ) {
    final submission = _submissionOf(entry);
    final points = submission['points'] is List
        ? submission['points'] as List
        : const [];
    final photos = points.fold<int>(
      0,
      (sum, p) =>
          sum +
          (p is Map && p['photo_paths'] is List
              ? (p['photo_paths'] as List).length
              : 0),
    );
    final interviews = submission['citizens'] is List
        ? (submission['citizens'] as List).length
        : 0;
    return (points: points.length, photos: photos, interviews: interviews);
  }

  String _plural(int count, String word) =>
      '$count $word${count == 1 ? '' : 's'}';

  void _toggle(String id) {
    setState(() {
      if (!_selected.remove(id)) _selected.add(id);
    });
  }

  void _toggleAll() {
    final ids = (_queued ?? const []).map(_idOf);
    setState(() {
      if (_selected.length == ids.length) {
        _selected.clear();
      } else {
        _selected.addAll(ids);
      }
    });
  }

  Future<void> _uploadSelected() async {
    final ids = (_queued ?? const [])
        .map(_idOf)
        .where(_selected.contains)
        .toList();
    if (ids.isEmpty) return;

    final messenger = ScaffoldMessenger.of(context);

    if (await UploadQueue.checkNetwork() == NetworkStatus.offline) {
      messenger.showSnackBar(
        const SnackBar(
          content: Text(
            'No internet connection. Try again when you are online.',
          ),
        ),
      );
      return;
    }

    setState(() => _uploading = true);
    final errors = await UploadQueue.upload(ids);
    if (!mounted) return;
    setState(() {
      _uploading = false;
      _selected.clear();
    });

    final uploaded = ids.length - errors.length;
    messenger.showSnackBar(
      SnackBar(
        duration: Duration(seconds: errors.isEmpty ? 4 : 8),
        content: Text(
          errors.isEmpty
              ? 'Uploaded ${_plural(uploaded, 'survey')}.'
              : 'Uploaded ${_plural(uploaded, 'survey')}; '
                    '${errors.length} failed and stay in the queue.\n'
                    '${errors.first}',
        ),
      ),
    );
  }

  Future<void> _delete(List<String> ids) async {
    if (ids.isEmpty || _uploading) return;

    final confirmed = await confirmAction(
      context,
      icon: Icons.delete_outline_rounded,
      title: ids.length == 1
          ? 'Move queued survey to Trash?'
          : 'Move ${ids.length} queued surveys to Trash?',
      message:
          '${ids.length == 1 ? ids.first : _plural(ids.length, 'survey')}'
          '\n\nThe survey data and photos go to the Trash. You can '
          'restore them from Home › Trash for '
          '${TrashService.keepFor.inDays} days.',
      confirmLabel: 'Move to Trash',
      destructive: true,
    );

    if (!confirmed || _uploading) return;

    await UploadQueue.delete(ids);
    if (!mounted) return;
    setState(() => _selected.removeAll(ids));
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          ids.length == 1
              ? 'Moved ${ids.first} to Trash.'
              : 'Moved ${_plural(ids.length, 'survey')} to Trash.',
        ),
        // With an action, a SnackBar stays until tapped unless
        // persist is false: Undo disappears by itself after 5 s.
        duration: const Duration(seconds: 5),
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            for (final id in ids) {
              await TrashService.undo(TrashKind.queued, id);
            }
          },
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final queued = _queued;
    final allSelected =
        queued != null &&
        queued.isNotEmpty &&
        _selected.length == queued.length;

    final Widget body;
    if (queued == null) {
      body = const Center(
        key: ValueKey('loading'),
        child: CircularProgressIndicator(),
      );
    } else if (queued.isEmpty) {
      body = const EmptyState(
        key: ValueKey('empty'),
        icon: Icons.cloud_done_outlined,
        title: 'All uploaded',
        message:
            'Surveys finished without internet, or saved to the queue at '
            'submit, wait here until you select and upload them.',
      );
    } else {
      body = ValueListenableBuilder<SurveyUploader?>(
        key: const ValueKey('list'),
        valueListenable: UploadQueue.current,
        builder: (context, current, _) => ListView.separated(
          physics: const BouncingScrollPhysics(),
          padding: responsivePadding(context),
          itemCount: queued.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, index) {
            if (index == 0) return _StatusBanner(count: queued.length);

            final entry = queued[index - 1];
            final id = _idOf(entry);
            return FadeSlideIn(
              index: index,
              child: _QueueCard(
                id: id,
                finished: friendlyDate(_submissionOf(entry)['ended_at']),
                counts: _counts(entry),
                selected: _selected.contains(id),
                uploader: current?.surveyId == id ? current : null,
                onToggle: () => _toggle(id),
                // No deleting while surveys are uploading.
                onDelete: (_uploading || current != null)
                    ? null
                    : () => _delete([id]),
              ),
            );
          },
        ),
      );
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Upload queue'),
        actions: [
          if (queued != null && queued.isNotEmpty)
            TextButton.icon(
              onPressed: _toggleAll,
              icon: Icon(
                allSelected ? Icons.deselect : Icons.select_all_rounded,
              ),
              label: Text(allSelected ? 'Select none' : 'Select all'),
            ),
          const SizedBox(width: 4),
        ],
      ),
      body: AnimatedSwitcher(duration: AppTheme.medium, child: body),
      bottomNavigationBar: (queued == null || queued.isEmpty)
          ? null
          : BottomActionBar(
              children: [
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        style: OutlinedButton.styleFrom(
                          foregroundColor: colors.error,
                          side: BorderSide(
                            color: colors.error.withValues(alpha: 0.5),
                          ),
                        ),
                        // No deleting while surveys are uploading.
                        onPressed: (_selected.isEmpty || _uploading)
                            ? null
                            : () => _delete(_selected.toList()),
                        icon: const Icon(Icons.delete_outline_rounded),
                        label: Text('Delete (${_selected.length})'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: FilledButton.icon(
                        onPressed: (_selected.isEmpty || _uploading)
                            ? null
                            : _uploadSelected,
                        icon: _uploading
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Icons.cloud_upload_outlined),
                        label: Text(
                          _uploading
                              ? 'Uploading…'
                              : 'Upload (${_selected.length})',
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
    );
  }
}

class _StatusBanner extends StatelessWidget {
  const _StatusBanner({required this.count});

  final int count;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: colors.tertiaryContainer,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Row(
        children: [
          IconBadge(
            Icons.cloud_upload_outlined,
            color: colors.onTertiaryContainer,
            background: colors.tertiary.withValues(alpha: 0.18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${plural(count, 'survey')} waiting',
                  style: TextStyle(
                    fontWeight: FontWeight.w800,
                    color: colors.onTertiaryContainer,
                  ),
                ),
                Text(
                  'Select surveys and tap Upload. They go up one by one, '
                  'the oldest first.',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: colors.onTertiaryContainer.withValues(alpha: 0.85),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueCard extends StatelessWidget {
  const _QueueCard({
    required this.id,
    required this.finished,
    required this.counts,
    required this.selected,
    required this.uploader,
    required this.onToggle,
    this.onDelete,
  });

  final String id;
  final String finished;
  final ({int points, int photos, int interviews}) counts;
  final bool selected;
  final SurveyUploader? uploader;
  final VoidCallback onToggle;

  /// Null (button greyed out) while uploading.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final uploading = uploader != null;

    return AnimatedContainer(
      duration: AppTheme.fast,
      decoration: BoxDecoration(
        color: selected
            ? colors.primaryContainer.withValues(alpha: 0.55)
            : colors.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: selected ? colors.primary : colors.outlineVariant,
          width: selected ? 1.6 : 1,
        ),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          borderRadius: BorderRadius.circular(20),
          onTap: uploading ? null : onToggle,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(6, 10, 6, 12),
            child: Column(
              children: [
                Row(
                  children: [
                    Checkbox(
                      value: selected,
                      shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(6),
                      ),
                      onChanged: uploading ? null : (_) => onToggle(),
                    ),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            id,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w800),
                          ),
                          Text(
                            'Finished $finished',
                            style: TextStyle(
                              color: colors.onSurfaceVariant,
                              fontSize: 12.5,
                            ),
                          ),
                        ],
                      ),
                    ),
                    if (uploading)
                      const Padding(
                        padding: EdgeInsets.only(right: 8),
                        child: StatusPill(
                          'Uploading',
                          color: AppTheme.info,
                          icon: Icons.cloud_upload_outlined,
                        ),
                      )
                    else
                      IconButton(
                        tooltip: onDelete == null
                            ? 'Can’t delete while uploading'
                            : 'Delete this survey',
                        color: colors.error,
                        onPressed: onDelete,
                        icon: const Icon(Icons.delete_outline_rounded),
                      ),
                  ],
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(12, 6, 12, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        StatusPill(
                          plural(counts.points, 'point'),
                          color: colors.primary,
                          icon: Icons.location_on_outlined,
                        ),
                        StatusPill(
                          plural(counts.photos, 'photo'),
                          color: colors.primary,
                          icon: Icons.photo_outlined,
                        ),
                        StatusPill(
                          plural(counts.interviews, 'interview'),
                          color: colors.primary,
                          icon: Icons.record_voice_over_outlined,
                        ),
                        if (!uploading)
                          const StatusPill(
                            'Queued',
                            color: AppTheme.mild,
                            icon: Icons.schedule_rounded,
                          ),
                      ],
                    ),
                  ),
                ),
                AnimatedSize(
                  duration: AppTheme.medium,
                  curve: AppTheme.curve,
                  child: uploading
                      ? Padding(
                          padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
                          child: UploadProgressView(uploader: uploader!),
                        )
                      : const SizedBox(width: double.infinity),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
