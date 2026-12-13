import 'package:flutter/material.dart';

import '../services/app_notifications.dart';
import '../services/auth_service.dart';
import '../services/draft_service.dart';
import '../services/survey_service.dart';
import '../services/trash_service.dart';
import '../services/upload_queue.dart';
import '../theme/app_theme.dart';
import 'drafts_screen.dart';
import 'main_shell.dart';
import 'notifications_sheet.dart';
import 'start_survey_screen.dart';
import 'trash_screen.dart';
import 'upload_queue_screen.dart';
import 'widgets/ui_kit.dart';

/// Home tab: greeting, this month's numbers, the Start survey button, a
/// banner when surveys wait to upload, and shortcuts.
class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key, this.refresh});

  /// Bumped by [MainShell] when Home is shown again.
  final ValueNotifier<int>? refresh;

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

/// This month's totals of the signed-in user's submitted surveys.
class _MonthStats {
  const _MonthStats(this.surveys, this.points, this.photos);

  final int surveys;
  final int points;
  final int photos;
}

class _HomeScreenState extends State<HomeScreen> {
  final CurrentUser _user = CurrentUser.load();

  // Unfinished surveys saved on this phone.
  int _draftCount = 0;

  // Finished surveys waiting to be uploaded.
  int _queueCount = 0;

  // Deleted surveys that can still be restored.
  int _trashCount = 0;

  // Kept for the whole app session, so Home does not download the surveys
  // again every time it is shown (saves Supabase egress).
  static _MonthStats? _stats;
  static String? _statsUser;
  bool _statsLoading = false;

  @override
  void initState() {
    super.initState();
    _loadCounts();
    if (_statsUser != AuthService.getCurrentUser()?.id) _stats = null;
    if (_stats == null) _loadStats();
    UploadQueue.changes.addListener(_onQueueChanged);
    widget.refresh?.addListener(_loadCounts);
    TrashService.changes.addListener(_loadCounts);
    // A survey submitted or restored: this month's numbers change.
    SurveyService.changes.addListener(_loadStats);
    // Update news for the bell (cached, so cheap to repeat).
    AppNotifications.refresh();
  }

  @override
  void dispose() {
    UploadQueue.changes.removeListener(_onQueueChanged);
    widget.refresh?.removeListener(_loadCounts);
    TrashService.changes.removeListener(_loadCounts);
    SurveyService.changes.removeListener(_loadStats);
    super.dispose();
  }

  // Uploaded surveys reload the numbers via SurveyService.changes.
  void _onQueueChanged() => _loadCounts();

  Future<void> _loadCounts() async {
    final userId = AuthService.getCurrentUser()?.id;
    if (userId == null) return;

    final drafts = await DraftService.list(userId);
    final queued = await UploadQueue.list();
    final trash = await TrashService.list();
    if (mounted) {
      setState(() {
        _draftCount = drafts.length;
        _queueCount = queued.length;
        _trashCount = trash.length;
      });
    }
  }

  Future<void> _loadStats() async {
    if (_statsLoading) return;
    // No setState: this also runs from initState. The first build shows the
    // spinner anyway; later reloads keep the old numbers until done.
    _statsLoading = true;
    try {
      final rows = await SurveyService.getPreviousSurveys();
      final now = DateTime.now();
      var surveys = 0, points = 0, photos = 0;
      for (final row in rows) {
        final date = DateTime.tryParse(
          '${row['ended_at'] ?? row['created_at'] ?? ''}',
        )?.toLocal();
        if (date == null || date.year != now.year || date.month != now.month) {
          continue;
        }
        surveys++;
        final data = row['survey_data'];
        final list = data is Map ? data['points'] : null;
        if (list is List) {
          points += list.length;
          for (final p in list) {
            if (p is Map && p['photos'] is List) {
              photos += (p['photos'] as List).length;
            }
          }
        }
      }
      _stats = _MonthStats(surveys, points, photos);
      _statsUser = AuthService.getCurrentUser()?.id;
    } catch (_) {
      // Offline: keep the old numbers (or show dashes).
    } finally {
      if (mounted) setState(() => _statsLoading = false);
    }
  }

