import 'dart:async';

import 'package:el_saver/src/container_injector.dart';
import 'package:el_saver/src/core/services/app_readiness.dart';
import 'package:el_saver/src/core/services/premium_service.dart';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:google_mobile_ads/google_mobile_ads.dart';

/// Full-screen ad on app open / return-from-background. Shown at natural
/// open transitions; capped by a short min-gap so rapid background/foreground
/// cycles don't stack impressions back-to-back.
class AppOpenAdService with WidgetsBindingObserver {
  AppOpenAdService._();
  static final AppOpenAdService instance = AppOpenAdService._();

  static const _testAdUnitId = 'ca-app-pub-3940256099942544/9257395921';

  AppOpenAd? _loaded;
  bool _loading = false;
  bool _showing = false;
  DateTime? _loadedAt;
  // AdMob app-open creatives expire after 4 hours.
  static const _maxAge = Duration(hours: 4);
  // Never immediately re-show after the last dismissal.
  static const _minGap = Duration(minutes: 1);
  DateTime? _lastShownAt;

  @visibleForTesting
  bool Function()? testEnabledOverride;

  @visibleForTesting
  Future<void> Function()? testShowOverride;

  @visibleForTesting
  DateTime Function() clock = DateTime.now;

  @visibleForTesting
  void resetForTest() {
    _loaded?.dispose();
    _loaded = null;
    _loading = false;
    _showing = false;
    _loadedAt = null;
    _lastShownAt = null;
    testEnabledOverride = null;
    testShowOverride = null;
    clock = DateTime.now;
  }

  bool get _enabled {
    if (testEnabledOverride != null) return testEnabledOverride!();
    try {
      if (sl<PremiumService>().isPremium) return false;
      final unit = _resolveAdUnitId();
      return unit != null;
    } catch (_) {
      return false;
    }
  }

  String? _resolveAdUnitId() {
    if (kDebugMode) return _testAdUnitId;
    try {
      final remote =
          FirebaseRemoteConfig.instance.getString('appopen_ad_unit_id');
      if (remote.trim().isNotEmpty) return remote.trim();
    } catch (_) {}
    return null;
  }

  Future<void> initialize() async {
    WidgetsBinding.instance.addObserver(this);
    await _preload();
  }

  Future<void> _preload() async {
    if (testShowOverride != null) return;
    if (_loading || (_loaded != null && !_isExpired)) return;
    if (!_enabled) return;
    final unitId = _resolveAdUnitId();
    if (unitId == null) return;
    _loading = true;
    try {
      await AppOpenAd.load(
        adUnitId: unitId,
        request: const AdRequest(),
        adLoadCallback: AppOpenAdLoadCallback(
          onAdLoaded: (ad) {
            _loaded = ad;
            _loadedAt = clock();
          },
          onAdFailedToLoad: (_) => _loaded = null,
        ),
      );
    } catch (_) {
      _loaded = null;
    } finally {
      _loading = false;
    }
  }

  bool get _isExpired =>
      _loadedAt == null || clock().difference(_loadedAt!) > _maxAge;

  /// Cold start: call from the splash when navigation to the home screen
  /// has settled (~600ms) so the ad never blocks first paint.
  Future<void> maybeShowOnLaunch() async {
    if (!_enabled || !AppReadiness.canPresentInterruptiveUi) return;
    if (testShowOverride == null && _loaded == null) {
      await _preload();
    }
    await Future<void>.delayed(const Duration(milliseconds: 600));
    await _show();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      _maybeShowOnResume();
    } else if (state == AppLifecycleState.paused) {
      // Preload while backgrounded so the next resume has a fresh ad.
      _preload();
    }
  }

  Future<void> _maybeShowOnResume() async {
    if (_showing || !_enabled) return;
    if (!AppReadiness.canPresentInterruptiveUi ||
        AppReadiness.isRecentlyExitedPermissionSession) {
      return;
    }
    final now = clock();
    if (_lastShownAt != null &&
        now.difference(_lastShownAt!) < _minGap) {
      return;
    }
    if (testShowOverride == null && _loaded == null) {
      await _preload();
      if (_loaded == null) return;
    }
    await _show();
  }

  Future<void> _show() async {
    // Never cover splash, onboarding, or an active permission setup/Settings
    // session (including re-entry from Home).
    if (!AppReadiness.canPresentInterruptiveUi) return;
    if (testShowOverride != null) {
      if (_showing) return;
      _showing = true;
      _lastShownAt = clock();
      try {
        await testShowOverride!();
      } finally {
        _showing = false;
      }
      return;
    }
    final ad = _loaded;
    if (ad == null || _showing) return;
    _showing = true;
    _loaded = null;
    _lastShownAt = clock();
    var finished = false;
    void finish() {
      if (finished) return;
      finished = true;
      _showing = false;
      ad.dispose();
      _preload();
    }

    ad.fullScreenContentCallback = FullScreenContentCallback(
      onAdDismissedFullScreenContent: (_) => finish(),
      onAdFailedToShowFullScreenContent: (_, __) => finish(),
    );
    try {
      await ad.show();
    } catch (_) {
      finish();
    }
  }
}
