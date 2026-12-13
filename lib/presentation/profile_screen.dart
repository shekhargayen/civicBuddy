import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/auth_service.dart';
import '../services/theme_service.dart';
import '../theme/app_theme.dart';
import 'about_screen.dart';
import 'widgets/ui_kit.dart';

/// Profile tab: account, appearance (light / dark / system), links and
/// sign out.
class ProfileScreen extends StatefulWidget {
  const ProfileScreen({super.key});

  @override
  State<ProfileScreen> createState() => _ProfileScreenState();
}

class _ProfileScreenState extends State<ProfileScreen> {
  final CurrentUser _user = CurrentUser.load();

  late final Future<PackageInfo> _info = PackageInfo.fromPlatform();

  bool _signingOut = false;

  static const String _website = 'https://civicbuddy.onrender.com';

  Future<void> _openLink(String url) async {
    final opened = await launchUrl(
      Uri.parse(url),
      mode: LaunchMode.externalApplication,
    );
    if (!opened && mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Could not open $url')));
    }
  }

  Future<void> _signOut() async {
    final confirmed = await confirmAction(
      context,
      icon: Icons.logout_rounded,
      title: 'Sign out?',
      message:
          'You will need to sign in with Google again to add surveys. '
          'Drafts and the upload queue stay on this phone.',
      confirmLabel: 'Sign out',
      destructive: true,
    );
    if (!confirmed || !mounted) return;

    setState(() => _signingOut = true);
    try {
      // AuthGate swaps to LoginScreen on sign-out. Do not replace the route
      // stack here: removing AuthGate would stop the next sign-in from ever
      // reaching the home screen.
      await AuthService.signOut();
    } catch (e) {
      if (!mounted) return;
      setState(() => _signingOut = false);
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text('Unable to sign out: $e')));
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final text = Theme.of(context).textTheme;

    final sections = <Widget>[
      // Account card
      Card(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 24, 20, 20),
          child: Column(
            children: [
              Container(
                padding: const EdgeInsets.all(4),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  border: Border.all(color: colors.primary, width: 2.5),
                ),
                child: UserAvatar(user: _user, radius: 40),
              ),
              const SizedBox(height: 14),
              Text(
                _user.name,
                textAlign: TextAlign.center,
                style: text.titleLarge,
              ),
              const SizedBox(height: 2),
              Text(
                _user.email.isEmpty ? 'No email available' : _user.email,
                textAlign: TextAlign.center,
                style: TextStyle(color: colors.onSurfaceVariant),
              ),
              const SizedBox(height: 12),
              const StatusPill(
                'Signed in with Google',
                color: AppTheme.clean,
                icon: Icons.verified_rounded,
              ),
            ],
          ),
        ),
      ),

      // Appearance
      const SizedBox(height: 22),
      const SectionLabel('Appearance'),
      ValueListenableBuilder<ThemeMode>(
        valueListenable: ThemeService.themeMode,
        builder: (context, mode, _) => SizedBox(
          width: double.infinity,
          child: SegmentedButton<ThemeMode>(
            showSelectedIcon: false,
            segments: const [
              ButtonSegment(
                value: ThemeMode.light,
                icon: Icon(Icons.light_mode_outlined, size: 18),
                label: Text('Light'),
              ),
              ButtonSegment(
                value: ThemeMode.dark,
                icon: Icon(Icons.dark_mode_outlined, size: 18),
                label: Text('Dark'),
              ),
              ButtonSegment(
                value: ThemeMode.system,
                icon: Icon(Icons.brightness_auto_outlined, size: 18),
                label: Text('System'),
              ),
            ],
            selected: {mode},
            onSelectionChanged: (s) => ThemeService.setTheme(s.first),
          ),
        ),
      ),

      // Links
      const SizedBox(height: 22),
      const SectionLabel('App'),
      Card(
        clipBehavior: Clip.antiAlias,
        child: Column(
          children: [
            FutureBuilder<PackageInfo>(
              future: _info,
              builder: (context, snap) => _LinkTile(
                icon: Icons.info_outline_rounded,
                title: 'About CivicBuddy',
                subtitle: snap.data == null
                    ? 'Version and updates'
                    : 'Version ${snap.data!.version} · check for updates',
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(builder: (_) => const AboutScreen()),
                ),
              ),
            ),
            const Divider(indent: 72),
            _LinkTile(
              icon: Icons.table_view_outlined,
              title: 'Download survey data',
              subtitle: 'Opens the website',
              external: true,
              onTap: () => _openLink('$_website/data.html'),
            ),
          ],
        ),
      ),

      // Sign out
      const SizedBox(height: 28),
      _SignOutButton(busy: _signingOut, onPressed: _signOut),
      const SizedBox(height: 12),
      Center(
        child: Text(
          '© ${DateTime.now().year} CivicBuddy',
          style: TextStyle(color: colors.onSurfaceVariant, fontSize: 12),
        ),
      ),
    ];

    return Scaffold(
      appBar: AppBar(title: const Text('Profile')),
      body: ListView(
        physics: const BouncingScrollPhysics(),
        padding: responsivePadding(context, horizontal: 20, top: 4, bottom: 28),
        children: [
          for (final (i, s) in sections.indexed)
            FadeSlideIn(index: i, child: s),
        ],
      ),
    );
  }
}

class _LinkTile extends StatelessWidget {
  const _LinkTile({
    required this.icon,
    required this.title,
    required this.onTap,
    this.subtitle,
    this.external = false,
  });

  final IconData icon;
  final String title;
  final String? subtitle;
  final VoidCallback onTap;
  final bool external;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return ListTile(
      shape: const RoundedRectangleBorder(),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
      leading: IconBadge(icon, size: 42),
      title: Text(title),
      subtitle: subtitle == null ? null : Text(subtitle!),
      trailing: Icon(
        external ? Icons.open_in_new_rounded : Icons.chevron_right_rounded,
        size: external ? 18 : 24,
        color: colors.onSurfaceVariant,
      ),
      onTap: onTap,
    );
  }
}

/// Full-width, clearly separated sign-out button: red outline and text on
/// the page background, so it reads as an action but not as the main one.
class _SignOutButton extends StatelessWidget {
  const _SignOutButton({required this.busy, required this.onPressed});

  final bool busy;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return SizedBox(
      width: double.infinity,
      height: 56,
      child: OutlinedButton.icon(
        style: OutlinedButton.styleFrom(
          foregroundColor: colors.error,
          backgroundColor: colors.errorContainer.withValues(alpha: 0.35),
          side: BorderSide(
            color: colors.error.withValues(alpha: 0.55),
            width: 1.4,
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
          ),
        ),
        onPressed: busy ? null : onPressed,
        icon: AnimatedSwitcher(
          duration: AppTheme.fast,
          child: busy
              ? SizedBox(
                  key: const ValueKey('busy'),
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: colors.error,
                  ),
                )
              : const Icon(Icons.logout_rounded, key: ValueKey('icon')),
        ),
        label: Text(busy ? 'Signing out…' : 'Sign out'),
      ),
    );
  }
}
