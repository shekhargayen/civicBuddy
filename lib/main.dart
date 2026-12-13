import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'presentation/main_shell.dart';
import 'presentation/login_screen.dart';
import 'presentation/update_dialog.dart';
import 'services/theme_service.dart';
import 'services/update_notifier.dart';
import 'theme/app_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await dotenv.load(fileName: '.env');

  await Supabase.initialize(
    url: dotenv.env['SUPABASE_URL']!,
    publishableKey: dotenv.env['SUPABASE_PUBLISHABLE_KEY']!,
  );

  await ThemeService.init();

  // Push notifications for new releases (Firebase Cloud Messaging).
  try {
    await UpdateNotifier.start().timeout(const Duration(seconds: 10));
  } catch (_) {
    // Never block app start on this (e.g. no Firebase config, offline).
  }

  runApp(const CivicBuddyApp());
}

class CivicBuddyApp extends StatelessWidget {
  const CivicBuddyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<ThemeMode>(
      valueListenable: ThemeService.themeMode,
      builder: (context, themeMode, child) {
        return MaterialApp(
          debugShowCheckedModeBanner: false,
          title: 'CivicBuddy',
          themeMode: themeMode,
          theme: AppTheme.light(),
          darkTheme: AppTheme.dark(),
          // Light/dark switch cross-fades instead of jumping.
          themeAnimationDuration: AppTheme.medium,
          themeAnimationCurve: AppTheme.curve,
          // Respect the phone's font size, but cap very large settings so
          // layouts never break on small screens (Android and iPhone).
          builder: (context, child) {
            final media = MediaQuery.of(context);
            return MediaQuery(
              data: media.copyWith(
                textScaler: media.textScaler.clamp(
                  minScaleFactor: 0.9,
                  maxScaleFactor: 1.3,
                ),
              ),
              child: child!,
            );
          },
          home: const AuthGate(),
        );
      },
    );
  }
}

/// Responds to Supabase login/logout events, including Google OAuth callbacks.
class AuthGate extends StatefulWidget {
  const AuthGate({super.key});

  @override
  State<AuthGate> createState() => _AuthGateState();
}

class _AuthGateState extends State<AuthGate> {
  @override
  void initState() {
    super.initState();

    // Check for a newer release once per launch, signed in or not, so users
    // who cannot sign in still get fixes.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      // Ask once for notification permission (Android 13+), then check.
      UpdateNotifier.requestPermission().whenComplete(() {
        if (mounted) checkForAppUpdate(context);
      });
    });
  }

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<AuthState>(
      stream: Supabase.instance.client.auth.onAuthStateChange,
      builder: (context, snapshot) {
        final session =
            snapshot.data?.session ??
            Supabase.instance.client.auth.currentSession;

        // Sign-in and sign-out cross-fade with a slight zoom instead of
        // swapping instantly.
        return AnimatedSwitcher(
          duration: const Duration(milliseconds: 450),
          switchInCurve: AppTheme.curve,
          switchOutCurve: Curves.easeIn,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.96, end: 1).animate(animation),
              child: child,
            ),
          ),
          child: session != null
              ? const MainShell(key: ValueKey('home'))
              : const LoginScreen(key: ValueKey('login')),
        );
      },
    );
  }
}
