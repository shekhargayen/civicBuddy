// Draws the redesigned screens on small, medium and large phones and on a
// tablet, with normal and large text, and fails on any layout overflow.
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'package:my_app/presentation/about_screen.dart';
import 'package:my_app/presentation/home_screen.dart';
import 'package:my_app/presentation/login_screen.dart';
import 'package:my_app/presentation/main_shell.dart';
import 'package:my_app/presentation/notifications_sheet.dart';
import 'package:my_app/presentation/trash_screen.dart';
import 'package:my_app/services/app_notifications.dart';
import 'package:my_app/services/survey_service.dart';
import 'package:my_app/services/trash_service.dart';

import 'package:my_app/services/update_service.dart';
import 'package:my_app/presentation/previous_surveys_screen.dart';
import 'package:my_app/presentation/profile_screen.dart';
import 'package:my_app/presentation/start_survey_screen.dart';
import 'package:my_app/presentation/widgets/ui_kit.dart';
import 'package:my_app/theme/app_theme.dart';

const _sizes = <String, Size>{
  'iPhone SE (1st gen)': Size(320, 568),
  'small Android': Size(360, 640),
  'iPhone 15': Size(393, 852),
  'large Android / Pro Max': Size(430, 932),
  'tablet': Size(800, 1280),
};

