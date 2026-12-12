import 'dart:io';

import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';

import '../../../core/helpers/dir_helper.dart';
import '../../../core/services/permission_service.dart';
import '../../../core/utils/api_config.dart';

class StorageUsageSummary {
  final int downloadsBytes;
  final int downloadsCount;
  final int cacheBytes;
  final String downloadPath;

  const StorageUsageSummary({
    required this.downloadsBytes,
    required this.downloadsCount,
    required this.cacheBytes,
    required this.downloadPath,
  });

  static const empty = StorageUsageSummary(
    downloadsBytes: 0,
    downloadsCount: 0,
    cacheBytes: 0,
    downloadPath: '',
  );
}

class ServerHealthResult {
  final bool isOnline;
  final int? latencyMs;
  final String? ytdlpVersion;
  final String? errorMessage;

  const ServerHealthResult({
    required this.isOnline,
    this.latencyMs,
    this.ytdlpVersion,
    this.errorMessage,
  });
}

class PermissionSnapshot {
  final bool mediaGranted;
  final bool notificationsGranted;
  final bool installPackagesGranted;

  const PermissionSnapshot({
    required this.mediaGranted,
    required this.notificationsGranted,
    required this.installPackagesGranted,
  });
}

class SettingsStorageHelper {
  static Future<StorageUsageSummary> computeStorageUsage() async {
    String downloadPath = '';
    var downloadsBytes = 0;
    var downloadsCount = 0;
    var cacheBytes = 0;

    try {
      downloadPath = await DirHelper.getAppPath();
      final downloadsDir = Directory(downloadPath);
      if (downloadsDir.existsSync()) {
        final stats = await _measureDirectory(downloadsDir);
        downloadsBytes = stats.bytes;
        downloadsCount = stats.files;
      }
    } catch (_) {}

    try {
      final tempDir = await getTemporaryDirectory();
      if (tempDir.existsSync()) {
        final stats = await _measureDirectory(tempDir);
        cacheBytes = stats.bytes;
      }
    } catch (_) {}

    return StorageUsageSummary(
      downloadsBytes: downloadsBytes,
      downloadsCount: downloadsCount,
      cacheBytes: cacheBytes,
      downloadPath: downloadPath,
    );
  }

  static Future<int> clearAppCache() async {
    var freedBytes = 0;
    try {
      final tempDir = await getTemporaryDirectory();
      if (!tempDir.existsSync()) return 0;

      await for (final entity in tempDir.list(followLinks: false)) {
        try {
          if (entity is File) {
            final size = await entity.length();
            await entity.delete();
            freedBytes += size;
          } else if (entity is Directory) {
            final stats = await _measureDirectory(entity);
            await entity.delete(recursive: true);
            freedBytes += stats.bytes;
          }
        } catch (_) {
          // Skip files locked by active downloads or platform services.
        }
      }
    } catch (_) {}
    return freedBytes;
  }

  static Future<ServerHealthResult> checkServerHealth({Dio? dio}) async {
    final client = dio ??
        Dio(
          BaseOptions(
            connectTimeout: const Duration(seconds: 6),
            receiveTimeout: const Duration(seconds: 6),
            sendTimeout: const Duration(seconds: 6),
          ),
        );
    final stopwatch = Stopwatch()..start();
    try {
      final response = await client.get(
        '${ApiConfig.ytdlpApiUrl}/health',
        options: Options(headers: {'Accept': 'application/json'}),
      );
      stopwatch.stop();
      final statusCode = response.statusCode ?? 0;
      if (statusCode >= 200 && statusCode < 300) {
        String? version;
        var ok = true;
        final data = response.data;
        if (data is Map) {
          ok = data['status'] == null || data['status'] == 'ok';
          final rawVersion = data['ytdlp_version']?.toString().trim();
          if (rawVersion != null &&
              rawVersion.isNotEmpty &&
              rawVersion != 'not installed') {
            version = rawVersion;
          }
        }
        return ServerHealthResult(
          isOnline: ok,
          latencyMs: stopwatch.elapsedMilliseconds,
          ytdlpVersion: version,
        );
      }
      return ServerHealthResult(
        isOnline: false,
        latencyMs: stopwatch.elapsedMilliseconds,
        errorMessage: 'HTTP $statusCode',
      );
    } catch (e) {
      stopwatch.stop();
      return ServerHealthResult(
        isOnline: false,
        errorMessage: e.toString(),
      );
    } finally {
      if (dio == null) {
        client.close();
      }
    }
  }

  static Future<PermissionSnapshot> checkPermissions([
    PermissionService? service,
  ]) async {
    final svc = service ?? PermissionService();
    var media = false;
    var notif = false;
    var install = false;

    try {
      media = await svc.hasMediaAccess();
    } catch (_) {}
    try {
      notif = await svc.hasNotificationAccess();
    } catch (_) {}
    try {
      install = await svc.hasInstallPackagesAccess();
    } catch (_) {}

    return PermissionSnapshot(
      mediaGranted: media,
      notificationsGranted: notif,
      installPackagesGranted: install,
    );
  }

  static String formatBytes(int bytes) {
    if (bytes <= 0) return '0 B';
    const units = ['B', 'KB', 'MB', 'GB'];
    var value = bytes.toDouble();
    var unitIndex = 0;
    while (value >= 1024 && unitIndex < units.length - 1) {
      value /= 1024;
      unitIndex++;
    }
    if (unitIndex == 0) {
      return '${value.toInt()} B';
    }
    return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[unitIndex]}';
  }

  static Future<({int bytes, int files})> _measureDirectory(
    Directory dir,
  ) async {
    var totalBytes = 0;
    var totalFiles = 0;
    try {
      await for (final entity
          in dir.list(recursive: true, followLinks: false)) {
        if (entity is File) {
          try {
            totalBytes += await entity.length();
            totalFiles++;
          } catch (_) {}
        }
      }
    } catch (_) {}
    return (bytes: totalBytes, files: totalFiles);
  }
}
