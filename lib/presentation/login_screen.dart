import 'package:flutter/material.dart';
import 'package:url_launcher/url_launcher.dart';

import '../services/auth_service.dart';
import '../theme/app_theme.dart';
import 'widgets/ui_kit.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  bool _isLoading = false;

  Future<void> _loginWithGoogle() async {
    if (_isLoading) return;

    setState(() => _isLoading = true);

    try {
      // Throws if sign-in could not even be started. AuthGate listens to
      // Supabase auth changes and opens the home screen once a session
      // exists.
      await AuthService.signInWithGoogle();
    } catch (e) {
      if (!mounted) return;

      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(e.toString().replaceFirst('Exception: ', ''))),
      );
    } finally {
      if (mounted) {
        setState(() => _isLoading = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final size = MediaQuery.sizeOf(context);
    // Hero takes ~42% of the height, less on short phones / landscape.
    final heroHeight = (size.height * 0.42).clamp(240.0, 380.0);

    return Scaffold(
      // The welcome part fills the space under the hero, with the sign-in
      // button at the bottom; on short screens everything scrolls instead.
      body: LayoutBuilder(
        builder: (context, constraints) => SingleChildScrollView(
          child: Column(
            children: [
              // Brand hero
              Container(
                height: heroHeight,
                width: double.infinity,
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: dark
                        ? const [Color(0xFF235E3A), Color(0xFF0F2418)]
                        : const [Color(0xFF2E8A50), Color(0xFF174B2B)],
                  ),
                  borderRadius: const BorderRadius.vertical(
                    bottom: Radius.circular(40),
                  ),
                ),
                child: Stack(
                  clipBehavior: Clip.hardEdge,
                  children: [
                    _bubble(top: -80, right: -90, size: 260),
                    _bubble(bottom: -60, left: -50, size: 180),
                    SafeArea(
                      bottom: false,
                      child: Center(
                        child: FadeSlideIn(
                          // Shrinks on very short screens / large text.
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Padding(
                              padding: const EdgeInsets.all(16),
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const AppLogo(size: 92, shadow: true),
                                  const SizedBox(height: 16),
                                  const Text(
                                    'CivicBuddy',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 30,
                                      fontWeight: FontWeight.w800,
                                      letterSpacing: -0.4,
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  Text(
                                    'Keep your surroundings clean and green',
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                      color: Colors.white.withValues(
                                        alpha: 0.85,
                                      ),
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),

              // Welcome + sign in
              ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: (constraints.maxHeight - heroHeight).clamp(
                    0,
                    double.infinity,
                  ),
                ),
                child: SafeArea(
                  top: false,
                  child: ResponsiveCenter(
                    maxWidth: 480,
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(24, 28, 24, 20),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              FadeSlideIn(
                                index: 1,
                                child: Text(
                                  'Welcome 👋',
                                  style: Theme.of(context)
                                      .textTheme
                                      .headlineSmall,
                                ),
                              ),
                              const SizedBox(height: 6),
                              FadeSlideIn(
                                index: 2,
                                child: Text(
                                  'Sign in with your Google account to start '
                                  'mapping garbage hotspots.',
                                  style: TextStyle(
                                    color: colors.onSurfaceVariant,
                                    height: 1.45,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 18),
                              const FadeSlideIn(
                                index: 3,
                                child: Wrap(
                                  spacing: 8,
                                  runSpacing: 8,
                                  children: [
                                    _Feature(
                                      Icons.location_on_outlined,
                                      'GPS points',
                                    ),
                                    _Feature(
                                      Icons.photo_camera_outlined,
                                      'Photos',
                                    ),
                                    _Feature(
                                      Icons.translate_rounded,
                                      'English · বাংলা',
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          Column(
                            children: [
                              const SizedBox(height: 28),
                              FadeSlideIn(
                                index: 4,
                                child: SizedBox(
                                  width: double.infinity,
                                  height: 56,
                                  child: FilledButton(
                                    style: FilledButton.styleFrom(
                                      backgroundColor: dark
                                          ? colors.surfaceContainerHighest
                                          : Colors.white,
                                      foregroundColor: colors.onSurface,
                                      side: BorderSide(
                                        color: colors.outlineVariant,
                                        width: 1.4,
                                      ),
                                      elevation: 0,
                                    ),
                                    onPressed: _isLoading
                                        ? null
                                        : _loginWithGoogle,
                                    child: AnimatedSwitcher(
                                      duration: AppTheme.fast,
                                      child: _isLoading
                                          ? Row(
                                              key: const ValueKey('loading'),
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                SizedBox(
                                                  width: 20,
                                                  height: 20,
                                                  child:
                                                      CircularProgressIndicator(
                                                        strokeWidth: 2,
                                                      ),
                                                ),
                                                SizedBox(width: 12),
                                                Flexible(
                                                  child: Text(
                                                    'Connecting to Google...',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            )
                                          : Row(
                                              key: const ValueKey('idle'),
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                _GoogleMark(),
                                                SizedBox(width: 12),
                                                Flexible(
                                                  child: Text(
                                                    'Continue with Google',
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                  ),
                                                ),
                                              ],
                                            ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),
                              Center(
                                child: TextButton(
                                  onPressed: () => launchUrl(
                                    Uri.parse(
                                      'https://civicbuddy.onrender.com/privacy.html',
                                    ),
                                    mode: LaunchMode.externalApplication,
                                  ),
                                  child: Text(
                                    'Privacy policy',
                                    style: TextStyle(
                                      color: colors.onSurfaceVariant,
                                      fontSize: 12.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _bubble({
    double? top,
    double? bottom,
    double? left,
    double? right,
    required double size,
  }) => Positioned(
    top: top,
    bottom: bottom,
    left: left,
    right: right,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: Colors.white.withValues(alpha: 0.07),
      ),
    ),
  );
}

class _Feature extends StatelessWidget {
  const _Feature(this.icon, this.label);

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: colors.primaryContainer,
        borderRadius: BorderRadius.circular(999),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: colors.primary),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontWeight: FontWeight.w700,
                fontSize: 12.5,
                color: colors.onPrimaryContainer,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// Google "G" in its brand colours, drawn without an image asset.
class _GoogleMark extends StatelessWidget {
  const _GoogleMark();

  @override
  Widget build(BuildContext context) {
    return ShaderMask(
      shaderCallback: (rect) => const SweepGradient(
        colors: [
          Color(0xFFEA4335),
          Color(0xFFFBBC05),
          Color(0xFF34A853),
          Color(0xFF4285F4),
          Color(0xFFEA4335),
        ],
        stops: [0.0, 0.3, 0.55, 0.8, 1.0],
      ).createShader(rect),
      child: const Text(
        'G',
        style: TextStyle(
          color: Colors.white,
          fontSize: 22,
          fontWeight: FontWeight.w800,
          height: 1,
        ),
      ),
    );
  }
}
