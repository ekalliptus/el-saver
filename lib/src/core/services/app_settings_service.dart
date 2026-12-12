import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../features/social_videos_downloader/domain/entities/video_link.dart';

enum DefaultVideoQuality {
  highest(null, 'max'),
  p1080(1080, '1080'),
  p720(720, '720'),
  p480(480, '480'),
  p360(360, '360');

  final int? targetHeight;
  final String cobaltQuality;

  const DefaultVideoQuality(this.targetHeight, this.cobaltQuality);

  String get ytdlpQuality => targetHeight?.toString() ?? '1080';

  static DefaultVideoQuality fromStorage(String? value) {
    for (final item in values) {
      if (item.name == value) return item;
    }
    return DefaultVideoQuality.highest;
  }
}

class AppSettingsService extends ChangeNotifier {
  static final AppSettingsService instance = AppSettingsService._internal();
  factory AppSettingsService() => instance;
  AppSettingsService._internal();

  static const String _keyDarkTheme = 'settings_is_dark_theme';
  static const String _keyDefaultQuality = 'settings_default_quality';
  static const String _keyAutoSaveGallery = 'settings_auto_save_gallery';
  static const String _keyNotificationsEnabled =
      'settings_notifications_enabled';
  static const String _keyAutoFetchShared = 'settings_auto_fetch_shared';
  static const String _keyDirectYoutube = 'settings_direct_youtube_extraction';

  static const bool defaultDarkTheme = true;
  static const DefaultVideoQuality defaultVideoQuality =
      DefaultVideoQuality.highest;
  static const bool defaultAutoSaveGallery = true;
  static const bool defaultNotifications = true;
  static const bool defaultAutoFetchShared = true;
  static const bool defaultDirectYoutube = true;

  bool _isDarkTheme = defaultDarkTheme;
  DefaultVideoQuality _defaultQuality = defaultVideoQuality;
  bool _autoSaveToGallery = defaultAutoSaveGallery;
  bool _notificationsEnabled = defaultNotifications;
  bool _autoFetchSharedLinks = defaultAutoFetchShared;
  bool _directYoutubeExtraction = defaultDirectYoutube;

  SharedPreferences? _prefs;

  bool get isDarkTheme => _isDarkTheme;
  DefaultVideoQuality get defaultQuality => _defaultQuality;
  bool get autoSaveToGallery => _autoSaveToGallery;
  bool get notificationsEnabled => _notificationsEnabled;
  bool get autoFetchSharedLinks => _autoFetchSharedLinks;
  bool get directYoutubeExtraction => _directYoutubeExtraction;

  Future<void> initialize([SharedPreferences? prefs]) async {
    try {
      final sp = prefs ?? await SharedPreferences.getInstance();
      _prefs = sp;
      _isDarkTheme = sp.getBool(_keyDarkTheme) ?? defaultDarkTheme;
      _defaultQuality = DefaultVideoQuality.fromStorage(
        sp.getString(_keyDefaultQuality),
      );
      _autoSaveToGallery =
          sp.getBool(_keyAutoSaveGallery) ?? defaultAutoSaveGallery;
      _notificationsEnabled =
          sp.getBool(_keyNotificationsEnabled) ?? defaultNotifications;
      _autoFetchSharedLinks =
          sp.getBool(_keyAutoFetchShared) ?? defaultAutoFetchShared;
      _directYoutubeExtraction =
          sp.getBool(_keyDirectYoutube) ?? defaultDirectYoutube;
      notifyListeners();
    } catch (_) {
      // Keep default in-memory values if storage is unavailable.
    }
  }

  Future<void> setDarkTheme(bool value) async {
    if (_isDarkTheme == value) return;
    _isDarkTheme = value;
    notifyListeners();
    await _writeBool(_keyDarkTheme, value);
  }

  Future<void> setDefaultQuality(DefaultVideoQuality value) async {
    if (_defaultQuality == value) return;
    _defaultQuality = value;
    notifyListeners();
    await _writeString(_keyDefaultQuality, value.name);
  }

  Future<void> setAutoSaveToGallery(bool value) async {
    if (_autoSaveToGallery == value) return;
    _autoSaveToGallery = value;
    notifyListeners();
    await _writeBool(_keyAutoSaveGallery, value);
  }

  Future<void> setNotificationsEnabled(bool value) async {
    if (_notificationsEnabled == value) return;
    _notificationsEnabled = value;
    notifyListeners();
    await _writeBool(_keyNotificationsEnabled, value);
  }

