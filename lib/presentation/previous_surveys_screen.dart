import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';

import '../services/landmark_tags.dart';
import '../services/photo_cache.dart';
import '../services/photo_tags.dart';
import '../services/survey_service.dart';
import '../services/trash_service.dart';
import '../theme/app_theme.dart';
import 'widgets/ui_kit.dart';

class PreviousSurveysScreen extends StatefulWidget {
  const PreviousSurveysScreen({super.key});

  /// How many times the list was downloaded (for tests).
  @visibleForTesting
  static int debugLoads = 0;

  @override
  State<PreviousSurveysScreen> createState() => _PreviousSurveysScreenState();
}

class _PreviousSurveysScreenState extends State<PreviousSurveysScreen> {
  late Future<List<Map<String, dynamic>>> _surveysFuture;

  @override
  void initState() {
    super.initState();

    _loadSurveys();
    SurveyService.changes.addListener(_onSurveysChanged);
  }

  @override
  void dispose() {
    SurveyService.changes.removeListener(_onSurveysChanged);
    super.dispose();
  }

  // A survey was submitted or restored since the list was loaded.
  bool _stale = false;

  // Reload now if this tab is on screen, otherwise when it is opened next
  // (the shell pauses hidden tabs with TickerMode). Only after a change, so
  // opening the tab does not download the surveys every time.
  void _onSurveysChanged() {
    if (!mounted) return;
    if (TickerMode.valuesOf(context).enabled) {
      _stale = false;
      _refresh();
    } else {
      _stale = true;
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // Also registers for TickerMode changes, i.e. this tab being shown.
    if (TickerMode.valuesOf(context).enabled && _stale) {
      _stale = false;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _refresh();
      });
    }
  }

  void _loadSurveys() {
    PreviousSurveysScreen.debugLoads++;
    _surveysFuture = SurveyService.getPreviousSurveys();
  }

  Future<void> _refresh() async {
    setState(_loadSurveys);

    try {
      await _surveysFuture;
    } catch (_) {
      // Shown by the list's FutureBuilder; here only the pull-to-refresh
      // spinner waits for it.
    }
  }

  // Row ids being deleted (show a spinner) or already deleted (hidden
  // without reloading the whole list).
  final Set<Object?> _deletingIds = {};

  final Set<Object?> _deletedIds = {};

  int _interviewCount(Map<String, dynamic> survey) {
    final data = survey['survey_data'];

    if (data is! Map) return 0;

    if (data['citizens'] is List) return (data['citizens'] as List).length;

    return data['citizen'] is Map ? 1 : 0;
  }

  Future<void> _deleteSurvey(Map<String, dynamic> survey) async {
    final id = survey['survey_id']?.toString() ?? 'this survey';
    final points = _pointCount(survey);
    final photos = _photoCount(survey);
    final interviews = _interviewCount(survey);

    final confirmed = await confirmAction(
      context,
      icon: Icons.delete_outline_rounded,
      title: 'Move survey to Trash?',
      message:
          '$id\n\nIts $points point(s), $photos photo(s) and '
          '$interviews citizen interview(s) are removed from the map and '
          'your history. You can restore it from Home › Trash on this '
          'phone for ${TrashService.keepFor.inDays} days.',
      confirmLabel: 'Move to Trash',
      destructive: true,
    );

    if (!confirmed || !mounted) return;

    setState(() => _deletingIds.add(survey['id']));

    try {
      await SurveyService.trashSurvey(survey);

      if (!mounted) return;

      setState(() => _deletedIds.add(survey['id']));

      final messenger = ScaffoldMessenger.of(context);
      messenger.showSnackBar(
        SnackBar(
          content: Text('Moved $id to Trash.'),
          // With an action, a SnackBar stays until tapped unless
          // persist is false: Undo disappears by itself after 5 s.
          duration: const Duration(seconds: 5),
          persist: false,
          action: SnackBarAction(
            label: 'Undo',
            onPressed: () async {
              try {
                await TrashService.undo(
                  TrashKind.uploaded,
                  survey['survey_id']?.toString() ?? '${survey['id']}',
                );
              } catch (e) {
                messenger.showSnackBar(
                  SnackBar(
                    content: Text(
                      'Could not restore: '
                      '${e.toString().replaceFirst('Exception: ', '')}',
                    ),
                  ),
                );
              }
            },
          ),
        ),
      );
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(e.toString().replaceFirst('Exception: ', '')),
          duration: const Duration(seconds: 6),
        ),
      );
    } finally {
      if (mounted) setState(() => _deletingIds.remove(survey['id']));
    }
  }

  int _pointCount(Map<String, dynamic> survey) {
    final data = survey['survey_data'];

    if (data is! Map) return 0;

    final points = data['points'];

    return points is List ? points.length : 0;
  }

  int _photoCount(Map<String, dynamic> survey) {
    final data = survey['survey_data'];

    if (data is! Map || data['points'] is! List) return 0;

    var count = 0;

    for (final point in data['points'] as List) {
      if (point is Map && point['photos'] is List) {
        count += (point['photos'] as List).length;
      }
    }

    return count;
  }

  // Search text and quick filter of the list.
  String _query = '';

  // 0 = all, 1 = last 7 days, 2 = this month, 3 = very dirty.
  int _filter = 0;

  DateTime? _dateOf(Map<String, dynamic> survey) =>
      DateTime.tryParse('${survey['started_at'] ?? survey['created_at'] ?? ''}')
          ?.toLocal();

  List<Map<String, dynamic>> _pointsOf(Map<String, dynamic> survey) {
    final data = survey['survey_data'];
    final points = data is Map ? data['points'] : null;
    return points is List
        ? [
            for (final p in points)
              if (p is Map) Map<String, dynamic>.from(p),
          ]
        : const [];
  }

  /// Worst cleanliness answer of the survey's points ("Very Dirty" beats
  /// "Mildly Dirty" beats "Very Clean"), or null when none was answered.
  String? _cleanlinessOf(Map<String, dynamic> survey) {
    const order = ['Very Clean', 'Mildly Dirty', 'Very Dirty'];
    var worst = -1;
    for (final point in _pointsOf(survey)) {
      final answers = point['surveyor_answers'];
      if (answers is! Map) continue;
      for (final entry in answers.entries) {
        if ('${entry.key}'.trim().startsWith('Visual Cleanliness')) {
          final i = order.indexOf('${entry.value}');
          if (i > worst) worst = i;
        }
      }
    }
    return worst < 0 ? null : order[worst];
  }

  String _areaOf(Map<String, dynamic> survey) {
    for (final point in _pointsOf(survey)) {
      final area = point['area']?.toString() ?? '';
      if (area.isNotEmpty && area != 'Unknown Area') return area;
    }
    return '';
  }

  String? _firstPhotoOf(Map<String, dynamic> survey) {
    for (final point in _pointsOf(survey)) {
      final photos = point['photos'];
      if (photos is List) {
        for (final photo in photos) {
          final path = photo is Map ? photo['storage_path']?.toString() : null;
          if (path != null && path.isNotEmpty) return path;
        }
      }
    }
    return null;
  }

  bool _matches(Map<String, dynamic> survey) {
    final date = _dateOf(survey);
    final now = DateTime.now();
    switch (_filter) {
      case 1:
        if (date == null || now.difference(date).inDays >= 7) return false;
      case 2:
        if (date == null || date.year != now.year || date.month != now.month) {
          return false;
        }
      case 3:
        if (_cleanlinessOf(survey) != 'Very Dirty') return false;
    }
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return true;
    return '${survey['survey_id']}'.toLowerCase().contains(q) ||
        _pointsOf(survey)
            .any((p) => '${p['area'] ?? ''}'.toLowerCase().contains(q));
  }

  String _groupOf(Map<String, dynamic> survey) {
    final date = _dateOf(survey);
    if (date == null) return 'Earlier';
    final now = DateTime.now();
    final days = DateTime(
      now.year,
      now.month,
      now.day,
    ).difference(DateTime(date.year, date.month, date.day)).inDays;
    if (days < 7) return 'This week';
    if (date.year == now.year && date.month == now.month) return 'This month';
    return 'Earlier';
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    return Scaffold(
      appBar: AppBar(
        title: const Text('My surveys'),
        actions: [
          IconButton(
            tooltip: 'Refresh',
            onPressed: () => _refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: FutureBuilder<List<Map<String, dynamic>>>(
        future: _surveysFuture,
        builder: (context, snapshot) {
          final Widget child;

          if (snapshot.connectionState == ConnectionState.waiting) {
            child = const Center(
              key: ValueKey('loading'),
              child: CircularProgressIndicator(),
            );
          } else if (snapshot.hasError) {
            child = EmptyState(
              key: const ValueKey('error'),
              icon: Icons.cloud_off_outlined,
              title: 'Could not load surveys',
              message: snapshot.error.toString().replaceFirst(
                'Exception: ',
                '',
              ),
              actionLabel: 'Try again',
              actionIcon: Icons.refresh_rounded,
              onAction: () => setState(_loadSurveys),
            );
          } else {
            final all = (snapshot.data ?? [])
                .where((s) => !_deletedIds.contains(s['id']))
                .toList();

            if (all.isEmpty) {
              child = EmptyState(
                key: const ValueKey('empty'),
                icon: Icons.fact_check_outlined,
                title: 'No surveys yet',
                message: 'Completed surveys you submit will appear here.',
                actionLabel: 'Refresh',
                actionIcon: Icons.refresh_rounded,
                onAction: _refresh,
              );
            } else {
              final surveys = all.where(_matches).toList();
              final rows = <Widget>[];
              String? group;
              for (final survey in surveys) {
                final g = _groupOf(survey);
                if (g != group) {
                  group = g;
                  rows.add(
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: SectionLabel(g),
                    ),
                  );
                }
                rows.add(
                  Padding(
                    padding: const EdgeInsets.only(bottom: 10),
                    child: _surveyRow(survey, colors),
                  ),
                );
              }

              child = RefreshIndicator(
                key: const ValueKey('list'),
                onRefresh: _refresh,
                child: ListView(
                  physics: const AlwaysScrollableScrollPhysics(
                    parent: BouncingScrollPhysics(),
                  ),
                  padding: responsivePadding(context, top: 4),
                  children: [
                    SearchBar(
                      hintText: 'Search survey ID or area',
                      leading: const Icon(Icons.search_rounded),
                      elevation: const WidgetStatePropertyAll(0),
                      backgroundColor: WidgetStatePropertyAll(colors.surface),
                      side: WidgetStatePropertyAll(
                        BorderSide(color: colors.outlineVariant),
                      ),
                      shape: WidgetStatePropertyAll(
                        RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16),
                        ),
                      ),
                      onChanged: (v) => setState(() => _query = v),
                    ),
                    const SizedBox(height: 12),
                    SingleChildScrollView(
                      scrollDirection: Axis.horizontal,
                      child: Row(
                        children: [
                          for (final (i, label) in [
                            'All · ${all.length}',
                            'Last 7 days',
                            'This month',
                            'Very dirty',
                          ].indexed)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: ChoiceChip(
                                label: Text(label),
                                selected: _filter == i,
                                onSelected: (_) => setState(() => _filter = i),
                              ),
                            ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    if (surveys.isEmpty)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 40),
                        child: Center(
                          child: Text(
                            'No surveys match.',
                            style: TextStyle(color: colors.onSurfaceVariant),
                          ),
                        ),
                      ),
                    for (final (i, row) in rows.indexed)
                      FadeSlideIn(index: i, child: row),
                  ],
                ),
              );
            }
          }

          return AnimatedSwitcher(duration: AppTheme.medium, child: child);
        },
      ),
    );
  }

  Widget _surveyRow(Map<String, dynamic> survey, ColorScheme colors) {
    final id = survey['survey_id']?.toString() ?? 'Unknown survey';
    final clean = _cleanlinessOf(survey);
    final area = _areaOf(survey);
    final photo = _firstPhotoOf(survey);
    final deleting = _deletingIds.contains(survey['id']);

    Widget placeholder() => Container(
      color: colors.primaryContainer,
      child: Icon(Icons.assignment_turned_in_outlined, color: colors.primary),
    );

    return Card(
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: () => Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => SurveyDetailsScreen(survey: survey),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(10, 10, 4, 10),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: SizedBox(
                  width: 64,
                  height: 64,
                  child: photo == null
                      ? placeholder()
                      : SurveyPhotoImage(
                          path: photo,
                          width: 64,
                          height: 64,
                          loading: (_) =>
                              Container(color: colors.surfaceContainerHigh),
                          error: (_) => placeholder(),
                        ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      id,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    Text(
                      [
                        friendlyDate(survey['started_at']),
                        if (area.isNotEmpty) area,
                      ].join(' · '),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12.5,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      '${plural(_pointCount(survey), 'point')} · '
                      '${plural(_photoCount(survey), 'photo')} · '
                      '${plural(_interviewCount(survey), 'interview')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: colors.onSurfaceVariant,
                        fontSize: 12,
                      ),
                    ),
                  ],
                ),
              ),
              if (clean != null)
                Padding(
                  padding: const EdgeInsets.only(left: 6),
                  child: StatusPill(switch (clean) {
                    'Very Clean' => 'Clean',
                    'Mildly Dirty' => 'Mild',
                    _ => 'Dirty',
                  }, color: AppTheme.cleanliness(clean)),
                ),
              deleting
                  ? const Padding(
                      padding: EdgeInsets.all(12),
                      child: SizedBox(
                        width: 22,
                        height: 22,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                    )
                  : IconButton(
                      tooltip: 'Delete survey',
                      color: colors.error,
                      onPressed: () => _deleteSurvey(survey),
                      icon: const Icon(Icons.delete_outline_rounded),
                    ),
            ],
          ),
        ),
      ),
    );
  }
}

