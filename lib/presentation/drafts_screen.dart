import 'package:flutter/material.dart';

import '../services/auth_service.dart';
import '../services/draft_service.dart';
import '../services/trash_service.dart';
import '../theme/app_theme.dart';
import 'start_survey_screen.dart';
import 'widgets/ui_kit.dart';

/// Unfinished surveys saved on this phone: continue or delete them.
class DraftsScreen extends StatefulWidget {
  const DraftsScreen({super.key});

  @override
  State<DraftsScreen> createState() => _DraftsScreenState();
}

class _DraftsScreenState extends State<DraftsScreen> {
  late Future<List<Map<String, dynamic>>> _draftsFuture = _load();

  Future<List<Map<String, dynamic>>> _load() {
    final userId = AuthService.getCurrentUser()?.id;
    if (userId == null) return Future.value(const []);
    return DraftService.list(userId);
  }

  // Block body: an arrow would return the Future, which setState rejects.
  void _reload() {
    setState(() {
      _draftsFuture = _load();
    });
  }

  ({int points, int photos, int interviews}) _counts(
    Map<String, dynamic> draft,
  ) {
    final points = draft['points'] is List ? draft['points'] as List : [];
    final photos = points.fold<int>(
      0,
      (sum, p) =>
          sum +
          (p is Map && p['photos'] is List ? p['photos'].length as int : 0),
    );
    final interviews = draft['interviews'] is List
        ? (draft['interviews'] as List).length
        : 0;
    return (points: points.length, photos: photos, interviews: interviews);
  }

  String _plural(int count, String word) =>
      '$count $word${count == 1 ? '' : 's'}';

  /// Opens [draft] in the survey screen (an empty map starts a new one).
  Future<void> _continue(Map<String, dynamic> draft) async {
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => StartSurveyScreen(draft: draft.isEmpty ? null : draft),
      ),
    );
    if (mounted) _reload();
  }

  /// Asks, then deletes. Returns whether it was deleted.
  Future<bool> _delete(Map<String, dynamic> draft) async {
    final id = draft['survey_id']?.toString() ?? 'this draft';
    final counts = _counts(draft);

    final confirmed = await confirmAction(
      context,
      icon: Icons.delete_outline_rounded,
      title: 'Move draft to Trash?',
      message:
          '$id\n\nIts ${_plural(counts.points, 'point')}, '
          '${_plural(counts.photos, 'photo')} and '
          '${_plural(counts.interviews, 'interview')} go to the Trash. '
          'You can restore it from Home › Trash for '
          '${TrashService.keepFor.inDays} days.',
      confirmLabel: 'Move to Trash',
      destructive: true,
    );

    if (!confirmed) return false;

    final surveyId = draft['survey_id'].toString();
    await TrashService.addLocal(surveyId, queued: false);

    if (!mounted) return true;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Moved draft $id to Trash.'),
        // With an action, a SnackBar stays until tapped unless
        // persist is false: Undo disappears by itself after 5 s.
        duration: const Duration(seconds: 5),
        persist: false,
        action: SnackBarAction(
          label: 'Undo',
          onPressed: () async {
            await TrashService.undo(TrashKind.draft, surveyId);
            if (mounted) _reload();
          },
        ),
      ),
    );
    _reload();
    return true;
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(title: const Text('Drafts')),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _draftsFuture,
        builder: (context, snapshot) {
          final Widget child;
          if (snapshot.connectionState == ConnectionState.waiting &&
              !snapshot.hasData) {
            child = const Center(
              key: ValueKey('loading'),
              child: CircularProgressIndicator(),
            );
          } else if ((snapshot.data ?? const []).isEmpty) {
            child = EmptyState(
              key: const ValueKey('empty'),
              icon: Icons.edit_note_rounded,
              title: 'No drafts',
              message:
                  'Surveys you leave before submitting are saved here '
                  'automatically.',
              actionLabel: 'Start a survey',
              actionIcon: Icons.add_location_alt_rounded,
              onAction: () => _continue(const {}),
            );
          } else {
            final drafts = snapshot.data!;
            child = ListView.separated(
              key: const ValueKey('list'),
              physics: const BouncingScrollPhysics(),
              padding: responsivePadding(context),
              itemCount: drafts.length + 1,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (context, index) {
                if (index == 0) {
                  return Text(
                    'Unfinished surveys are kept on this phone until you '
                    'submit or delete them. Swipe left to delete.',
                    style: TextStyle(color: colors.onSurfaceVariant),
                  );
                }
                final draft = drafts[index - 1];
                return FadeSlideIn(
                  index: index,
                  child: Dismissible(
                    key: ValueKey(draft['survey_id']),
                    direction: DismissDirection.endToStart,
                    confirmDismiss: (_) => _delete(draft),
                    background: Container(
                      alignment: Alignment.centerRight,
                      padding: const EdgeInsets.only(right: 24),
                      decoration: BoxDecoration(
                        color: colors.errorContainer,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Icon(
                        Icons.delete_outline_rounded,
                        color: colors.error,
                      ),
                    ),
                    child: _DraftCard(
                      draft: draft,
                      counts: _counts(draft),
                      edited: friendlyDate(draft['updated_at']),
                      onContinue: () => _continue(draft),
                      onDelete: () => _delete(draft),
                    ),
                  ),
                );
              },
            );
          }
          return AnimatedSwitcher(duration: AppTheme.medium, child: child);
        },
      ),
    );
  }
}

class _DraftCard extends StatelessWidget {
  const _DraftCard({
    required this.draft,
    required this.counts,
    required this.edited,
    required this.onContinue,
    required this.onDelete,
  });

  final Map<String, dynamic> draft;
  final ({int points, int photos, int interviews}) counts;
  final String edited;
  final VoidCallback onContinue;
  final VoidCallback onDelete;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onContinue,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 14, 8, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const IconBadge(Icons.edit_note_rounded),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          draft['survey_id']?.toString() ?? 'Draft',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontWeight: FontWeight.w800,
                            fontSize: 15,
                          ),
                        ),
                        Text(
                          'Edited $edited',
                          style: TextStyle(
                            color: colors.onSurfaceVariant,
                            fontSize: 12.5,
                          ),
                        ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: 'Delete draft',
                    color: colors.error,
                    onPressed: onDelete,
                    icon: const Icon(Icons.delete_outline_rounded),
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: Row(
                  children: [
                    Expanded(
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
                        ],
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton.tonal(
                      style: FilledButton.styleFrom(
                        minimumSize: const Size(0, 40),
                        padding: const EdgeInsets.symmetric(horizontal: 14),
                      ),
                      onPressed: onContinue,
                      child: const Text('Continue'),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
