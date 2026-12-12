import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:el_saver/src/config/routes_manager.dart';
import 'package:el_saver/src/core/providers/language_provider.dart';
import 'package:el_saver/src/core/services/app_settings_service.dart';
import 'package:el_saver/src/core/services/language_service.dart';
import 'package:el_saver/src/features/settings/data/settings_storage_helper.dart';
import 'package:el_saver/src/features/settings/presentation/screens/settings_screen.dart';
import 'package:el_saver/src/features/shell/floating_nav_bar.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
import 'package:el_saver/src/features/social_videos_downloader/presentation/bloc/theme_bloc/theme_bloc.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    AppSettingsService.instance.resetInMemoryForTest();
    await LanguageService.instance.changeLanguage(SupportedLanguage.indonesian);
  });

  tearDown(() async {
    AppSettingsService.instance.resetInMemoryForTest();
    await LanguageService.instance.changeLanguage(SupportedLanguage.indonesian);
  });

  group('AppSettingsService', () {
    test('loads defaults, persists preferences, and resets to defaults', () async {
      final svc = AppSettingsService.instance;
      await svc.initialize();

      expect(svc.isDarkTheme, isTrue);
      expect(svc.defaultQuality, DefaultVideoQuality.highest);
      expect(svc.autoSaveToGallery, isTrue);
      expect(svc.notificationsEnabled, isTrue);
      expect(svc.autoFetchSharedLinks, isTrue);
      expect(svc.directYoutubeExtraction, isTrue);

      await svc.setDarkTheme(false);
      await svc.setDefaultQuality(DefaultVideoQuality.p720);
      await svc.setAutoSaveToGallery(false);
      await svc.setNotificationsEnabled(false);
      await svc.setAutoFetchSharedLinks(false);
      await svc.setDirectYoutubeExtraction(false);

      svc.resetInMemoryForTest();
      await svc.initialize();

      expect(svc.isDarkTheme, isFalse);
      expect(svc.defaultQuality, DefaultVideoQuality.p720);
      expect(svc.autoSaveToGallery, isFalse);
      expect(svc.notificationsEnabled, isFalse);
      expect(svc.autoFetchSharedLinks, isFalse);
      expect(svc.directYoutubeExtraction, isFalse);

      await svc.resetToDefaults();
      expect(svc.isDarkTheme, isTrue);
      expect(svc.defaultQuality, DefaultVideoQuality.highest);
      expect(svc.autoSaveToGallery, isTrue);
      expect(svc.notificationsEnabled, isTrue);
      expect(svc.autoFetchSharedLinks, isTrue);
      expect(svc.directYoutubeExtraction, isTrue);
    });

    test('pickPreferredLink honors target height and audio priority', () async {
      final svc = AppSettingsService.instance;
      const links = [
        VideoLink(id: 'v1080', quality: '1080p', link: 'https://x/1080', height: 1080),
        VideoLink(id: 'v480', quality: '480p', link: 'https://x/480', height: 480),
        VideoLink(id: 'v720', quality: '720p', link: 'https://x/720', height: 720),
        VideoLink(
          id: 'aud',
          quality: 'Audio MP3',
          link: 'https://x/mp3',
          isAudio: true,
          mode: 'audio',
          extension: '.mp3',
        ),
      ];

      await svc.setDefaultQuality(DefaultVideoQuality.highest);
      expect(svc.pickPreferredLink(links).id, 'v1080');

      await svc.setDefaultQuality(DefaultVideoQuality.p720);
      expect(svc.pickPreferredLink(links).id, 'v720');

      await svc.setDefaultQuality(DefaultVideoQuality.p360);
      // Falls back to closest higher when nothing <= 360p exists.
      expect(svc.pickPreferredLink(links).id, 'v480');

      expect(svc.pickPreferredLink(links, preferAudio: true).id, 'aud');
    });
  });

  group('End-user login removal & routing', () {
    test('old account/login routes are removed and /settings resolves', () {
      expect(
        AppRounter.getRoute(const RouteSettings(name: '/accounts')),
        isNull,
      );
      expect(
        AppRounter.getRoute(const RouteSettings(name: '/webviewLogin')),
        isNull,
      );
      expect(
        AppRounter.getRoute(const RouteSettings(name: Routes.settings)),
        isNotNull,
      );
    });

    testWidgets('FloatingNavBar shows Pengaturan tab instead of Akun',
        (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: const SizedBox.shrink(),
            bottomNavigationBar: FloatingNavBar(
              currentIndex: 3,
              onTap: (_) {},
            ),
          ),
        ),
      );

      expect(find.text('Pengaturan'), findsOneWidget);
      expect(find.text('Akun'), findsNothing);
      expect(find.byIcon(Icons.settings_rounded), findsOneWidget);
      expect(find.byIcon(Icons.person_rounded), findsNothing);
    });
  });

  group('SettingsScreen widget tests', () {
    Widget wrapSettings({
      Future<StorageUsageSummary> Function()? loadStorageUsage,
      Future<int> Function()? clearCache,
      Future<ServerHealthResult> Function()? checkServerHealth,
    }) {
      return MultiProvider(
        providers: [
          ChangeNotifierProvider<LanguageProvider>(
            create: (_) => LanguageProvider(),
          ),
          BlocProvider<ThemeBloc>(create: (_) => ThemeBloc()),
        ],
        child: BlocBuilder<ThemeBloc, ThemeState>(
          builder: (context, themeState) {
            return MaterialApp(
              theme: themeState.themeData,
              onGenerateRoute: AppRounter.getRoute,
              home: SettingsScreen(
                loadStorageUsage: loadStorageUsage ??
                    () async => const StorageUsageSummary(
                          downloadsBytes: 5 * 1024 * 1024,
                          downloadsCount: 3,
                          cacheBytes: 512 * 1024,
                          downloadPath: '/storage/emulated/0/Download/EL-Saver',
                        ),
                clearCache: clearCache ?? () async => 512 * 1024,
                checkServerHealth: checkServerHealth ??
                    () async => const ServerHealthResult(
                          isOnline: true,
                          latencyMs: 42,
                          ytdlpVersion: '2026.03.17',
                        ),
                loadPermissions: () async => const PermissionSnapshot(
                  mediaGranted: true,
                  notificationsGranted: false,
                  installPackagesGranted: true,
                ),
                loadPackageInfo: () async => PackageInfo(
                  appName: 'EL-Saver',
                  packageName: 'com.ekalliptus.saver',
                  version: '1.14.30',
                  buildNumber: '58',
                ),
                onShareApp: () async {},
              ),
            );
          },
        ),
      );
    }

    testWidgets('renders all sections, diagnostics, and zero login UI in dark mode',
        (tester) async {
      await tester.pumpWidget(wrapSettings());
      await tester.pumpAndSettle();

      expect(find.text('Pengaturan'), findsOneWidget);
      expect(find.text('TAMPILAN'), findsOneWidget);
      expect(find.text('UNDUHAN & MEDIA'), findsOneWidget);

      expect(find.textContaining('Cookies'), findsNothing);
      expect(find.text('Belum login'), findsNothing);
      expect(find.text('Login'), findsNothing);

      final scrollable = find.byType(Scrollable).first;

      await tester.scrollUntilVisible(
        find.text('NOTIFIKASI & IZIN'),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('NOTIFIKASI & IZIN'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('PENYIMPANAN & MESIN'),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();
      expect(find.text('PENYIMPANAN & MESIN'), findsOneWidget);
      expect(find.text('Terhubung · 42 ms'), findsOneWidget);
      expect(find.text('yt-dlp 2026.03.17'), findsOneWidget);
      expect(find.text('5.0 MB'), findsOneWidget);
      expect(find.text('512 KB'), findsOneWidget);

      await tester.scrollUntilVisible(
        find.text('TENTANG & LEGAL'),
        200,
        scrollable: scrollable,
      );
      await tester.pumpAndSettle();

      expect(find.text('TENTANG & LEGAL'), findsOneWidget);
      expect(find.text('v1.14.30 (58)'), findsOneWidget);
      expect(find.text('com.ekalliptus.saver'), findsOneWidget);
    });

    testWidgets('supports theme toggle, quality selection, cache clear, and reset',
        (tester) async {
      await tester.pumpWidget(wrapSettings());
      await tester.pumpAndSettle();

      // Switch to Light mode via segmented button.
      await tester.tap(find.text('Terang'));
      await tester.pumpAndSettle();
      expect(AppSettingsService.instance.isDarkTheme, isFalse);

      // Open default quality sheet and pick 720p HD.
      await tester.scrollUntilVisible(
        find.text('Kualitas Video Default'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Kualitas Video Default'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('720p HD'));
      await tester.pumpAndSettle();
      expect(
        AppSettingsService.instance.defaultQuality,
        DefaultVideoQuality.p720,
      );

      // Toggle On-Device YouTube Extraction off.
      await tester.scrollUntilVisible(
        find.text('Ekstraksi YouTube di Perangkat'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Ekstraksi YouTube di Perangkat'));
      await tester.pumpAndSettle();
      expect(AppSettingsService.instance.directYoutubeExtraction, isFalse);

      // Trigger cache clear.
      await tester.scrollUntilVisible(
        find.text('Bersihkan Cache'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Bersihkan Cache'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Cache dibersihkan'), findsOneWidget);

      // Reset settings back to defaults.
      await tester.scrollUntilVisible(
        find.text('Reset Pengaturan ke Default'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Reset Pengaturan ke Default'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Lanjutkan'));
      await tester.pumpAndSettle();

      expect(AppSettingsService.instance.isDarkTheme, isTrue);
      expect(
        AppSettingsService.instance.defaultQuality,
        DefaultVideoQuality.highest,
      );
      expect(AppSettingsService.instance.directYoutubeExtraction, isTrue);
    });

    testWidgets('renders cleanly in light theme and switches language',
        (tester) async {
      await AppSettingsService.instance.setDarkTheme(false);
      await tester.pumpWidget(wrapSettings());
      await tester.pumpAndSettle();

      expect(find.text('Pengaturan'), findsOneWidget);
      await tester.tap(find.text('Inggris'));
      await tester.pumpAndSettle();

      expect(LanguageService.instance.currentLanguage, SupportedLanguage.english);
      expect(find.text('Settings'), findsOneWidget);
      expect(find.text('APPEARANCE'), findsOneWidget);
    });
  });
}