class SurveyDetailsScreen extends StatelessWidget {
  const SurveyDetailsScreen({super.key, required this.survey});

  final Map<String, dynamic> survey;

  String _dateText(dynamic value) {
    if (value == null) return 'Not available';

    final date = DateTime.tryParse(value.toString())?.toLocal();

    return date == null ? value.toString() : date.toString().split('.').first;
  }

  Map<String, dynamic> get _data {
    final value = survey['survey_data'];

    return value is Map<String, dynamic>
        ? value
        : value is Map
        ? Map<String, dynamic>.from(value)
        : <String, dynamic>{};
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    final rawPoints = _data['points'];

    final points = rawPoints is List
        ? rawPoints
              .whereType<Map>()
              .map((p) => Map<String, dynamic>.from(p))
              .toList()
        : <Map<String, dynamic>>[];

    // Surveys from v1.7.5 store a "citizens" list; older ones a single
    // "citizen" map.
    final citizensRaw = _data['citizens'];
    final citizenRaw = _data['citizen'];

    final citizens = citizensRaw is List
        ? citizensRaw
              .whereType<Map>()
              .map((c) => Map<String, dynamic>.from(c))
              .toList()
        : citizenRaw is Map
        ? [Map<String, dynamic>.from(citizenRaw)]
        : <Map<String, dynamic>>[];

    final started = DateTime.tryParse('${survey['started_at']}');
    final ended = DateTime.tryParse('${survey['ended_at']}');
    final minutes = started != null && ended != null
        ? ended.difference(started).inMinutes
        : null;

    final located = [
      for (final p in points)
        if (p['latitude'] is num && p['longitude'] is num)
          LatLng(
            (p['latitude'] as num).toDouble(),
            (p['longitude'] as num).toDouble(),
          ),
    ];

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        body: NestedScrollView(
          headerSliverBuilder: (context, _) => [
            SliverAppBar(
              pinned: true,
              expandedHeight: located.isEmpty ? null : 240,
              title: const Text('Survey details'),
              flexibleSpace: located.isEmpty
                  ? null
                  : FlexibleSpaceBar(
                      collapseMode: CollapseMode.parallax,
                      background: _RouteMap(points: located),
                    ),
            ),
            SliverToBoxAdapter(
              child: ResponsiveCenter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 16, 16, 4),
                  child: FadeSlideIn(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SelectableText(
                          survey['survey_id']?.toString() ?? 'Survey',
                          style: Theme.of(context).textTheme.titleLarge,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          '${friendlyDate(survey['started_at'])}'
                          '${ended == null ? '' : ' – ${friendlyDate(survey['ended_at'], withTime: true).split(' · ').last}'}'
                          '${minutes == null ? '' : ' · $minutes min'}',
                          style: TextStyle(color: colors.onSurfaceVariant),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            StatusPill(
                              'Status: ${survey['status'] ?? 'unknown'}',
                              color: colors.primary,
                              icon: Icons.verified_outlined,
                            ),
                            StatusPill(
                              'Started ${_dateText(survey['started_at'])}',
                              color: colors.onSurfaceVariant,
                              icon: Icons.play_arrow_rounded,
                            ),
                            StatusPill(
                              'Ended ${_dateText(survey['ended_at'])}',
                              color: colors.onSurfaceVariant,
                              icon: Icons.stop_rounded,
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            SliverPersistentHeader(
              pinned: true,
              delegate: _TabsHeader(
                color: Theme.of(context).scaffoldBackgroundColor,
                tabs: TabBar(
                  dividerColor: colors.outlineVariant,
                  indicatorSize: TabBarIndicatorSize.label,
                  labelStyle: const TextStyle(
                    fontFamily: AppTheme.fontFamily,
                    fontWeight: FontWeight.w800,
                  ),
                  tabs: [
                    Tab(text: 'Points · ${points.length}'),
                    Tab(text: 'Interviews · ${citizens.length}'),
                  ],
                ),
              ),
            ),
          ],
          body: TabBarView(
            children: [
              ListView(
                padding: responsivePadding(context, top: 14),
                children: [
                  if (points.isEmpty)
                    const _InlineEmpty('No survey points were saved.'),
                  for (final (i, point) in points.indexed)
                    FadeSlideIn(
                      index: i,
                      child: _PointCard(point: point),
                    ),
                ],
              ),
              ListView(
                padding: responsivePadding(context, top: 14),
                children: [
                  if (citizens.isEmpty)
                    const _InlineEmpty('No citizen interview was saved.'),
                  for (var i = 0; i < citizens.length; i++)
                    FadeSlideIn(
                      index: i,
                      child: _citizenCard(context, i + 1, citizens[i]),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _citizenCard(
    BuildContext context,
    int number,
    Map<String, dynamic> citizen,
  ) {
    final colors = Theme.of(context).colorScheme;

    final answers = citizen['answers'] is Map
        ? Map<String, dynamic>.from(citizen['answers'] as Map)
        : <String, dynamic>{};

    return Card(
      margin: const EdgeInsets.only(bottom: 10),

      elevation: 0,

      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),

        side: BorderSide(color: colors.outlineVariant),
      ),

      child: Padding(
        padding: const EdgeInsets.all(14),

        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,

          children: [
            Text(
              'Interview $number',

              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 8),

            _detail('Occupation', citizen['occupation']),

            _detail('Gender', citizen['gender']),

            _detail('Age', citizen['age']),

            // Saved from v1.7.8; older interviews have no location.
            _detail(
              'Location',
              citizen['latitude'] == null
                  ? null
                  : '${citizen['area'] ?? 'Unknown Area'} '
                        '(${citizen['latitude']}, ${citizen['longitude']})',
            ),

            const Divider(),

            if (answers.isEmpty) const Text('No citizen answers saved.'),

            ...answers.entries.map((e) => _answer(e.key, e.value)),
          ],
        ),
      ),
    );
  }

  Widget _detail(String label, dynamic value) => Padding(
    padding: const EdgeInsets.only(bottom: 6),

    child: Text('$label: ${value ?? 'Not provided'}'),
  );

  Widget _answer(String question, dynamic answer) => Padding(
    padding: const EdgeInsets.only(top: 10),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: Text(
            _questionLabel(question),
            style: const TextStyle(fontWeight: FontWeight.w600),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Text(
            answer?.toString() ?? 'Not answered',
            textAlign: TextAlign.end,
            style: const TextStyle(fontWeight: FontWeight.w800),
          ),
        ),
      ],
    ),
  );
}

class _PointCard extends StatelessWidget {
  const _PointCard({required this.point});

  final Map<String, dynamic> point;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;

    final landmarks = [
      if (point['landmarks'] is List)
        for (final l in point['landmarks'] as List)
          if (l is Map) Map<String, dynamic>.from(l),
    ];

    final photosRaw = point['photos'];

    final photos = photosRaw is List
        ? photosRaw
              .whereType<Map>()
              .map((p) => Map<String, dynamic>.from(p))
              .toList()
        : <Map<String, dynamic>>[];

    final answersRaw = point['surveyor_answers'];

    final answers = answersRaw is Map
        ? Map<String, dynamic>.from(answersRaw)
        : <String, dynamic>{};

    return Card(
      margin: const EdgeInsets.only(bottom: 10),

      elevation: 0,

      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),

        side: BorderSide(color: colors.outlineVariant),
      ),

      child: Padding(
        padding: const EdgeInsets.all(14),

        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,

          children: [
            Row(
              children: [
                Container(
                  width: 40,
                  height: 40,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    borderRadius: BorderRadius.circular(13),
                  ),
                  child: Text(
                    '${point['point_number'] ?? ''}',
                    style: TextStyle(
                      color: colors.onPrimary,
                      fontWeight: FontWeight.w800,
                      fontSize: 16,
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Point ${point['point_number'] ?? ''}',
                        style: const TextStyle(
                          fontWeight: FontWeight.w800,
                          fontSize: 16,
                        ),
                      ),
                      Text(
                        '${point['area'] ?? 'Unknown'}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: colors.onSurfaceVariant,
                          fontWeight: FontWeight.w600,
                          fontSize: 13,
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
                StatusPill(
                  '${point['latitude'] ?? 'N/A'}, ${point['longitude'] ?? 'N/A'}',
                  color: colors.onSurfaceVariant,
                  icon: Icons.my_location_rounded,
                ),
                if (point['accuracy_m'] is num)
                  StatusPill(
                    '±${(point['accuracy_m'] as num).round()} m',
                    color: colors.onSurfaceVariant,
                    icon: Icons.gps_fixed_rounded,
                  ),
                StatusPill(
                  friendlyDate(point['captured_at']),
                  color: colors.onSurfaceVariant,
                  icon: Icons.schedule_rounded,
                ),
              ],
            ),

            if (photos.isNotEmpty) ...[
              const SizedBox(height: 12),

              SizedBox(
                height: 110,

                child: ListView.separated(
                  scrollDirection: Axis.horizontal,

                  itemCount: photos.length,

                  separatorBuilder: (_, _) => const SizedBox(width: 8),

                  itemBuilder: (context, index) => _PrivateSurveyPhoto(
                    photo: photos[index],
                    allPaths: [
                      for (final photo in photos)
                        photo['storage_path']?.toString() ?? '',
                    ],
                    index: index,
                    title: 'Point ${point['point_number'] ?? ''}',
                  ),
                ),
              ),

              // Tags of each photo (app v1.8.25+).
              for (final (index, photo) in photos.indexed)
                if (PhotoTags.fromJson(photo).isTagged)
                  Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Icon(
                          Icons.sell_outlined,
                          size: 16,
                          color: Theme.of(context).colorScheme.primary,
                        ),
                        const SizedBox(width: 6),
                        Expanded(
                          child: Text(
                            'Photo ${index + 1}: '
                            '${PhotoTags.fromJson(photo).summary}',
                          ),
                        ),
                      ],
                    ),
                  ),
            ],

            const Divider(height: 24),

            Text(
              'Surveyor answers',

              style: Theme.of(context).textTheme.titleSmall
                  ?.copyWith(fontWeight: FontWeight.bold),
            ),

            const SizedBox(height: 6),

            if (answers.isEmpty) const Text('No answers saved.'),

            ...answers.entries.map(
              (e) => Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Text(
                        _questionLabel(e.key),
                        style: TextStyle(
                          fontWeight: FontWeight.w600,
                          color: colors.onSurfaceVariant,
                        ),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Flexible(
                      child: Text(
                        e.value?.toString() ?? 'Not answered',
                        textAlign: TextAlign.end,
                        style: TextStyle(
                          fontWeight: FontWeight.w800,
                          color: e.key.trim().startsWith('Visual Cleanliness')
                              ? AppTheme.cleanliness(e.value?.toString())
                              : colors.onSurface,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),

            // Landmark photos with name and type (app v1.8.27+).
            if (landmarks.isNotEmpty) ...[
              const Divider(height: 24),
              Text(
                'Landmark',
                style: Theme.of(context).textTheme.titleSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 110,
                child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: landmarks.length,
                  separatorBuilder: (_, _) => const SizedBox(width: 8),
                  itemBuilder: (context, index) => _PrivateSurveyPhoto(
                    photo: landmarks[index],
                    allPaths: [
                      for (final l in landmarks)
                        l['storage_path']?.toString() ?? '',
                    ],
                    index: index,
                    title: 'Point ${point['point_number'] ?? ''} · landmark',
                  ),
                ),
              ),
              for (final (index, landmark) in landmarks.indexed)
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Text(
                    'Landmark ${index + 1}: '
                    '${LandmarkTags.fromJson(landmark).isTagged ? LandmarkTags.fromJson(landmark).summary : 'no name or type'}',
                  ),
                ),
            ],
          ],
        ),
      ),
    );
  }
}

class _PrivateSurveyPhoto extends StatefulWidget {
  const _PrivateSurveyPhoto({
    required this.photo,
    required this.allPaths,
    required this.index,
    required this.title,
  });

  final Map<String, dynamic> photo;

  // Every photo of the point, so the viewer can move between them.
  final List<String> allPaths;

  final int index;

  final String title;

  @override
  State<_PrivateSurveyPhoto> createState() => _PrivateSurveyPhotoState();
}

class _PrivateSurveyPhotoState extends State<_PrivateSurveyPhoto> {
  String get _path => widget.photo['storage_path']?.toString() ?? '';

  void _openPhoto() {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => _SurveyPhotoViewer(
          paths: widget.allPaths,
          initialIndex: widget.index,
          title: widget.title,
        ),
      ),
    );
  }

