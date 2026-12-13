import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/update_service.dart';
import 'update_dialog.dart';
import 'widgets/release_notes.dart';
import 'widgets/ui_kit.dart';

class AboutScreen extends StatefulWidget {
  const AboutScreen({super.key});

  @override
  State<AboutScreen> createState() => _AboutScreenState();
}

class _AboutScreenState extends State<AboutScreen> {
  late final Future<PackageInfo> _packageInfo = PackageInfo.fromPlatform();

  bool _isChecking = false;

  static const String _website = 'https://civicbuddy.onrender.com';

  Future<void> _open(String url) async {
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );

    if (!opened && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text('Could not open ${Uri.parse(url).host}')),
      );
    }
  }

  Future<void> _checkForUpdates() async {
    if (_isChecking) return;

    setState(() => _isChecking = true);

    try {
      await checkForAppUpdate(context, manual: true);
    } finally {
      if (mounted) setState(() => _isChecking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    Widget link(
      IconData icon,
      String title,
      VoidCallback onTap, {
      String? subtitle,
      bool external = true,
    }) => ListTile(
      shape: const RoundedRectangleBorder(),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: IconBadge(icon, size: 42),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle),
      trailing: Icon(
        external ? Icons.open_in_new_rounded : Icons.chevron_right_rounded,
        size: 18,
        color: colors.onSurfaceVariant,
      ),
      onTap: onTap,
    );

    final children = <Widget>[
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 28, 20, 22),
          child: FutureBuilder<PackageInfo>(
            future: _packageInfo,
            builder: (context, snapshot) {
              final info = snapshot.data;
              return Column(
                children: [
                  const AppLogo(size: 92, shadow: true),
                  const SizedBox(height: 16),
                  Text('CivicBuddy', style: text.headlineSmall),
                  const SizedBox(height: 4),
                  Text(
                    'Keep your surroundings clean and green',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: colors.onSurfaceVariant),
                  ),
                  const SizedBox(height: 14),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    alignment: WrapAlignment.center,
                    children: [
                      StatusPill(
                        info == null ? 'Version …' : 'Version ${info.version}',
                        color: colors.primary,
                        icon: Icons.info_outline_rounded,
                      ),
                      StatusPill(
                        'Build ${info?.buildNumber ?? '…'}',
                        color: colors.onSurfaceVariant,
                        icon: Icons.tag_rounded,
                      ),
                    ],
                  ),
                ],
              );
            },
          ),
        ),
      ),
      const SizedBox(height: 16),
      SizedBox(
        width: double.infinity,
        child: FilledButton.icon(
          onPressed: _isChecking ? null : _checkForUpdates,
          icon: _isChecking
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.system_update_outlined),
          label: Text(
            _isChecking ? 'Checking for updates…' : 'Check for updates',
          ),
        ),
      ),
      const SizedBox(height: 22),
      const SectionLabel('Links'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            link(
              Icons.language_rounded,
              'Website',
              () => _open('$_website/'),
              subtitle: 'civicbuddy.onrender.com',
            ),
            const Divider(indent: 72),
            const _WhatsNewTile(),
            const Divider(indent: 72),
            link(
              Icons.privacy_tip_outlined,
              'Privacy policy',
              () => _open('$_website/privacy.html'),
            ),
            const Divider(indent: 72),
            link(
              Icons.bug_report_outlined,
              'Report a problem',
              () => _open('https://github.com/shekhargayen/civicBuddy/issues'),
              subtitle: 'GitHub issues',
            ),
          ],
        ),
      ),
      const SizedBox(height: 24),
      Center(
        child: Text(
          '© ${DateTime.now().year} CivicBuddy · Made for cleaner cities 💚',
          textAlign: TextAlign.center,
          style: text.bodySmall?.copyWith(color: colors.onSurfaceVariant),
        ),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('About')),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: responsivePadding(context, horizontal: 20, top: 4),
        children: [
          for (final (i, c) in children.indexed)
            FadeSlideIn(index: i, child: c),
        ],
      ),
    );
  }
}

/// "What's new": opens a dropdown with the latest release's changes.
class _WhatsNewTile extends StatefulWidget {
  const _WhatsNewTile();

  @override
  State<_WhatsNewTile> createState() => _WhatsNewTileState();
}

class _WhatsNewTileState extends State<_WhatsNewTile> {
  // Loaded the first time the dropdown opens.
  Future<ReleaseNote?>? _note;

  void _load() {
    final note = UpdateService.latestReleaseNote();
    // A block body: an arrow `() => _note = …` would return the Future,
    // which setState rejects (the dropdown then never left the spinner).
    setState(() {
      _note = note;
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Theme(
      // No divider lines above and below the open dropdown.
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        shape: const RoundedRectangleBorder(),
        collapsedShape: const RoundedRectangleBorder(),
        tilePadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
        childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
        leading: const IconBadge(Icons.new_releases_outlined, size: 42),
        title: const Text('What’s new'),
        subtitle: const Text('Latest update details'),
        expandedCrossAxisAlignment: CrossAxisAlignment.start,
        onExpansionChanged: (open) {
          if (open && _note == null) _load();
        },
        children: [
          FutureBuilder<ReleaseNote?>(
            future: _note,
            builder: (context, snapshot) {
              if (snapshot.connectionState != ConnectionState.done) {
                return const Padding(
                  padding: EdgeInsets.symmetric(vertical: 20),
                  child: Center(child: CircularProgressIndicator()),
                );
              }
              final note = snapshot.data;
              if (note == null) {
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Could not load the latest update. Check your internet '
                      'connection.',
                      style: TextStyle(color: colors.onSurfaceVariant),
                    ),
                    TextButton.icon(
                      onPressed: _load,
                      icon: const Icon(Icons.refresh_rounded),
                      label: const Text('Try again'),
                    ),
                  ],
                );
              }
              return Container(
                width: double.infinity,
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: colors.primaryContainer.withValues(alpha: 0.35),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: ReleaseNotesView(note),
              );
            },
          ),
        ],
      ),
    );
  }
}