  Future<void> _open(Widget screen) async {
    await Navigator.push(context, MaterialPageRoute(builder: (_) => screen));
    // A survey may have been saved to, resumed from or removed from Drafts,
    // or submitted.
    if (!mounted) return;
    _loadCounts();
    _loadStats();
  }

  void _goToTab(int tab) => MainShell.of(context)?.select(tab);

  String get _greeting {
    final hour = DateTime.now().hour;
    if (hour < 12) return 'Good morning';
    if (hour < 17) return 'Good afternoon';
    return 'Good evening';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final children = <Widget>[
      // Greeting
      Row(
        children: [
          const AppLogo(size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _greeting,
                  style: TextStyle(
                    color: colors.onSurfaceVariant,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  _user.firstName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: text.headlineSmall,
                ),
              ],
            ),
          ),
          const NotificationBell(),
          const SizedBox(width: 4),
          GestureDetector(
            onTap: () => _goToTab(MainShellState.profile),
            child: UserAvatar(user: _user, radius: 22),
          ),
        ],
      ),
      const SizedBox(height: 20),
      _StatsCard(
        stats: _stats,
        loading: _statsLoading && _stats == null,
        onStart: () => _open(const StartSurveyScreen()),
      ),
      AnimatedSize(
        duration: AppTheme.medium,
        curve: AppTheme.curve,
        child: _queueCount == 0
            ? const SizedBox(width: double.infinity)
            : Padding(
                padding: const EdgeInsets.only(top: 14),
                child: _QueueBanner(
                  count: _queueCount,
                  onTap: () => _open(const UploadQueueScreen()),
                ),
              ),
      ),
      const SizedBox(height: 24),
      const SectionLabel('Your workspace'),
      // Two rows of two; each row is as tall as its tallest tile, so large
      // fonts or narrow phones never overflow.
      for (final (i, row) in [
        [
          _WorkspaceTile(
            icon: Icons.edit_note_rounded,
            title: 'Drafts',
            subtitle: _draftCount == 0
                ? 'Unfinished surveys'
                : 'Continue editing',
            count: _draftCount,
            countColor: AppTheme.mild,
            onTap: () => _open(const DraftsScreen()),
          ),
          _WorkspaceTile(
            icon: Icons.cloud_upload_outlined,
            title: 'Upload queue',
            subtitle: _queueCount == 0 ? 'All uploaded' : 'Ready to upload',
            count: _queueCount,
            countColor: AppTheme.dirty,
            onTap: () => _open(const UploadQueueScreen()),
          ),
        ],
        [
          _WorkspaceTile(
            icon: Icons.map_outlined,
            title: 'Survey map',
            subtitle: 'All surveyed points',
            onTap: () => _goToTab(MainShellState.map),
          ),
          _WorkspaceTile(
            icon: Icons.history_rounded,
            title: 'My surveys',
            subtitle: 'Submitted history',
            onTap: () => _goToTab(MainShellState.surveys),
          ),
        ],
      ].indexed) ...[
        if (i > 0) const SizedBox(height: 12),
        IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: row[0]),
              const SizedBox(width: 12),
              Expanded(child: row[1]),
            ],
          ),
        ),
      ],
      const SizedBox(height: 12),
      _TrashTile(count: _trashCount, onTap: () => _open(const TrashScreen())),
      const SizedBox(height: 16),
      Center(
        child: Text(
          'Your work helps build cleaner communities 💚',
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5),
        ),
      ),
    ];

    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: RefreshIndicator(
          onRefresh: () async {
            await Future.wait([_loadCounts(), _loadStats()]);
          },
          child: ListView(
            physics: const AlwaysScrollableScrollPhysics(
              parent: BouncingScrollPhysics(),
            ),
            padding: responsivePadding(context, horizontal: 20),
            children: [
              for (final (i, child) in children.indexed)
                FadeSlideIn(index: i, child: child),
            ],
          ),
        ),
      ),
    );
  }
}

class _StatsCard extends StatelessWidget {
  const _StatsCard({
    required this.stats,
    required this.loading,
    required this.onStart,
  });

  final _MonthStats? stats;

  final bool loading;

  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;

