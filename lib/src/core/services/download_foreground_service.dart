import 'dart:io';

import 'package:flutter/services.dart';

/// Bridges active downloads to Android's native foreground service so OS power
/// managers keep sockets awake while large server merges or downloads finish.
class DownloadForegroundService {
  DownloadForegroundService._();

  static final DownloadForegroundService instance = DownloadForegroundService._();
  static const MethodChannel _channel = MethodChannel('download_foreground');

  Future<void> start(String title) async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('start', {'title': title});
    } on MissingPluginException {
      // No-op in headless widget/unit tests.
    } on PlatformException {
      // Best-effort only: download still continues even if restricted by OS.
    } catch (_) {}
  }

  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    try {
      await _channel.invokeMethod<bool>('stop');
    } on MissingPluginException {
      // No-op in headless widget/unit tests.
    } on PlatformException {
      // Best-effort cleanup.
    } catch (_) {}
  }
}