  Widget _broken(BuildContext context) => Container(
    width: 110,
    height: 110,
    color: Theme.of(context).colorScheme.surfaceContainerHighest,
    child: const Icon(Icons.broken_image_outlined),
  );

  @override
  Widget build(BuildContext context) {
    if (_path.isEmpty) return _broken(context);

    // Small thumbnail, kept on the phone (see PhotoCache); the full photo is
    // only downloaded when opened.
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: _openPhoto,
        borderRadius: BorderRadius.circular(10),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: SurveyPhotoImage(
            path: _path,
            width: 110,
            height: 110,
            loading: (_) => const SizedBox(
              width: 110,
              height: 110,
              child: Center(child: CircularProgressIndicator()),
            ),
            error: _broken,
          ),
        ),
      ),
    );
  }
}

/// Full-screen viewer for one point's photos: swipe or use the arrows to move
/// between them, pinch to zoom.
class _SurveyPhotoViewer extends StatefulWidget {
  const _SurveyPhotoViewer({
    required this.paths,
    required this.initialIndex,
    required this.title,
  });

  final List<String> paths;

  final int initialIndex;

  final String title;

  @override
  State<_SurveyPhotoViewer> createState() => _SurveyPhotoViewerState();
}

class _SurveyPhotoViewerState extends State<_SurveyPhotoViewer> {
  late final PageController _pageController = PageController(
    initialPage: widget.initialIndex,
  );

