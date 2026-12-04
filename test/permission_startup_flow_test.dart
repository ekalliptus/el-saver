import 'dart:async';

import 'package:el_saver/src/config/routes_manager.dart';
import 'package:el_saver/src/core/screens/permission_setup_screen.dart';
import 'package:el_saver/src/core/services/app_open_ad_service.dart';
import 'package:el_saver/src/core/services/app_readiness.dart';
import 'package:el_saver/src/core/services/local_notification_service.dart';
import 'package:el_saver/src/core/services/permission_service.dart';
import 'package:el_saver/src/core/services/push_notification_service.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  late DateTime fakeNow;

  setUp(() {
    fakeNow = DateTime(2026, 12, 4, 20, 0, 0);
    SharedPreferences.setMockInitialValues({});
    AppReadiness.resetForTest(clock: () => fakeNow);
    AppOpenAdService.instance.resetForTest();
    AppOpenAdService.instance.clock = () => fakeNow;
    LocalNotificationService.instance.resetForTest();
  });

  tearDown(() {
    AppOpenAdService.instance.resetForTest();
    LocalNotificationService.instance.resetForTest();
    AppReadiness.resetForTest();
  });

  group('AppReadiness permission session separation', () {
    test('separates ready home state from nested permission sessions and cooldown',
        () async {
      expect(AppReadiness.isReady, isFalse);
      expect(AppReadiness.isPermissionSessionActive, isFalse);
      expect(AppReadiness.canPresentInterruptiveUi, isFalse);

      AppReadiness.markReady();
      expect(AppReadiness.isReady, isTrue);
      expect(AppReadiness.canPresentInterruptiveUi, isTrue);

      AppReadiness.beginPermissionSession();
      AppReadiness.beginPermissionSession();
      expect(AppReadiness.isReady, isTrue);
      expect(AppReadiness.isPermissionSessionActive, isTrue);
      expect(AppReadiness.canPresentInterruptiveUi, isFalse);

      var idleCompleted = false;
      final idleFuture = AppReadiness.waitUntilPermissionSessionIdle().then((_) {
        idleCompleted = true;
      });
      await Future<void>.delayed(Duration.zero);
      expect(idleCompleted, isFalse);

      AppReadiness.endPermissionSession();
      await Future<void>.delayed(Duration.zero);
      expect(AppReadiness.isPermissionSessionActive, isTrue);
      expect(idleCompleted, isFalse);

      AppReadiness.endPermissionSession();
      await idleFuture;
      expect(idleCompleted, isTrue);
      expect(AppReadiness.isReady, isTrue);
      expect(AppReadiness.isPermissionSessionActive, isFalse);
      expect(AppReadiness.canPresentInterruptiveUi, isTrue);
      expect(AppReadiness.isRecentlyExitedPermissionSession, isTrue);

      fakeNow = fakeNow.add(const Duration(seconds: 2));
      expect(AppReadiness.isRecentlyExitedPermissionSession, isTrue);

      fakeNow = fakeNow.add(const Duration(seconds: 2));
      expect(AppReadiness.isRecentlyExitedPermissionSession, isFalse);
    });
  });

  group('AppOpenAdService gating during permission/Settings flows', () {
    test('suppresses resume ads during active session and cooldown, allows after',
        () async {
      var showCount = 0;
      AppOpenAdService.instance.testEnabledOverride = () => true;
      AppOpenAdService.instance.testShowOverride = () async {
        showCount++;
      };

      // Before Home is reached: blocked.
      AppOpenAdService.instance
          .didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(showCount, 0);

      // Reached Home, then re-entered setup / opened Settings.
      AppReadiness.markReady();
      AppReadiness.beginPermissionSession();
      AppOpenAdService.instance
          .didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(showCount, 0);

      // Returned from Settings just as session ended (within 3s cooldown): blocked.
      AppReadiness.endPermissionSession();
      AppOpenAdService.instance
          .didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(showCount, 0);

      // After cooldown expires on Home: allowed.
      fakeNow = fakeNow.add(const Duration(seconds: 4));
      AppOpenAdService.instance
          .didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(showCount, 1);
    });
  });

  group('Notification services Android single-owner contract', () {
    test('PushNotificationService does not request messaging permission on Android',
        () {
      expect(
        PushNotificationService.shouldRequestMessagingPermissionForPlatform(
            TargetPlatform.android),
        isFalse,
      );
      expect(
        PushNotificationService.shouldRequestMessagingPermissionForPlatform(
            TargetPlatform.iOS),
        isTrue,
      );
    });

    test('LocalNotificationService waits for readiness and initializes without prompting',
        () async {
      var pluginInitCount = 0;
      LocalNotificationService.instance.testPluginInitialize = () async {
        pluginInitCount++;
      };

      final initFuture = LocalNotificationService.instance.initialize();
      await Future<void>.delayed(Duration.zero);
      expect(pluginInitCount, 0);

      AppReadiness.markReady();
      await initFuture;
      expect(pluginInitCount, 1);
    });
  });

  group('PermissionService single notification prompt & Settings resume', () {
    testWidgets('Allow notification asks once and skips already-granted on re-entry',
        (tester) async {
      var mediaGranted = false;
      var allFilesGranted = false;
      var notifGranted = false;
      var notifRequests = 0;
      var installChecked = true;

      final service = PermissionService.forTesting(
        checkMedia: () async => mediaGranted,
        requestMedia: () async {
          mediaGranted = true;
          return true;
        },
        checkAllFiles: () async => allFilesGranted,
        requestAllFiles: () async {
          allFilesGranted = true;
          return true;
        },
        checkNotification: () async => notifGranted,
        requestNotification: () async {
          notifRequests++;
          notifGranted = true;
          return true;
        },
        checkInstallPackages: () async => installChecked,
      );

      late BuildContext rootContext;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (ctx) {
          rootContext = ctx;
          return const Scaffold(body: SizedBox());
        }),
      ));

      final firstRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      // Media
      expect(find.text('Akses Media'), findsOneWidget);
      await tester.tap(find.text('Grant Permission'));
      await tester.pumpAndSettle();

      // All-files
      expect(find.text('Akses File Lengkap'), findsOneWidget);
      await tester.tap(find.text('Grant Permission'));
      await tester.pumpAndSettle();

      // Notification
      expect(find.text('Notifikasi'), findsOneWidget);
      await tester.tap(find.text('Grant Permission'));
      await tester.pumpAndSettle();

      // Completion
      expect(find.text('Setup Complete!'), findsOneWidget);
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await firstRun, isTrue);
      expect(notifRequests, 1);
      expect(await service.hasHandledNotificationPrompt(), isTrue);

      // Re-enter setup when only all-files access was later revoked.
      allFilesGranted = false;
      final secondRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(find.text('Akses Media'), findsNothing);
      expect(find.text('Akses File Lengkap'), findsOneWidget);
      await tester.tap(find.text('Grant Permission'));
      await tester.pumpAndSettle();

      expect(find.text('Notifikasi'), findsNothing);
      expect(find.text('Setup Complete!'), findsOneWidget);
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await secondRun, isTrue);
      expect(notifRequests, 1);
    });

    testWidgets('Deny notification asks once and is not re-asked on re-entry',
        (tester) async {
      var notifRequests = 0;
      final service = PermissionService.forTesting(
        checkMedia: () async => true,
        checkAllFiles: () async => false,
        requestAllFiles: () async => true,
        checkNotification: () async => false,
        requestNotification: () async {
          notifRequests++;
          return false;
        },
        checkInstallPackages: () async => true,
      );

      late BuildContext rootContext;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (ctx) {
          rootContext = ctx;
          return const Scaffold(body: SizedBox());
        }),
      ));

      final firstRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grant Permission')); // All files
      await tester.pumpAndSettle();
      expect(find.text('Notifikasi'), findsOneWidget);
      await tester.tap(find.text('Grant Permission')); // Deny at OS prompt
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await firstRun, isTrue);
      expect(notifRequests, 1);
      expect(await service.hasHandledNotificationPrompt(), isTrue);

      // Second run skips notification step completely.
      final secondRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grant Permission')); // All files still false
      await tester.pumpAndSettle();
      expect(find.text('Notifikasi'), findsNothing);
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await secondRun, isTrue);
      expect(notifRequests, 1);
    });

    testWidgets('Skip notification marks prompt handled and never re-prompts',
        (tester) async {
      var notifRequests = 0;
      final service = PermissionService.forTesting(
        checkMedia: () async => true,
        checkAllFiles: () async => true,
        checkNotification: () async => false,
        requestNotification: () async {
          notifRequests++;
          return true;
        },
        checkInstallPackages: () async => true,
      );

      late BuildContext rootContext;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (ctx) {
          rootContext = ctx;
          return const Scaffold(body: SizedBox());
        }),
      ));

      final firstRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Notifikasi'), findsOneWidget);
      await tester.tap(find.text('Skip'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await firstRun, isTrue);
      expect(notifRequests, 0);
      expect(await service.hasHandledNotificationPrompt(), isTrue);

      final secondRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Notifikasi'), findsNothing);
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await secondRun, isTrue);
      expect(notifRequests, 0);
    });

    testWidgets('Back on Welcome cancels cleanly without marking notification handled',
        (tester) async {
      final service = PermissionService.forTesting(
        checkMedia: () async => false,
        checkAllFiles: () async => false,
        checkNotification: () async => false,
        checkInstallPackages: () async => true,
      );

      late BuildContext rootContext;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (ctx) {
          rootContext = ctx;
          return const Scaffold(body: SizedBox());
        }),
      ));

      final resultFuture = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();

      expect(await resultFuture, isNull);
      expect(await service.hasHandledNotificationPrompt(), isFalse);
    });

    testWidgets(
        'Dismissing Notifikasi dialog via Back marks prompt handled and continues cleanly',
        (tester) async {
      var notifRequests = 0;
      final service = PermissionService.forTesting(
        checkMedia: () async => true,
        checkAllFiles: () async => true,
        checkNotification: () async => false,
        requestNotification: () async {
          notifRequests++;
          return true;
        },
        checkInstallPackages: () async => true,
      );

      late BuildContext rootContext;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (ctx) {
          rootContext = ctx;
          return const Scaffold(body: SizedBox());
        }),
      ));

      final firstRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Notifikasi'), findsOneWidget);

      // Simulate Android Back key dismissing the rationale dialog.
      Navigator.of(rootContext).pop();
      await tester.pumpAndSettle();

      expect(find.text('Setup Complete!'), findsOneWidget);
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await firstRun, isTrue);
      expect(notifRequests, 0);
      expect(await service.hasHandledNotificationPrompt(), isTrue);

      final secondRun = service.requestAllPermissions(rootContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      expect(find.text('Notifikasi'), findsNothing);
      await tester.tap(find.text('Start Using App'));
      await tester.pumpAndSettle();

      expect(await secondRun, isTrue);
      expect(notifRequests, 0);
    });

    testWidgets(
        'Settings resume during all-files access suppresses app-open ad & handles unmounted pop',
        (tester) async {
      final settingsCompleter = Completer<bool>();
      var adShowCount = 0;
      AppOpenAdService.instance.testEnabledOverride = () => true;
      AppOpenAdService.instance.testShowOverride = () async {
        adShowCount++;
      };
      AppReadiness.markReady();

      final service = PermissionService.forTesting(
        checkMedia: () async => true,
        checkAllFiles: () async => false,
        requestAllFiles: () => settingsCompleter.future,
        checkNotification: () async => true,
        checkInstallPackages: () async => true,
      );

      late BuildContext setupContext;
      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) => ElevatedButton(
            onPressed: () {
              Navigator.of(ctx).push(MaterialPageRoute<void>(
                builder: (routeCtx) {
                  setupContext = routeCtx;
                  return const Scaffold(body: Text('Setup Host'));
                },
              ));
            },
            child: const Text('Open'),
          ),
        ),
      ));

      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();

      final flowFuture = service.requestAllPermissions(setupContext);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Grant Permission'));
      await tester.pump();

      expect(AppReadiness.isPermissionSessionActive, isTrue);
      // User returns from Android Settings while permission request is active.
      AppOpenAdService.instance
          .didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(adShowCount, 0);

      // Pop both the permission dialog and the Setup Host route while Settings
      // future is still pending; resolving must not throw and must end session.
      Navigator.of(setupContext).popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();
      settingsCompleter.complete(true);
      expect(await flowFuture, isFalse);
      expect(AppReadiness.isPermissionSessionActive, isFalse);
    });
  });

  group('PermissionSetupScreen widget navigation & session tests', () {
    testWidgets('First launch holds permission session >5s and enters Home once',
        (tester) async {
      var homeBuilds = 0;
      final service = PermissionService.forTesting(
        checkMedia: () async => true,
        checkAllFiles: () async => true,
        checkNotification: () async => true,
        checkInstallPackages: () async => true,
      );

      await tester.pumpWidget(MaterialApp(
        initialRoute: Routes.permissionSetup,
        onGenerateRoute: (settings) {
          if (settings.name == Routes.permissionSetup) {
            return MaterialPageRoute<void>(
              builder: (_) => PermissionSetupScreen(permissionService: service),
            );
          }
          if (settings.name == Routes.downloader) {
            return MaterialPageRoute<void>(
              builder: (_) {
                homeBuilds++;
                AppReadiness.markReady();
                return const Scaffold(body: Text('Home Shell'));
              },
            );
          }
          return null;
        },
      ));

      expect(find.text('Exit App'), findsOneWidget);
      expect(AppReadiness.isPermissionSessionActive, isTrue);
      expect(AppReadiness.canPresentInterruptiveUi, isFalse);

      // Wait longer than the 5s startup delay.
      await tester.pump(const Duration(seconds: 6));
      expect(AppReadiness.isPermissionSessionActive, isTrue);
      expect(AppReadiness.isReady, isFalse);

      await tester.tap(find.text('Setup Permissions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Start Using App'));
      await tester.pump();
      // Wait out the 1s navigation delay in _setupPermissions + route transition.
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));

      expect(find.text('Home Shell'), findsOneWidget);
      expect(homeBuilds, 1);
      expect(AppReadiness.isReady, isTrue);
      expect(AppReadiness.isPermissionSessionActive, isFalse);
    });

    testWidgets(
        'Re-entry from Home shows Back button, blocks ads, and pops back without duplicate shell',
        (tester) async {
      var homeBuilds = 0;
      var adShowCount = 0;
      AppOpenAdService.instance.testEnabledOverride = () => true;
      AppOpenAdService.instance.testShowOverride = () async {
        adShowCount++;
      };

      final service = PermissionService.forTesting(
        checkMedia: () async => true,
        checkAllFiles: () async => false,
        requestAllFiles: () async => true,
        checkNotification: () async => true,
        checkInstallPackages: () async => true,
      );

      await tester.pumpWidget(MaterialApp(
        home: Builder(
          builder: (ctx) {
            homeBuilds++;
            AppReadiness.markReady();
            return Scaffold(
              body: ElevatedButton(
                onPressed: () {
                  Navigator.of(ctx).pushNamed(Routes.permissionSetup);
                },
                child: const Text('Open Setup'),
              ),
            );
          },
        ),
        onGenerateRoute: (settings) {
          if (settings.name == Routes.permissionSetup) {
            return MaterialPageRoute<void>(
              builder: (_) => PermissionSetupScreen(permissionService: service),
            );
          }
          return null;
        },
      ));

      expect(homeBuilds, 1);
      expect(AppReadiness.canPresentInterruptiveUi, isTrue);

      await tester.tap(find.text('Open Setup'));
      await tester.pumpAndSettle();

      expect(find.text('Back'), findsOneWidget);
      expect(find.text('Exit App'), findsNothing);
      expect(AppReadiness.isReady, isTrue);
      expect(AppReadiness.isPermissionSessionActive, isTrue);
      expect(AppReadiness.canPresentInterruptiveUi, isFalse);

      // Simulate returning from Settings while setup screen is open.
      AppOpenAdService.instance
          .didChangeAppLifecycleState(AppLifecycleState.resumed);
      await tester.pump();
      expect(adShowCount, 0);

      // Pressing Back returns directly to the existing Home shell.
      await tester.tap(find.text('Back'));
      await tester.pumpAndSettle();
      expect(find.text('Open Setup'), findsOneWidget);
      expect(homeBuilds, 1);
      expect(AppReadiness.isPermissionSessionActive, isFalse);

      // Re-open and complete setup: still pops back to the single Home shell.
      await tester.tap(find.text('Open Setup'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Setup Permissions'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Continue'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Grant Permission'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Start Using App'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump(const Duration(seconds: 3));

      expect(find.text('Open Setup'), findsOneWidget);
      expect(homeBuilds, 1);
      expect(AppReadiness.isPermissionSessionActive, isFalse);
      expect(AppReadiness.canPresentInterruptiveUi, isTrue);
    });
  });
}