  Future<void> setAutoFetchSharedLinks(bool value) async {
    if (_autoFetchSharedLinks == value) return;
    _autoFetchSharedLinks = value;
    notifyListeners();
    await _writeBool(_keyAutoFetchShared, value);
  }

  Future<void> setDirectYoutubeExtraction(bool value) async {
    if (_directYoutubeExtraction == value) return;
    _directYoutubeExtraction = value;
    notifyListeners();
    await _writeBool(_keyDirectYoutube, value);
  }

  Future<void> resetToDefaults([SharedPreferences? prefs]) async {
    _isDarkTheme = defaultDarkTheme;
    _defaultQuality = defaultVideoQuality;
    _autoSaveToGallery = defaultAutoSaveGallery;
    _notificationsEnabled = defaultNotifications;
    _autoFetchSharedLinks = defaultAutoFetchShared;
    _directYoutubeExtraction = defaultDirectYoutube;
    notifyListeners();

    try {
      final sp = prefs ?? _prefs ?? await SharedPreferences.getInstance();
      _prefs = sp;
      await sp.remove(_keyDarkTheme);
      await sp.remove(_keyDefaultQuality);
      await sp.remove(_keyAutoSaveGallery);
      await sp.remove(_keyNotificationsEnabled);
      await sp.remove(_keyAutoFetchShared);
      await sp.remove(_keyDirectYoutube);
    } catch (_) {
      // Ignore storage error when running in restricted test environments.
    }
  }

  @visibleForTesting
  void resetInMemoryForTest({bool notify = false}) {
    _isDarkTheme = defaultDarkTheme;
    _defaultQuality = defaultVideoQuality;
    _autoSaveToGallery = defaultAutoSaveGallery;
    _notificationsEnabled = defaultNotifications;
    _autoFetchSharedLinks = defaultAutoFetchShared;
    _directYoutubeExtraction = defaultDirectYoutube;
    _prefs = null;
    if (notify) {
      notifyListeners();
    }
  }

  VideoLink pickPreferredLink(
    List<VideoLink> links, {
    bool preferAudio = false,
  }) {
    if (links.isEmpty) {
      throw ArgumentError.value(links, 'links', 'VideoLink list cannot be empty');
    }

    final filtered = links
        .where((link) => preferAudio ? link.isAudio : !link.isAudio)
        .toList(growable: false);
    final candidates = filtered.isNotEmpty ? filtered : links;

    if (preferAudio || candidates.every((link) => link.isImage)) {
      return candidates.first;
    }

    final targetHeight = _defaultQuality.targetHeight;
    if (targetHeight == null) {
      VideoLink best = candidates.first;
      var bestHeight = _extractHeight(best) ?? -1;
      for (final candidate in candidates.skip(1)) {
        final h = _extractHeight(candidate) ?? -1;
        if (h > bestHeight) {
          best = candidate;
          bestHeight = h;
        }
      }
      return best;
    }

    for (final candidate in candidates) {
      if (_extractHeight(candidate) == targetHeight) {
        return candidate;
      }
    }

    VideoLink? closestBelow;
    var closestBelowHeight = -1;
    VideoLink? closestAbove;
    var closestAboveHeight = 1 << 30;

    for (final candidate in candidates) {
      final h = _extractHeight(candidate);
      if (h == null) continue;
      if (h < targetHeight && h > closestBelowHeight) {
        closestBelow = candidate;
        closestBelowHeight = h;
      } else if (h > targetHeight && h < closestAboveHeight) {
        closestAbove = candidate;
        closestAboveHeight = h;
      }
    }

    return closestBelow ?? closestAbove ?? candidates.first;
  }

  static final RegExp _resolutionRegex = RegExp(r'(\d{3,4})p?');

  int? _extractHeight(VideoLink link) {
    if (link.height != null && link.height! > 0) {
      return link.height;
    }
    final match = _resolutionRegex.firstMatch(link.quality);
    if (match == null) return null;
    return int.tryParse(match.group(1) ?? '');
  }

  Future<void> _writeBool(String key, bool value) async {
    try {
      final sp = _prefs ?? await SharedPreferences.getInstance();
      _prefs = sp;
      await sp.setBool(key, value);
    } catch (_) {}
  }

  Future<void> _writeString(String key, String value) async {
    try {
      final sp = _prefs ?? await SharedPreferences.getInstance();
      _prefs = sp;
      await sp.setString(key, value);
    } catch (_) {}
  }
}