  late int _index = widget.initialIndex;

  // While a photo is zoomed in, one-finger drags pan it instead of paging.
  bool _zoomed = false;

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  void _goTo(int index) {
    _pageController.animateToPage(
      index,
      duration: const Duration(milliseconds: 250),
      curve: Curves.easeOut,
    );
  }

  @override
  Widget build(BuildContext context) {
    final count = widget.paths.length;

    return Scaffold(
      backgroundColor: Colors.black,

      appBar: AppBar(
        backgroundColor: Colors.black,

        foregroundColor: Colors.white,

        title: Text(
          count > 1 ? '${widget.title} · ${_index + 1} / $count' : widget.title,
        ),
      ),

      body: Builder(
        builder: (context) {
          return Stack(
            children: [
              PageView.builder(
                controller: _pageController,

                physics: _zoomed
                    ? const NeverScrollableScrollPhysics()
                    : const PageScrollPhysics(),

                itemCount: count,

                onPageChanged: (index) => setState(() {
                  _index = index;
                  _zoomed = false;
                }),

                itemBuilder: (context, index) => _ZoomablePhoto(
                  path: widget.paths[index],
                  onZoomChanged: (zoomed) {
                    if (zoomed != _zoomed) setState(() => _zoomed = zoomed);
                  },
                ),
              ),

              if (count > 1 && _index > 0)
                _arrow(
                  Alignment.centerLeft,
                  Icons.chevron_left,
                  () => _goTo(_index - 1),
                ),

              if (count > 1 && _index < count - 1)
                _arrow(
                  Alignment.centerRight,
                  Icons.chevron_right,
                  () => _goTo(_index + 1),
                ),
            ],
          );
        },
      ),
    );
  }