    Widget number(int? value, String label) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          AnimatedSwitcher(
            duration: AppTheme.medium,
            child: loading
                ? const SizedBox(
                    key: ValueKey('loading'),
                    height: 34,
                    width: 34,
                    child: Padding(
                      padding: EdgeInsets.all(8),
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Colors.white70,
                      ),
                    ),
                  )
                : TweenAnimationBuilder<double>(
                    key: ValueKey('v$value'),
                    tween: Tween(begin: 0, end: (value ?? 0).toDouble()),
                    duration: const Duration(milliseconds: 900),
                    curve: AppTheme.curve,
                    builder: (context, v, _) => Text(
                      value == null ? '—' : '${v.round()}',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 28,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                  ),
          ),
          Text(
            label,
            style: const TextStyle(
              color: Colors.white70,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ],
      ),
    );

    return Container(
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 20),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: dark
              ? const [Color(0xFF235E3A), Color(0xFF123222)]
              : const [Color(0xFF2E8A50), Color(0xFF174B2B)],
        ),
        boxShadow: [
          BoxShadow(
            color: AppTheme.green.withValues(alpha: dark ? 0.15 : 0.28),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Row(
            children: [
              Icon(Icons.insights_rounded, color: Colors.white70, size: 18),
              SizedBox(width: 6),
              Text(
                'This month',
                style: TextStyle(
                  color: Colors.white70,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              number(stats?.surveys, 'Surveys'),
              number(stats?.points, 'Points'),
              number(stats?.photos, 'Photos'),
            ],
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: const Color(0xFF174B2B),
              ),
              onPressed: onStart,
              icon: const Icon(Icons.add_location_alt_rounded),
              label: const Text('Start new survey'),
            ),
          ),
        ],
      ),
    );
  }
}

class _QueueBanner extends StatelessWidget {
  const _QueueBanner({required this.count, required this.onTap});

  final int count;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      child: Container(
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
                    '${plural(count, 'survey')} waiting to upload',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      color: colors.onTertiaryContainer,
                    ),
                  ),
                  Text(
                    'Open the queue to upload them',
                    style: TextStyle(
                      fontSize: 12.5,
                      color: colors.onTertiaryContainer.withValues(alpha: 0.8),
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: colors.onTertiaryContainer,
            ),
          ],
        ),
      ),
    );
  }
}

class _WorkspaceTile extends StatelessWidget {
  const _WorkspaceTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
    this.count = 0,
    this.countColor,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;
  final int count;
  final Color? countColor;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      child: Ink(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.outlineVariant),
        ),
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconBadge(icon),
                const Spacer(),
                AnimatedScale(
                  scale: count > 0 ? 1 : 0,
                  duration: AppTheme.medium,
                  curve: Curves.easeOutBack,
                  child: Container(
                    constraints: const BoxConstraints(minWidth: 24),
                    height: 24,
                    padding: const EdgeInsets.symmetric(horizontal: 7),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: countColor ?? colors.error,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(
                      '$count',
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),
            Text(
              title,
              style: const TextStyle(
                fontWeight: FontWeight.w800,
                fontSize: 15.5,
              ),
            ),
            const SizedBox(height: 2),
            Text(
              subtitle,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12.5),
            ),
          ],
        ),
      ),
    );
  }
}

/// Full-width Workspace row that opens the Trash.
class _TrashTile extends StatelessWidget {
  const _TrashTile({required this.count, required this.onTap});

  final int count;

  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Pressable(
      onTap: onTap,
      child: Ink(
        decoration: BoxDecoration(
          color: colors.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: colors.outlineVariant),
        ),
        padding: const EdgeInsets.fromLTRB(16, 14, 12, 14),
        child: Row(
          children: [
            const IconBadge(Icons.delete_outline_rounded),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Trash',
                    style: TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 15.5,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    count == 0
                        ? 'Deleted surveys · kept 30 days'
                        : '${plural(count, 'survey')} you can restore',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: colors.onSurfaceVariant,
                      fontSize: 12.5,
                    ),
                  ),
                ],
              ),
            ),
            if (count > 0)
              Container(
                constraints: const BoxConstraints(minWidth: 24),
                height: 24,
                padding: const EdgeInsets.symmetric(horizontal: 7),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  color: colors.onSurfaceVariant,
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Text(
                  '$count',
                  style: TextStyle(
                    color: colors.surface,
                    fontSize: 12,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            Icon(Icons.chevron_right_rounded, color: colors.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}
