import 'dart:async';

import 'package:flutter/foundation.dart';

/// Global startup gate. Becomes ready once the user has reached the main
/// shell — after splash → onboarding → permission setup has settled.
///
/// Separates "has reached Home" ([isReady], one-way) from "permission session
/// in progress" ([isPermissionSessionActive], reference-counted) plus a short
/// post-session cooldown ([isRecentlyExitedPermissionSession]) so returning
/// from Android Settings or re-entering setup from Home never races ads,
/// update dialogs, nudges, or promos.
class AppReadiness {
  AppReadiness._();

  static bool _ready = false;
  static Completer<void> _completer = Completer<void>();

  static int _permissionSessionDepth = 0;
  static Completer<void>? _sessionIdleCompleter;
  static DateTime? _lastPermissionSessionEndedAt;
  static DateTime Function() _clock = DateTime.now;
  static const Duration permissionResumeCooldown = Duration(seconds: 3);

  static bool get isReady => _ready;

  static bool get isPermissionSessionActive => _permissionSessionDepth > 0;

  static bool get canPresentInterruptiveUi =>
      _ready && !isPermissionSessionActive;

  static bool get isRecentlyExitedPermissionSession {
    final endedAt = _lastPermissionSessionEndedAt;
    if (endedAt == null) return false;
    final elapsed = _clock().difference(endedAt);
    if (elapsed.isNegative) return true;
    return elapsed < permissionResumeCooldown;
  }

  static Future<void> waitUntilReady() => _completer.future;

  static void markReady() {
    if (_ready) return;
    _ready = true;
    if (!_completer.isCompleted) {
      _completer.complete();
    }
  }

  static void beginPermissionSession() {
    if (_permissionSessionDepth == 0) {
      _sessionIdleCompleter = Completer<void>();
    }
    _permissionSessionDepth++;
  }

  static void endPermissionSession() {
    if (_permissionSessionDepth <= 0) return;
    _permissionSessionDepth--;
    if (_permissionSessionDepth == 0) {
      _lastPermissionSessionEndedAt = _clock();
      final completer = _sessionIdleCompleter;
      _sessionIdleCompleter = null;
      if (completer != null && !completer.isCompleted) {
        completer.complete();
      }
    }
  }

  static Future<T> runPermissionSession<T>(Future<T> Function() action) async {
    beginPermissionSession();
    try {
      return await action();
    } finally {
      endPermissionSession();
    }
  }

  static Future<void> waitUntilPermissionSessionIdle() async {
    while (_permissionSessionDepth > 0) {
      final c = _sessionIdleCompleter;
      if (c == null) break;
      await c.future;
    }
  }

  @visibleForTesting
  static void resetForTest({DateTime Function()? clock}) {
    _ready = false;
    _completer = Completer<void>();
    _permissionSessionDepth = 0;
    _sessionIdleCompleter = null;
    _lastPermissionSessionEndedAt = null;
    _clock = clock ?? DateTime.now;
  }
}