  Widget _arrow(Alignment alignment, IconData icon, VoidCallback onPressed) {
    return Align(
      alignment: alignment,

      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8),

        child: IconButton.filled(
          style: IconButton.styleFrom(
            backgroundColor: Colors.black.withValues(alpha: 0.5),
            foregroundColor: Colors.white,
          ),

          onPressed: onPressed,

          icon: Icon(icon, size: 30),
        ),
      ),
    );
  }
}

class _ZoomablePhoto extends StatefulWidget {
  const _ZoomablePhoto({required this.path, required this.onZoomChanged});

  final String path;

  final ValueChanged<bool> onZoomChanged;

  @override
  State<_ZoomablePhoto> createState() => _ZoomablePhotoState();
}

class _ZoomablePhotoState extends State<_ZoomablePhoto> {
  final TransformationController _controller = TransformationController();

  bool get _isZoomed => _controller.value.getMaxScaleOnAxis() > 1.01;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    const couldNotLoad = Padding(
      padding: EdgeInsets.all(24),

      child: Text(
        'Could not load this photo.',

        style: TextStyle(color: Colors.white),

        textAlign: TextAlign.center,
      ),
    );

    if (widget.path.isEmpty) return const Center(child: couldNotLoad);

    return GestureDetector(
      // Double-tap resets the zoom.
      onDoubleTap: () {
        _controller.value = Matrix4.identity();
        widget.onZoomChanged(false);
      },

      child: InteractiveViewer(
        transformationController: _controller,

        minScale: 1,

        maxScale: 5,

        // Panning only when zoomed, so swipes reach the PageView otherwise.
        panEnabled: _isZoomed,

        onInteractionEnd: (_) {
          setState(() {});
          widget.onZoomChanged(_isZoomed);
        },

        child: Center(
          // Full photo, kept on the phone after the first view.
          child: SurveyPhotoImage(
            path: widget.path,
            full: true,
            fit: BoxFit.contain,
            loading: (_) => const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
            // Low-data mode: the small copy, and why.
            error: (_) => PhotoCache.isLowData
                ? _LowDataPhoto(path: widget.path)
                : couldNotLoad,
          ),
        ),
      ),
    );
  }
}

