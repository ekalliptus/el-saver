import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:el_saver/src/config/routes_manager.dart';
import 'package:el_saver/src/core/services/app_open_ad_service.dart';
import 'package:el_saver/src/core/services/app_readiness.dart';
import 'package:el_saver/src/core/services/share_intent_service.dart';
import 'package:el_saver/src/features/social_videos_downloader/presentation/screens/downloads_screen.dart';
import 'package:el_saver/src/features/social_videos_downloader/presentation/screens/downloader_screen.dart';
import 'package:el_saver/src/features/whatsapp_status/presentation/screens/whatsapp_status_screen.dart';

import 'floating_nav_bar.dart';

/// Main shell with an IndexedStack of the four main tabs — a single
/// scaffold keeps every tab's scroll position & state alive while the
/// floating nav swaps the visible page.
class MainShellScreen extends StatefulWidget {
  final int initialTab;
  const MainShellScreen({super.key, this.initialTab = 0});

  @override
  State<MainShellScreen> createState() => _MainShellScreenState();
}

class _MainShellScreenState extends State<MainShellScreen> {
  late int _current = widget.initialTab;
  DateTime? _lastBackPressTime;
  StreamSubscription<String>? _shareSub;

  static final List<Widget> _pages = [
    // Home downloader tab (shell owns the bottom nav).
    _Embed(child: const DownloaderScreen(embedded: true)),
    DownloadsScreen(),
    WhatsappStatusScreen(),
    // Akun tab.
    const _AccountsEmbed(),
  ];

  @override
  void initState() {
    super.initState();
    ShareIntentService.instance.initialize();
    _shareSub = ShareIntentService.instance.sharedUrls.listen((_) {
      if (mounted && _current != 0) {
        setState(() => _current = 0);
      }
    });
    // Main shell on screen = all startup flows (splash, onboarding,
    // permission setup) have settled. Opens the gate for startup popups
    // (FCM / local notification permission prompts, nudges, promos) and
    // fires the cold-start app-open ad here instead of at app launch.
    AppReadiness.markReady();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      AppOpenAdService.instance.maybeShowOnLaunch();
    });
  }

  @override
  void dispose() {
    _shareSub?.cancel();
    super.dispose();
  }

  void _onPopInvokedWithResult(bool didPop, dynamic result) {
    if (didPop) return;

    // 1) If not on Home tab, back press navigates to Home tab first
    if (_current != 0) {
      setState(() => _current = 0);
      return;
    }

    // 2) If already on Home tab, require double back press within 2s to exit
    final now = DateTime.now();
    if (_lastBackPressTime == null ||
        now.difference(_lastBackPressTime!) > const Duration(seconds: 2)) {
      _lastBackPressTime = now;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Tekan sekali lagi untuk keluar'),
          duration: Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    // Double-press confirmed: exit application smoothly
    SystemNavigator.pop();
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: _onPopInvokedWithResult,
      child: Scaffold(
        body: IndexedStack(index: _current, children: _pages),
        bottomNavigationBar: FloatingNavBar(
          currentIndex: _current,
          onTap: (i) => setState(() => _current = i),
        ),
      ),
    );
  }
}

/// Keep pages const where they are self-contained.
class _Embed extends StatelessWidget {
  final Widget child;
  const _Embed({required this.child});

  @override
  Widget build(BuildContext context) => child;
}

class _AccountsEmbed extends StatelessWidget {
  const _AccountsEmbed();

  @override
  Widget build(BuildContext context) {
    return Navigator(
      onGenerateRoute: (settings) => AppRounter.getRoute(
          const RouteSettings(name: Routes.accounts)),
    );
  }
}
