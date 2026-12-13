import 'package:flutter/material.dart';

import '../theme/app_theme.dart';
import 'home_screen.dart';
import 'previous_surveys_screen.dart';
import 'profile_screen.dart';
import 'survey_map_screen.dart';

/// The signed-in app: Home · Map · Surveys · Profile, with a bottom
/// navigation bar.
///
/// A tab is built the first time it is opened and then kept, so switching
/// back is instant (the map does not reload). A tab fades in when shown.
/// Back on another tab returns to Home; Back on Home closes the app.
class MainShell extends StatefulWidget {
  const MainShell({super.key});

  /// Lets screens inside the shell switch tabs (e.g. Home's "Survey map").
  static MainShellState? of(BuildContext context) =>
      context.findAncestorStateOfType<MainShellState>();

  @override
  State<MainShell> createState() => MainShellState();
}

class MainShellState extends State<MainShell> {
  static const int home = 0;
  static const int map = 1;
  static const int surveys = 2;
  static const int profile = 3;

  int _index = home;

  // Tabs opened so far (built lazily, then kept alive).
  final Set<int> _opened = {home};

  // Bumped to make Home reload its counts when it is shown again.
  final ValueNotifier<int> homeRefresh = ValueNotifier(0);

  @override
  void dispose() {
    homeRefresh.dispose();
    super.dispose();
  }

  void select(int index) {
    if (index == _index) return;
    setState(() {
      _index = index;
      _opened.add(index);
    });
    if (index == home) homeRefresh.value++;
  }

  Widget _tab(int index) => switch (index) {
    home => HomeScreen(refresh: homeRefresh),
    map => const SurveyMapScreen(),
    surveys => const PreviousSurveysScreen(),
    _ => const ProfileScreen(),
  };

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.of(context).disableAnimations;

    return PopScope(
      canPop: _index == home,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) select(home);
      },
      child: Scaffold(
        body: Stack(
          children: [
            for (final i in _opened)
              _FadeTab(
                key: ValueKey('tab-$i'),
                active: i == _index,
                animate: !reduceMotion,
                child: _tab(i),
              ),
          ],
        ),
        bottomNavigationBar: DecoratedBox(
          decoration: BoxDecoration(
            border: Border(
              top: BorderSide(
                color: Theme.of(context).colorScheme.outlineVariant,
              ),
            ),
          ),
          child: NavigationBar(
            selectedIndex: _index,
            onDestinationSelected: select,
            animationDuration: AppTheme.medium,
            destinations: const [
              NavigationDestination(
                icon: Icon(Icons.home_outlined),
                selectedIcon: Icon(Icons.home_rounded),
                label: 'Home',
              ),
              NavigationDestination(
                icon: Icon(Icons.map_outlined),
                selectedIcon: Icon(Icons.map_rounded),
                label: 'Map',
              ),
              NavigationDestination(
                icon: Icon(Icons.fact_check_outlined),
                selectedIcon: Icon(Icons.fact_check_rounded),
                label: 'Surveys',
              ),
              NavigationDestination(
                icon: Icon(Icons.person_outline_rounded),
                selectedIcon: Icon(Icons.person_rounded),
                label: 'Profile',
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// One kept-alive tab. While inactive it is offstage: not painted, not
/// hit-tested and its animations paused (so the map's blinking markers cost
/// nothing behind another tab). When it becomes active it fades in once.
class _FadeTab extends StatefulWidget {
  const _FadeTab({
    super.key,
    required this.active,
    required this.animate,
    required this.child,
  });

  final bool active;

  final bool animate;

  final Widget child;

  @override
  State<_FadeTab> createState() => _FadeTabState();
}

class _FadeTabState extends State<_FadeTab>
    with SingleTickerProviderStateMixin {
  late final AnimationController _fade = AnimationController(
    vsync: this,
    duration: AppTheme.fast,
    value: widget.animate ? 0 : 1,
  );

  late final Animation<double> _opacity = CurvedAnimation(
    parent: _fade,
    curve: AppTheme.curve,
  );

  @override
  void initState() {
    super.initState();
    if (widget.active) _fade.forward();
  }

  @override
  void didUpdateWidget(_FadeTab old) {
    super.didUpdateWidget(old);
    if (widget.active && !old.active) {
      if (widget.animate) {
        _fade.forward(from: 0);
      } else {
        _fade.value = 1;
      }
    }
  }

  @override
  void dispose() {
    _fade.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: Offstage(
        offstage: !widget.active,
        child: TickerMode(
          enabled: widget.active,
          child: RepaintBoundary(
            child: FadeTransition(opacity: _opacity, child: widget.child),
          ),
        ),
      ),
    );
  }
}