Future<void> _pump(
  WidgetTester tester,
  Widget screen,
  Size size,
  double textScale, {
  ThemeData? theme,
}) async {
  tester.view.physicalSize = size * 3;
  tester.view.devicePixelRatio = 3;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    MaterialApp(
      theme: theme ?? AppTheme.light(),
      home: MediaQuery(
        data: MediaQueryData(
          size: size,
          devicePixelRatio: 3,
          textScaler: TextScaler.linear(textScale),
          padding: const EdgeInsets.only(top: 47, bottom: 34),
          viewPadding: const EdgeInsets.only(top: 47, bottom: 34),
        ),
        child: screen,
      ),
    ),
  );
  // Let entrance animations finish (no network: futures fail quickly).
  for (var i = 0; i < 10; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    // Real app font, so text widths match a phone (the default test font
    // draws every letter as a wide square).
    final font = FontLoader(AppTheme.fontFamily);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']) {
      font.addFont(rootBundle.load('assets/fonts/PlusJakartaSans-$w.ttf'));
    }
    await font.load();
    SharedPreferences.setMockInitialValues({});
    PackageInfo.setMockInitialValues(
      appName: 'CivicBuddy',
      packageName: 'com.example.my_app',
      version: '1.8.31',
      buildNumber: '47',
      buildSignature: '',
    );
    // Not signed in; nothing here talks to the network.
    await Supabase.initialize(
      url: 'https://example.supabase.co',
      publishableKey: 'test-key',
    );
  });

  final screens = <String, Widget Function()>{
    'Login': () => const LoginScreen(),
    'Home': () => const HomeScreen(),
    'Profile': () => const ProfileScreen(),
    'About': () => const AboutScreen(),
    'New survey': () => const StartSurveyScreen(),
  };

  for (final screen in screens.entries) {
    for (final size in _sizes.entries) {
      for (final scale in [1.0, 1.3]) {
        testWidgets('${screen.key} fits ${size.key} at text ×$scale', (
          tester,
        ) async {
          await _pump(tester, screen.value(), size.value, scale);
          expect(tester.takeException(), isNull);
        });
      }
    }
  }

  testWidgets('Survey steps and dark mode fit a small phone', (tester) async {
    await _pump(
      tester,
      const StartSurveyScreen(),
      const Size(320, 568),
      1.3,
      theme: AppTheme.dark(),
    );
    for (final step in ['Interviews', 'Review']) {
      await tester.tap(find.textContaining(step).first);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(tester.takeException(), isNull);
    }
    expect(find.text('Complete & End Survey'), findsOneWidget);
  });

  testWidgets('bottom navigation reaches every tab, through Map and back', (
    tester,
  ) async {
    // Connectivity reports "no network", so the map shows its offline
    // message instead of calling the server.
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('dev.fluttercommunity.plus/connectivity'),
      (call) async => call.method == 'check' ? ['none'] : null,
    );
    await _pump(tester, const MainShell(), const Size(393, 852), 1.0);

    Future<void> go(String tab, Finder expected) async {
      await tester.tap(find.text(tab).last);
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(milliseconds: 100));
      }
      expect(expected.hitTestable(), findsOneWidget, reason: tab);
    }

    final map = find.text('Survey map');
    final surveys = find.text('My surveys');
    final profile = find.byType(ProfileScreen);
    final home = find.byType(HomeScreen);

    await go('Map', map);
    await go('Home', home);
    await go('Map', map);
    await go('Surveys', surveys);
    await go('Map', map);
    await go('Profile', profile);
    await go('Map', map);
    await go('Home', home);
    await go('Profile', profile);
    await go('Surveys', surveys);
    await go('Home', home);
    expect(tester.takeException(), isNull);
  });

  test('latest release note is the highest published version', () {
    final note = UpdateService.parseLatestNote([
      {'tag_name': 'v1.9.0', 'prerelease': true, 'body': '- beta'},
      {
        'tag_name': 'v1.8.32',
        'published_at': '2026-12-10T08:00:00Z',
        'html_url': 'https://example.com/r',
        'body':
            '## Changes\n- **New** home bell\n- Faster map\n'
            'Release CivicBuddy v1.8.32',
      },
      {'tag_name': 'v1.8.4', 'body': '- old'},
    ])!;
    expect(note.version, '1.8.32');
    expect(note.changes, ['New home bell', 'Faster map']);
    expect(note.publishedAt, isNotNull);
    expect(UpdateService.isNewer('1.8.32', '1.8.31'), isTrue);
    expect(UpdateService.isNewer('v1.8.31', '1.8.31'), isFalse);
  });

  testWidgets('bell shows 1 and opens the update message', (tester) async {
    final note = ReleaseNote(
      version: '1.8.32',
      changes: const ['New home bell', 'Faster map'],
      publishedAt: DateTime(2026, 12, 10),
      url: 'https://example.com/r',
    );
    AppNotifications.items.value = [
      AppNotification(
        id: 'update-test-1.8.32',
        title: 'New version 1.8.32 is available',
        summary: 'Tap to see what changed.',
        note: note,
        isUpdate: true,
      ),
    ];
    AppNotifications.unread.value = 1;

    await _pump(
      tester,
      const Scaffold(body: Center(child: NotificationBell())),
      const Size(360, 640),
      1.3,
    );
    expect(find.text('1'), findsOneWidget);

    await tester.tap(find.byType(NotificationBell));
    await tester.pumpAndSettle();
    expect(find.text('New version 1.8.32 is available'), findsOneWidget);
    expect(find.text('Faster map'), findsNothing);

    await tester.tap(find.text('New version 1.8.32 is available'));
    await tester.pumpAndSettle();
    expect(find.text('Faster map'), findsOneWidget);
    expect(AppNotifications.unread.value, 0);

    // Closing the sheet clears the read message.
    await tester.tapAt(const Offset(10, 10));
    await tester.pumpAndSettle();
    expect(AppNotifications.items.value, isEmpty);
    await tester.tap(find.byType(NotificationBell));
    await tester.pumpAndSettle();
    expect(find.text('You’re all caught up'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  test('trash items count points, photos and interviews by kind', () {
    final points = [
      {
        'photos': [{}, {}],
      },
      {
        'photos': [{}],
      },
    ];
    final draft = TrashItem(
      kind: TrashKind.draft,
      surveyId: 'S1',
      deletedAt: DateTime.now().subtract(const Duration(days: 2)),
      data: {
        'points': points,
        'interviews': [{}],
      },
      folder: Directory('x'),
    );
    expect(draft.counts, (points: 2, photos: 3, interviews: 1));
    expect(draft.daysLeft, 28);

    final queued = TrashItem(
      kind: TrashKind.queued,
      surveyId: 'S2',
      deletedAt: DateTime.now(),
      data: {
        'submission': {
          'points': points,
          'citizens': [{}, {}],
        },
      },
      folder: Directory('x'),
    );
    expect(queued.counts, (points: 2, photos: 3, interviews: 2));

    final uploaded = TrashItem(
      kind: TrashKind.uploaded,
      surveyId: 'S3',
      deletedAt: DateTime.now().subtract(const Duration(days: 40)),
      data: {
        'survey_data': {'points': points, 'citizen': {}},
      },
      folder: Directory('x'),
    );
    expect(uploaded.counts, (points: 2, photos: 3, interviews: 1));
    expect(uploaded.daysLeft, 0);
  });

  testWidgets('empty Trash fits a small phone', (tester) async {
    await _pump(tester, const TrashScreen(), const Size(320, 568), 1.3);
    expect(find.text('Trash is empty'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('What’s new dropdown leaves the spinner', (tester) async {
    await _pump(tester, const AboutScreen(), const Size(393, 852), 1.0);
    await tester.tap(find.text('What’s new'));
    await tester.pump();
    // No network in tests: the request fails and the dropdown must show
    // the result (here the "could not load" message), not spin forever.
    await tester.runAsync(() => Future.delayed(const Duration(seconds: 2)));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not load the latest update'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('My surveys reloads after a submit, when the tab is shown', (
    tester,
  ) async {
    final visible = ValueNotifier(false);
    addTearDown(visible.dispose);
    await _pump(
      tester,
      ValueListenableBuilder<bool>(
        valueListenable: visible,
        builder: (_, on, child) => TickerMode(enabled: on, child: child!),
        child: const PreviousSurveysScreen(),
      ),
      const Size(393, 852),
      1.0,
    );
    final loads = PreviousSurveysScreen.debugLoads;

    // Submitted while the tab is hidden: no download yet.
    SurveyService.changes.value++;
    await tester.pump();
    expect(PreviousSurveysScreen.debugLoads, loads);

    // Tab opened: reloads once.
    visible.value = true;
    await tester.pump();
    await tester.pump();
    expect(PreviousSurveysScreen.debugLoads, loads + 1);

    // Opened again with nothing new: no download.
    visible.value = false;
    await tester.pump();
    visible.value = true;
    await tester.pump();
    await tester.pump();
    expect(PreviousSurveysScreen.debugLoads, loads + 1);

    // Submitted while on screen: reloads at once.
    SurveyService.changes.value++;
    await tester.pump();
    expect(PreviousSurveysScreen.debugLoads, loads + 2);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
  });

  testWidgets('logo stays square in the update download dialog', (
    tester,
  ) async {
    await _pump(
      tester,
      const Scaffold(
        body: Center(
          child: AlertDialog(
            icon: AppLogo(size: 56),
            title: Text('Downloading Update'),
          ),
        ),
      ),
      const Size(393, 852),
      1.0,
    );
    // AlertDialog stretches its icon to the full width; the logo must not.
    expect(tester.getSize(find.byType(Image)), const Size(56, 56));
  });
}