/// Shown instead of a full photo while low-data mode is on: the thumbnail
/// and a short explanation.
class _LowDataPhoto extends StatelessWidget {
  const _LowDataPhoto({required this.path});

  final String path;

  @override
  Widget build(BuildContext context) {
    final until = PhotoCache.lowDataUntil;
    final months = [
      'Jan',
      'Feb',
      'Mar',
      'Apr',
      'May',
      'Jun',
      'Jul',
      'Aug',
      'Sep',
      'Oct',
      'Nov',
      'Dec',
    ];
    final when = until == null
        ? 'the monthly reset'
        : '${until.day} ${months[until.month - 1]}';

    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        Flexible(
          child: SurveyPhotoImage(
            path: path,
            fit: BoxFit.contain,
            loading: (_) => const Center(
              child: CircularProgressIndicator(color: Colors.white),
            ),
            error: (_) => const SizedBox.shrink(),
          ),
        ),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            'Low-data mode: CivicBuddy has nearly used its monthly download '
            'allowance, so only a small copy is shown. Full photos come back '
            'on $when.',
            style: const TextStyle(color: Colors.white70),
            textAlign: TextAlign.center,
          ),
        ),
      ],
    );
  }
}

class _InlineEmpty extends StatelessWidget {
  const _InlineEmpty(this.text);

  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 40),
    child: Center(
      child: Text(
        text,
        style: TextStyle(color: Theme.of(context).colorScheme.onSurfaceVariant),
      ),
    ),
  );
}

