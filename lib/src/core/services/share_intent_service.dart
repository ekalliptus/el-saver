import 'dart:async';

import 'package:flutter/services.dart';

/// Captures `ACTION_SEND` text shares from Android Share Sheet and exposes the
/// extracted social media URL to the downloader UI.
class ShareIntentService {
  ShareIntentService._();

  static final ShareIntentService instance = ShareIntentService._();
  static const MethodChannel _channel = MethodChannel('share_intent');

  final StreamController<String> _controller =
      StreamController<String>.broadcast();
  bool _initialized = false;

  Stream<String> get sharedUrls => _controller.stream;

  static final RegExp _urlRegex = RegExp(
    r'''https?://[^\s<>"'`]+''',
    caseSensitive: false,
  );

  static String? extractUrl(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final match = _urlRegex.firstMatch(raw);
    if (match == null) return null;
    var candidate = match.group(0) ?? '';
    candidate = candidate.replaceFirst(RegExp(r'''[.,;:!?)\]}>"']+$'''), '');
    if (candidate.isEmpty) return null;
    final uri = Uri.tryParse(candidate);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) return null;
    return candidate;
  }

  void initialize() {
    if (_initialized) return;
    _initialized = true;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'onSharedText') {
        final url = extractUrl(call.arguments as String?);
        if (url != null) {
          _controller.add(url);
        }
      }
    });
  }

  Future<String?> consumeInitialUrl() async {
    initialize();
    try {
      final raw = await _channel.invokeMethod<String>('getInitialSharedText');
      return extractUrl(raw);
    } on MissingPluginException {
      return null;
    } on PlatformException {
      return null;
    }
  }
}
