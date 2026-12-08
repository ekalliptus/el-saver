import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';
import 'package:firebase_remote_config/firebase_remote_config.dart';
import 'package:open_file/open_file.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:dio/dio.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'local_notification_service.dart';
import 'package:flutter/widgets.dart';

/// Compare two semver strings ("x.y.z"). Returns true if [remote] > [local].
/// Robust to missing components ("1.6" == "1.6.0") and stray build suffixes.
bool isNewerVersionName(String remote, String local) {
  List<int> parse(String v) => v
      .split('+')
      .first
      .split('.')
      .map((p) => int.tryParse(p.replaceAll(RegExp(r'[^0-9]'), '')) ?? 0)
      .toList();
  final r = parse(remote);
  final l = parse(local);
  final n = r.length > l.length ? r.length : l.length;
  for (var i = 0; i < n; i++) {
    final rv = i < r.length ? r[i] : 0;
    final lv = i < l.length ? l[i] : 0;
    if (rv != lv) return rv > lv;
  }
  return false;
}

/// Map an Android ABI to candidate release APK filenames.
/// Supports both legacy gradle names (`app-arm64-v8a-release.apk`)
/// and modern release asset names (`el-saver-vX.Y.Z-arm64.apk`).
List<String> candidateApkFileNames(List<String> supportedAbis, [String? versionName]) {
  final cleanVersion =
      versionName?.split('+').first.replaceAll(RegExp(r'[^0-9.]'), '') ?? '';
  final hasVer = cleanVersion.isNotEmpty;
  
  if (supportedAbis.contains('arm64-v8a')) {
    return [
      if (hasVer) 'el-saver-v$cleanVersion-arm64.apk',
      'app-arm64-v8a-release.apk',
    ];
  }
  if (supportedAbis.contains('armeabi-v7a')) {
    return [
      if (hasVer) 'el-saver-v$cleanVersion-armeabi-v7a.apk',
      'app-armeabi-v7a-release.apk',
    ];
  }
  if (supportedAbis.contains('x86_64')) {
    return [
      if (hasVer) 'el-saver-v$cleanVersion-x86_64.apk',
      'app-x86_64-release.apk',
    ];
  }
  return [
    if (hasVer) 'el-saver-v$cleanVersion-arm64.apk',
    'app-arm64-v8a-release.apk',
  ];
}

/// Kept for backward compatibility with existing tests/callers.
String abiApkFileName(List<String> supportedAbis) {
  return candidateApkFileNames(supportedAbis).last;
}

class UpdateService {
  Timer? _checkTimer;
  final _updateController = StreamController<UpdateInfo>.broadcast();
  String? _dismissedVersion;

  Stream<UpdateInfo> get updateStream => _updateController.stream;

  /// Only these hosts may serve update APKs or signed release redirects, so
  /// a compromised config or redirect hop cannot serve arbitrary binaries.
  static const _allowedDownloadHosts = {
    'github.com',
    'raw.githubusercontent.com',
    'objects.githubusercontent.com',
    'release-assets.githubusercontent.com',
    'api.ekalliptus.com',
    'saver.ekalliptus.com',
  };

  @visibleForTesting
  static bool isTrustedUpdateUri(Uri? uri, {bool isRedirect = false}) {
    if (uri == null || uri.scheme.toLowerCase() != 'https') return false;
    final host = uri.host.toLowerCase();
    if (!_allowedDownloadHosts.contains(host)) return false;
    if (!isRedirect &&
        (host == 'github.com' || host == 'raw.githubusercontent.com')) {
      return uri.path.startsWith('/ekalliptus/el-saver/');
    }
    return true;
  }

