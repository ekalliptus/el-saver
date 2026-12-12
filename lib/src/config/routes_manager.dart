import 'package:flutter/material.dart';
import 'dart:developer' as developer;

import '../features/settings/presentation/screens/legal_screen.dart';
import '../features/settings/presentation/screens/settings_screen.dart';
import '../features/social_videos_downloader/presentation/screens/downloads_screen.dart';
import '../features/social_videos_downloader/presentation/widgets/downloads_screen/view_video_screen.dart';
import '../features/shell/main_shell_screen.dart';
import '../features/splash/splash_screen.dart';
import '../features/onboarding/onboarding_screen.dart';
import 'page_transitions.dart';
import '../features/whatsapp_status/presentation/screens/whatsapp_status_screen.dart';

import '../core/screens/permission_setup_screen.dart';
import '../features/premium/presentation/screens/premium_purchase_screen.dart';
import '../features/premium/presentation/screens/purchase_history_screen.dart';
import '../core/services/premium_service.dart';

class Routes {
  static const String splash = "/splash";
  static const String onboarding = "/onboarding";
  static const String downloader = "/downloader";
  static const String downloads = "/downloads";
  static const String viewVideo = "/viewVideo";
  static const String permissionSetup = "/permissionSetup";
  static const String settings = "/settings";
  static const String legal = "/legal";
  static const String whatsappStatus = "/whatsappStatus";
  static const String premiumPurchase = "/premiumPurchase";
  static const String premiumHistory = "/premiumHistory";
}

class AppRounter {
  static Route? getRoute(RouteSettings setting) {
    developer.log('🚀 AppRouter.getRoute called for: ${setting.name}',
        name: 'AppRouter');

    switch (setting.name) {
      case Routes.onboarding:
        return PageTransitions.slideUp(const OnboardingScreen(), setting);
      case Routes.splash:
        developer.log('✅ Creating SplashScreen route', name: 'AppRouter');
        return MaterialPageRoute(builder: (context) {
          developer.log('🎬 SplashScreen widget builder called',
              name: 'AppRouter');
          return const SplashScreen();
        });
      case Routes.downloader:
        developer.log('✅ Creating MainShellScreen route', name: 'AppRouter');
        return MaterialPageRoute(
            builder: (context) => const MainShellScreen());
      case Routes.downloads:
        developer.log('✅ Creating DownloadsScreen route', name: 'AppRouter');
        return MaterialPageRoute(builder: (context) => const DownloadsScreen());
      case Routes.whatsappStatus:
        return MaterialPageRoute(
            builder: (context) => const WhatsappStatusScreen());
      case Routes.premiumPurchase:
        // Resume support: pass an OrderInfo to reopen a pending order.
        final resumed = setting.arguments is OrderInfo
            ? setting.arguments as OrderInfo
            : null;
        return MaterialPageRoute(
            builder: (context) =>
                PremiumPurchaseScreen(resumeOrder: resumed));
      case Routes.premiumHistory:
        return MaterialPageRoute(
            builder: (context) => const PurchaseHistoryScreen());
      case Routes.viewVideo:
        developer.log('✅ Creating ViewVideoScreen route', name: 'AppRouter');
        return MaterialPageRoute(
            builder: (context) => ViewVideoScreen(
                  videoPath: setting.arguments as String,
                ));
      case Routes.permissionSetup:
        developer.log('✅ Creating PermissionSetupScreen route',
            name: 'AppRouter');
        return MaterialPageRoute(
            builder: (context) => const PermissionSetupScreen());
      case Routes.settings:
        return MaterialPageRoute(
            builder: (context) => const SettingsScreen());
      case Routes.legal:
        final tab = setting.arguments is int ? setting.arguments as int : 0;
        return MaterialPageRoute(
            builder: (context) => LegalScreen(initialTab: tab));
      default:
        developer.log('❌ Unknown route: ${setting.name}', name: 'AppRouter');
        return null;
    }
  }
}