/// Pinned tab bar under the survey header.
class _TabsHeader extends SliverPersistentHeaderDelegate {
  _TabsHeader({required this.tabs, required this.color});

  final TabBar tabs;
  final Color color;

  @override
  double get minExtent => tabs.preferredSize.height;

  @override
  double get maxExtent => tabs.preferredSize.height;

  @override
  Widget build(BuildContext context, double shrink, bool overlaps) =>
      ColoredBox(
        color: color,
        child: ResponsiveCenter(child: tabs),
      );

  @override
  bool shouldRebuild(_TabsHeader old) => old.tabs != tabs || old.color != color;
}

/// Small map of a survey's points, numbered in order (header of Survey
/// details). Drag is off so the page scrolls; pinch still zooms.
class _RouteMap extends StatelessWidget {
  const _RouteMap({required this.points});

  final List<LatLng> points;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final fit = points.length == 1
        ? null
        : CameraFit.coordinates(
            coordinates: points,
            padding: const EdgeInsets.fromLTRB(40, 100, 40, 40),
            maxZoom: 17,
          );
    return FlutterMap(
      options: MapOptions(
        initialCenter: points.first,
        initialZoom: 16,
        initialCameraFit: fit,
        interactionOptions: const InteractionOptions(
          flags: InteractiveFlag.pinchZoom,
        ),
      ),
      children: [
        TileLayer(
          urlTemplate: 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
          userAgentPackageName: 'com.civicbuddy.app',
        ),
        if (points.length > 1)
          PolylineLayer(
            polylines: [
              Polyline(
                points: points,
                strokeWidth: 3,
                color: colors.primary.withValues(alpha: 0.7),
                pattern: StrokePattern.dashed(segments: const [8, 6]),
              ),
            ],
          ),
        MarkerLayer(
          markers: [
            for (final (i, p) in points.indexed)
              Marker(
                point: p,
                width: 30,
                height: 30,
                child: Container(
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: colors.primary,
                    shape: BoxShape.circle,
                    border: Border.all(color: Colors.white, width: 2.5),
                    boxShadow: const [
                      BoxShadow(blurRadius: 6, color: Colors.black26),
                    ],
                  ),
                  child: Text(
                    '${i + 1}',
                    style: TextStyle(
                      color: colors.onPrimary,
                      fontWeight: FontWeight.w800,
                      fontSize: 12,
                    ),
                  ),
                ),
              ),
          ],
        ),
      ],
    );
  }
}

/// Short label of a stored question: "Visual Cleanliness: Based on…
/// (বাংলা)" → "Visual Cleanliness"; the full English text if it has no
/// label.
String _questionLabel(String question) {
  final english = question.split(RegExp(r'\s\((?=[\u0980-\u09FF])')).first;
  final colon = english.indexOf(':');
  return (colon > 0 ? english.substring(0, colon) : english).trim();
}