  Future<void> initialize() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _dismissedVersion = prefs.getString('update_dismissed_version');
    } catch (_) {
      // Dismissal memory is best-effort.
    }
    try {
      final config = FirebaseRemoteConfig.instance;
      await config.setConfigSettings(RemoteConfigSettings(
        fetchTimeout: const Duration(seconds: 10),
        minimumFetchInterval: const Duration(minutes: 5),
      ));
      await config.setDefaults({
        'latest_version_name': '1.6.0',
        'latest_version_code': 8,
        // Folder holding the split-per-abi APKs, e.g. a GitHub release:
        // https://github.com/<owner>/<repo>/releases/download/v1.6.0
        'download_url_base': '',
        // Legacy single-URL fallback (used verbatim if download_url_base empty)
        'download_url': '',
        'changelog': '',
        'is_forced': false,
        // Production interstitial ad unit. Defaulting to the REAL unit means
        // ads work on a fresh install even before the first RC fetch
        // (empty default previously -> no unit -> no preload until the
        // 5s-delayed fetch landed, and for 5+ min if that fetch failed).
        'interstitial_ad_unit_id': 'ca-app-pub-9374589831001594/5953146708',
        // Show the interstitial every Nth user download action.
        'interstitial_every_n': 2,
      });
      await config.fetchAndActivate();
      developer.log('Firebase Remote Config initialized',
          name: 'UpdateService');
    } catch (e) {
      developer.log('Remote Config init failed: $e', name: 'UpdateService');
    }
  }

  void startPeriodicCheck() {
    _checkTimer?.cancel();
    _checkTimer = Timer.periodic(const Duration(minutes: 5), (_) {
      checkForUpdate();
    });
    // Initial check after 5 seconds
    Future.delayed(const Duration(seconds: 5), checkForUpdate);
  }

  /// Remember that the user declined [versionName] so the periodic check
  /// stops re-prompting for it (forced updates keep re-prompting).
  Future<void> dismiss(String versionName) async {
    _dismissedVersion = versionName;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('update_dismissed_version', versionName);
    } catch (_) {}
  }

  Future<UpdateInfo?> checkForUpdate() async {
    try {
      final config = FirebaseRemoteConfig.instance;
      await config.fetchAndActivate();

      final latestVersionCode = config.getInt('latest_version_code');
      final latestVersionName = config.getString('latest_version_name');
      final downloadUrlBase = config.getString('download_url_base').trim();
      final legacyUrl = config.getString('download_url').trim();
      final changelog = config.getString('changelog');
      final isForcedStr = config.getString('is_forced').toLowerCase();
      final isForced = isForcedStr == 'true' || isForcedStr == '1';

      if (!isForced && latestVersionName == _dismissedVersion) return null;

      final packageInfo = await PackageInfo.fromPlatform();
      final currentCode = int.tryParse(packageInfo.buildNumber) ?? 0;

      // Compare by semver name: split-per-abi offsets the versionCode
      // (armv7 +1000 / arm64 +2000 / x86_64 +4000) so codes aren't comparable.
      final isNewer =
          isNewerVersionName(latestVersionName, packageInfo.version);

      // Resolve the right APK for this device's ABI.
      final downloadUrl = await _resolveDownloadUrl(
          downloadUrlBase, legacyUrl, latestVersionName);

      if (isNewer && downloadUrl.isNotEmpty) {
        final info = UpdateInfo(
          versionName: latestVersionName,
          versionCode: latestVersionCode,
          currentVersionCode: currentCode,
          currentVersionName: packageInfo.version,
          downloadUrl: downloadUrl,
          changelog: changelog,
          isForced: isForced,
        );
        _updateController.add(info);
        await _notifyNewVersion(latestVersionName);
        developer.log('Update available: $latestVersionName',
            name: 'UpdateService');
        return info;
      }
    } catch (e) {
      developer.log('Update check failed: $e', name: 'UpdateService');
    }
    return null;
  }

  /// Post the "new version" tray notification once per [versionName] so the
  /// 5-minute periodic check never spams the shade.
  Future<void> _notifyNewVersion(String versionName) async {
    // Foreground: the update dialog already interrupts the user.
    if (WidgetsBinding.instance.lifecycleState ==
        AppLifecycleState.resumed) {
      return;
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getString('update_notified_version') == versionName) return;
      await prefs.setString('update_notified_version', versionName);
      await LocalNotificationService.instance.showUpdateAvailable(versionName);
    } catch (_) {
      // Best-effort only.
    }
  }

  /// Resolve the download URL for [supportedAbis] against [base] / [legacy].
  /// Returns an empty string when [base] explicitly returns 404 for every ABI
  /// candidate so an un-shipped architecture does not surface a dead update
  /// prompt; falls back to the first candidate on transient/offline probes.
  @visibleForTesting
  static Future<String> resolveApkDownloadUrl({
    required String base,
    required String legacy,
    required List<String> supportedAbis,
    String? versionName,
    Future<int?> Function(String url)? headStatusProbe,
  }) async {
    if (base.isEmpty) return legacy;
    final trimmed =
        base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    final candidates = candidateApkFileNames(supportedAbis, versionName);

    Future<int?> defaultProbe(String url) async {
      final dio = Dio(BaseOptions(
        followRedirects: true,
        maxRedirects: 5,
        connectTimeout: const Duration(seconds: 5),
        receiveTimeout: const Duration(seconds: 5),
      ));
      try {
        final res = await dio.head(
          url,
          options: Options(headers: {'User-Agent': 'ELSaver/1.0'}),
        );
        return res.statusCode;
      } on DioException catch (e) {
        return e.response?.statusCode;
      } catch (_) {
        return null;
      }
    }

    final probe = headStatusProbe ?? defaultProbe;
    var allExplicitlyNotFound = true;

    for (final filename in candidates) {
      final candidateUrl = '$trimmed/$filename';
      final status = await probe(candidateUrl);
      if (status == 200) {
        return candidateUrl;
      }
      if (status != 404) {
        allExplicitlyNotFound = false;
      }
    }

    if (allExplicitlyNotFound) {
      return '';
    }
    return '$trimmed/${candidates.first}';
  }

  /// Build the download URL for this device's ABI. Prefers [base] +
  /// candidate filenames; falls back to [legacy] single URL when base is empty.
  Future<String> _resolveDownloadUrl(
      String base, String legacy, [String? versionName]) async {
    if (base.isEmpty) return legacy;
    List<String> abis = const [];
    try {
      if (Platform.isAndroid) {
        abis = (await DeviceInfoPlugin().androidInfo).supportedAbis;
      }
    } catch (e) {
      developer.log('ABI detection failed: $e', name: 'UpdateService');
    }
    return resolveApkDownloadUrl(
      base: base,
      legacy: legacy,
      supportedAbis: abis,
      versionName: versionName,
    );
  }

  Future<String?> downloadUpdate(String url,
      {Function(double)? onProgress}) async {
    try {
      final initialUri = Uri.tryParse(url);
      if (!isTrustedUpdateUri(initialUri)) {
        developer.log('Update download blocked: untrusted URL $url',
            name: 'UpdateService');
        return null;
      }
      final dir = await getTemporaryDirectory();
      final savePath = '${dir.path}/el_saver_update.apk';

      // Delete old file if exists
      final oldFile = File(savePath);
      if (oldFile.existsSync()) await oldFile.delete();

      final dio = Dio(BaseOptions(
        followRedirects: false,
        validateStatus: (code) => code != null && code >= 200 && code < 400,
        connectTimeout: const Duration(seconds: 30),
        receiveTimeout: const Duration(minutes: 10),
      ));

      Uri currentUri = initialUri!;
      Response<ResponseBody>? response;
      for (var hop = 0; hop < 5; hop++) {
        final res = await dio.get<ResponseBody>(
          currentUri.toString(),
          options: Options(
            responseType: ResponseType.stream,
            headers: {
              "Accept": "application/vnd.android.package-archive,*/*",
              "User-Agent": "ELSaver/1.0",
            },
          ),
        );
        final code = res.statusCode ?? 0;
        if (code >= 300 && code < 400) {
          await res.data?.stream.drain<void>().catchError((_) {});
          final location = res.headers.value('location');
          final nextUri =
              location != null ? currentUri.resolveUri(Uri.parse(location)) : null;
          if (!isTrustedUpdateUri(nextUri, isRedirect: true)) {
            developer.log('Update redirect blocked: $location',
                name: 'UpdateService');
            return null;
          }
          currentUri = nextUri!;
          continue;
        }
        response = res;
        break;
      }

      if (response == null || (response.statusCode ?? 500) >= 300) {
        developer.log('Download invalid: too many redirects',
            name: 'UpdateService');
        return null;
      }

      final total = int.tryParse(
              response.headers.value(Headers.contentLengthHeader) ?? '') ??
          -1;

      final raf = File(savePath).openSync(mode: FileMode.write);
      int received = 0;
      try {
        await for (final chunk in response.data!.stream) {
          raf.writeFromSync(chunk);
          received += chunk.length;
          if (onProgress != null && total > 0) {
            onProgress((received / total).clamp(0.0, 1.0));
          }
        }
      } finally {
        await raf.close();
      }
      if (onProgress != null) onProgress(1.0);

      // Validate downloaded file is actually an APK
      final file = File(savePath);
      if (!file.existsSync() || file.lengthSync() < 1000) {
        developer.log('Download invalid: file too small or missing',
            name: 'UpdateService');
        return null;
      }

      // Check APK magic bytes (PK zip header: 50 4B 03 04) using bounded seek/read
      final readHandle = file.openSync(mode: FileMode.read);
      final List<int> bytes;
      try {
        bytes = readHandle.readSync(4);
      } finally {
        readHandle.closeSync();
      }
      if (bytes.length < 4 || bytes[0] != 0x50 || bytes[1] != 0x4B) {
        developer.log('Download invalid: not an APK file',
            name: 'UpdateService');
        await file.delete();
        return null;
      }

      return savePath;
    } catch (e) {
      developer.log('Download update failed: $e', name: 'UpdateService');
      return null;
    }
  }

  /// Open the APK with the system package installer (shows the standard
  /// install popup). This is the only install path — no silent installs.
  Future<bool> installUpdateManual(String apkPath) async {
    try {
      if (Platform.isAndroid) {
        await OpenFile.open(apkPath);
        return true;
      }
    } catch (e) {
      developer.log('Manual install failed: $e', name: 'UpdateService');
    }
    return false;
  }

  void dispose() {
    _checkTimer?.cancel();
    _updateController.close();
  }
}

class UpdateInfo {
  final String versionName;
  final int versionCode;
  final int currentVersionCode;
  final String currentVersionName;
  final String downloadUrl;
  final String changelog;
  final bool isForced;

  UpdateInfo({
    required this.versionName,
    required this.versionCode,
    required this.currentVersionCode,
    required this.currentVersionName,
    required this.downloadUrl,
    this.changelog = '',
    this.isForced = false,
  });
}
