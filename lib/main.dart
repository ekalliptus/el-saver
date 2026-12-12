import 'package:flutter/material.dart';
import 'package:flutter_bloc/flutter_bloc.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';
import 'firebase_options.dart';
import 'package:el_saver/bloc_observer.dart';
import 'package:el_saver/src/container_injector.dart';
import 'package:el_saver/src/my_app.dart';
import 'package:el_saver/src/core/services/premium_service.dart';
import 'package:el_saver/src/core/services/interstitial_ad_service.dart';
import 'package:el_saver/src/core/services/app_settings_service.dart';
import 'package:el_saver/src/core/services/language_service.dart';
import 'package:el_saver/src/core/services/push_notification_service.dart';
import 'package:el_saver/src/core/services/local_notification_service.dart';
import 'dart:async';
import 'dart:developer' as developer;

void main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Separate try blocks: an AdMob failure (network, policy) must not skip
  // Firebase and vice versa.
  try {
    await MobileAds.instance.initialize();
  } catch (e) {
    developer.log('AdMob init failed (app continues): $e', name: 'Main');
  }
  try {
    await Firebase.initializeApp(
        options: DefaultFirebaseOptions.currentPlatform);
    developer.log('Firebase initialized', name: 'Main');
  } catch (e) {
    developer.log('Firebase init failed (app continues): $e', name: 'Main');
  }

  initApp();
  Bloc.observer = MyBlockObserver();

  await AppSettingsService.instance.initialize();
  await LanguageService.instance.initialize();
  await LanguageService.instance.autoDetectLanguage();
  await sl<PremiumService>().initialize();

  // First paint first: FCM getToken/requestPermission can hang for a long
  // time (flaky Play Services) — awaiting it here kept the app on the
  // splash screen and skipped ad preload + notification init entirely.
  runApp(const MyApp());
  unawaited(PushNotificationService.instance.initialize());
  unawaited(LocalNotificationService.instance.initialize());
  // Preload the first interstitial so it can show immediately when due.
  unawaited(InterstitialAdService.instance.initialize());
}
