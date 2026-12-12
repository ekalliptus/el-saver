import 'dart:io';

import 'package:dio/dio.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

import '../utils/api_config.dart';

/// Premium entitlement backed by license codes validated on the EL-Saver
/// server. The license binds to the device's Android ID; the flag is cached
/// locally (secure storage) and re-verified against the server on startup.
class PremiumService extends ChangeNotifier {
  PremiumService({
    @visibleForTesting Dio? dio,
    @visibleForTesting Future<String?> Function(String key)? readStorage,
    @visibleForTesting
    Future<void> Function(String key, String value)? writeStorage,
    @visibleForTesting Future<String?> Function()? resolveDeviceId,
    @visibleForTesting DateTime Function()? clock,
  })  : _dioOverride = dio,
        _readStorageOverride = readStorage,
        _writeStorageOverride = writeStorage,
        _resolveDeviceIdOverride = resolveDeviceId,
        _clock = clock ?? (() => DateTime.now().toUtc());

  static const _storage = FlutterSecureStorage();
  static const _licenseStorageKey = 'premium_license';
  static const _expiresAtStorageKey = 'premium_expires_at';
  static const _deviceIdKey = 'premium_device_id';
  static const _deviceIdChannel = MethodChannel('device_id');

  final Dio? _dioOverride;
  final Future<String?> Function(String key)? _readStorageOverride;
  final Future<void> Function(String key, String value)? _writeStorageOverride;
  final Future<String?> Function()? _resolveDeviceIdOverride;
  final DateTime Function() _clock;

  Future<String?> _readKey(String key) async {
    final val = _readStorageOverride != null
        ? await _readStorageOverride(key)
        : await _storage.read(key: key);
    if (val == null || val.isEmpty) return null;
    return val;
  }

  Future<void> _writeKey(String key, String value) =>
      _writeStorageOverride != null
          ? _writeStorageOverride(key, value)
          : _storage.write(key: key, value: value);

  Future<void> _deleteKey(String key) => _writeStorageOverride != null
      ? _writeStorageOverride(key, '')
      : _storage.delete(key: key);

  Dio _buildDio() =>
      _dioOverride ??
      Dio(BaseOptions(
        connectTimeout: const Duration(seconds: 10),
        receiveTimeout: const Duration(seconds: 10),
      ));

  static const _redeemUrl = '${ApiConfig.cookieSyncUrl}/premium/redeem';
  static const _verifyUrl = '${ApiConfig.cookieSyncUrl}/premium/verify';
  static const _trialUrl = '${ApiConfig.cookieSyncUrl}/premium/trial';
  static const _packagesUrl = '${ApiConfig.cookieSyncUrl}/premium/packages';
  static const _orderUrl = '${ApiConfig.cookieSyncUrl}/premium/order';
  static const _historyUrl = '${ApiConfig.cookieSyncUrl}/premium/orders/history';

  bool _isPremium = false;
  String? _deviceId;
  String? _licenseKey;
  DateTime? _expiresAt;

  bool get isPremium => _isPremium;
  DateTime? get expiresAt => _expiresAt;

  void _setPremium(bool value) {
    if (_isPremium != value) {
      _isPremium = value;
      notifyListeners();
    }
  }

  Future<void> _saveEntitlement(String key, String? expiresAtRaw) async {
    await _writeKey(_licenseStorageKey, key);
    if (expiresAtRaw != null && expiresAtRaw.isNotEmpty) {
      await _writeKey(_expiresAtStorageKey, expiresAtRaw);
      _expiresAt = DateTime.tryParse(expiresAtRaw)?.toUtc();
    } else {
      await _deleteKey(_expiresAtStorageKey);
      _expiresAt = null;
    }
    _licenseKey = key;
    _setPremium(true);
  }

  Future<void> _clearEntitlement() async {
    await _deleteKey(_licenseStorageKey);
    await _deleteKey(_expiresAtStorageKey);
    _licenseKey = null;
    _expiresAt = null;
    _setPremium(false);
  }

  Future<void> initialize() async {
    try {
      _licenseKey = await _readKey(_licenseStorageKey);
      final expiresRaw = await _readKey(_expiresAtStorageKey);
      if (_licenseKey != null && expiresRaw != null) {
        final parsedExpiry = DateTime.tryParse(expiresRaw);
        if (parsedExpiry == null || !parsedExpiry.toUtc().isAfter(_clock())) {
          await _clearEntitlement();
        } else {
          _expiresAt = parsedExpiry.toUtc();
          _isPremium = true;
        }
      } else {
        _expiresAt = null;
        _isPremium = _licenseKey != null;
      }
      _deviceId = await _resolveDeviceId();
    } catch (e) {
      debugPrint('PremiumService init failed: $e');
    }
  }

  /// Stable per-device identifier for server-side license binding.
  /// Settings.Secure.ANDROID_ID via the native `device_id` channel — unique
  /// per device + signing key and survives OS updates. Build.ID is blended
  /// into a synthetic fallback (hashed fingerprint) so this NEVER returns
  /// null on Android; the server's legacy_device_id migration covers
  /// transitions when the id changes.
  Future<String?> _resolveDeviceId() async {
    if (_resolveDeviceIdOverride != null) return _resolveDeviceIdOverride();
    if (!Platform.isAndroid) return null;
    String? current;
    try {
      current = await _deviceIdChannel.invokeMethod<String>('androidId');
    } catch (_) {
      // Fall through to the synthetic fallback below.
    }
    if (current == null || current.isEmpty) {
      try {
        final android = await DeviceInfoPlugin().androidInfo;
        current = _fnv1a(android.fingerprint) + _fnv1a('${android.fingerprint}|els');
      } catch (_) {
        return null;
      }
    }
    if (current.isEmpty) return null;
    final normalized = current.toLowerCase();
    await _storage.write(key: _deviceIdKey, value: normalized);
    return normalized;
  }

  static String _fnv1a(String input) {
    var hash = 0x811c9dc5;
    for (final code in input.codeUnits) {
      hash = (hash ^ code) & 0xFFFFFFFF;
      hash = (hash * 0x01000193) & 0xFFFFFFFF;
    }
    return hash.toRadixString(16).padLeft(8, '0');
  }

  /// Fetches the available purchase packages from the server.
  Future<List<PremiumPackage>> fetchPackages() async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ));
    final response = await dio.get(
      _packagesUrl,
      options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
    );
    final list = (response.data['packages'] as List? ?? [])
        .whereType<Map>()
        .map((e) => PremiumPackage.fromJson(e.cast<String, dynamic>()))
        .toList();
    list.sort((a, b) => a.price.compareTo(b.price));
    return list;
  }

  /// Creates a purchase order and reserves a license for this device.
  Future<OrderInfo> createOrder(String packageId) async {
    // Lazy retry: a failed startup resolve must not permanently brick
    // purchasing for the session.
    _deviceId ??= await _resolveDeviceId();
    if (_deviceId == null) {
      throw Exception('Perangkat tidak teridentifikasi.');
    }
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ));
    final response = await dio.post(
      _orderUrl,
      options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
      data: {'device_id': _deviceId, 'package_id': packageId},
    );
    return OrderInfo.fromJson((response.data as Map).cast<String, dynamic>());
  }

  /// Polls an order; when paid, auto-activates the license on this device.
  /// Returns the order status ('pending' | 'paid'), or throws.
  Future<String> pollOrder(String orderId) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ));
    final response = await dio.get(
      '$_orderUrl/$orderId',
      options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
    );
    final data = (response.data as Map).cast<String, dynamic>();
    if (data['status'] == 'paid' && data['license_key'] is String) {
      final key = data['license_key'] as String;
      await _saveEntitlement(key, data['expires_at']?.toString());
      return 'paid';
    }
    return data['status']?.toString() ?? 'pending';
  }

  /// All orders ever created by this device (pending + paid), newest first —
  /// backs the purchase-history screen.
  Future<List<OrderHistoryItem>> fetchOrderHistory() async {
    final deviceId = _deviceId ?? await _resolveDeviceId();
    if (deviceId == null) return const [];
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ));
    final response = await dio.post(
      _historyUrl,
      options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
      data: {'device_id': deviceId},
    );
    final list = (response.data['orders'] as List? ?? [])
        .whereType<Map>()
        .map((e) => OrderHistoryItem.fromJson(e.cast<String, dynamic>()))
        .toList();
    return list;
  }

  /// Cancels a pending order: frees the device's pending-order slot and
  /// releases the reserved license server-side.
  Future<void> cancelOrder(String orderId) async {
    final deviceId = _deviceId ?? await _resolveDeviceId();
    if (deviceId == null) return;
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ));
    await dio.post(
      '$_orderUrl/cancel',
      options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
      data: {'device_id': deviceId, 'order_id': orderId},
    );
  }

  /// Re-fetches one order as a resumable [OrderInfo] (QR regenerated
  /// server-side), for continuing a pending payment.
  Future<OrderInfo> resumeOrder(String orderId) async {
    final dio = Dio(BaseOptions(
      connectTimeout: const Duration(seconds: 10),
      receiveTimeout: const Duration(seconds: 10),
    ));
    final response = await dio.get(
      '$_orderUrl/$orderId',
      options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
    );
    return OrderInfo.fromJson((response.data as Map).cast<String, dynamic>());
  }

  /// Redeems [licenseKey] for this device. Returns an error message on
  /// failure, or null on success.
  Future<String?> redeem(String licenseKey) async {
    _deviceId ??= await _resolveDeviceId();
    if (_deviceId == null) {
      return 'Perangkat tidak teridentifikasi. Coba lagi.';
    }
    try {
      final dio = _buildDio();
      final response = await dio.post(
        _redeemUrl,
        options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
        data: {
          'key': licenseKey.trim().toUpperCase(),
          'device_id': _deviceId,
        },
      );
      if (response.data is Map && response.data['premium'] == true) {
        final normalized = licenseKey.trim().toUpperCase();
        await _saveEntitlement(
          normalized,
          response.data['expires_at']?.toString(),
        );
        return null;
      }
      return 'Server menolak kunci. Coba lagi.';
    } on DioException catch (e) {
      final detail = e.response?.data;
      if (detail is Map && detail['detail'] is String) {
        return detail['detail'] as String;
      }
      if (e.response?.statusCode == 404) {
        return 'Kunci tidak dikenal. Periksa lagi atau hubungi developer.';
      }
      if (e.response?.statusCode == 409) {
        return 'Kunci sudah dipakai di perangkat lain.';
      }
      return 'Tidak bisa menghubungi server. Cek koneksi internet.';
    } catch (e) {
      return 'Terjadi kesalahan. Coba lagi.';
    }
  }

  /// Validates a `/premium/trial` payload: an expired trial still returns its
  /// `trial_key` from the server for audit/idempotency, so only `status ==
  /// 'active'` (and a non-expired `expires_at` when present) grants Premium.
  @visibleForTesting
  static bool isActiveTrialResponse(dynamic data, {DateTime? now}) {
    if (data is! Map) return false;
    final key = data['trial_key'];
    if (key is! String || key.isEmpty) return false;
    final status = data['status']?.toString().trim().toLowerCase();
    if (status != 'active') return false;
    final expiresRaw = data['expires_at']?.toString().trim();
    if (expiresRaw != null && expiresRaw.isNotEmpty) {
      final expiresAt = DateTime.tryParse(expiresRaw);
      if (expiresAt == null) return false;
      final reference = (now ?? DateTime.now()).toUtc();
      if (!expiresAt.toUtc().isAfter(reference)) return false;
    }
    return true;
  }

  /// Claims the one-time 3-day free trial for this device. Returns true
  /// when the device is premium afterwards (active trial granted & saved).
  Future<bool> startTrial() async {
    _deviceId ??= await _resolveDeviceId();
    if (_deviceId == null) return false;
    try {
      final dio = _buildDio();
      final response = await dio.post(
        _trialUrl,
        options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
        data: {
          'device_id': _deviceId,
        },
      );
      if (isActiveTrialResponse(response.data, now: _clock())) {
        final data = response.data as Map;
        final key = data['trial_key'] as String;
        await _saveEntitlement(key, data['expires_at']?.toString());
        return true;
      }
    } catch (_) {}
    return false;
  }

  /// Re-checks the entitlement against the server (handles background QRIS
  /// activation as well as revocation/expiration).
  Future<void> verify() async {
    _deviceId ??= await _resolveDeviceId();
    if (_deviceId == null) return;
    try {
      final dio = _buildDio();
      final response = await dio.post(
        _verifyUrl,
        options: Options(headers: {'X-Api-Key': ApiConfig.backendApiKey}),
        data: {
          'device_id': _deviceId,
        },
      );
      final data = response.data is Map ? response.data as Map : const {};
      final premium = data['premium'] == true;
      if (premium) {
        await _saveEntitlement(
          _licenseKey ?? 'verified',
          data['expires_at']?.toString(),
        );
      } else {
        await _clearEntitlement();
      }
    } catch (_) {
      // Offline: enforce stored expiration locally if present.
      final expiresRaw = await _readKey(_expiresAtStorageKey);
      if (expiresRaw != null) {
        final parsedExpiry = DateTime.tryParse(expiresRaw);
        if (parsedExpiry == null || !parsedExpiry.toUtc().isAfter(_clock())) {
          await _clearEntitlement();
        }
      }
    }
  }
}

/// One row of this device's purchase history.
class OrderHistoryItem {
  final String orderId;
  final String packageId;
  final String packageName;
  final int price;
  final String grossAmount;
  final String status; // 'pending' | 'paid'
  final DateTime? createdAt;
  final DateTime? paidAt;

  const OrderHistoryItem({
    required this.orderId,
    required this.packageId,
    required this.packageName,
    required this.price,
    required this.grossAmount,
    required this.status,
    this.createdAt,
    this.paidAt,
  });

  bool get isPending => status == 'pending';

  factory OrderHistoryItem.fromJson(Map<String, dynamic> json) =>
      OrderHistoryItem(
        orderId: json['order_id'] as String,
        packageId: json['package_id'] as String,
        packageName:
            json['package_name'] as String? ?? json['package_id'] as String,
        price: (json['price'] as num).toInt(),
        grossAmount: json['gross_amount']?.toString() ?? '',
        status: json['status']?.toString() ?? 'pending',
        createdAt: DateTime.tryParse(json['created_at']?.toString() ?? ''),
        paidAt: DateTime.tryParse(json['paid_at']?.toString() ?? ''),
      );
}

/// A purchasable premium package advertised by the server.
class PremiumPackage {
  final String id;
  final String name;
  final int price;
  final int? days;

  const PremiumPackage({
    required this.id,
    required this.name,
    required this.price,
    required this.days,
  });

  factory PremiumPackage.fromJson(Map<String, dynamic> json) =>
      PremiumPackage(
        id: json['id'] as String,
        name: json['name'] as String,
        price: json['price'] as int,
        days: json['days'] as int?,
      );
}

/// A pending purchase order with its dynamic QRIS payload.
class OrderInfo {
  final String orderId;
  final String packageId;
  final String packageName;
  final int price;
  final String grossAmount;
  final String qris;
  final String paymentInfo;

  const OrderInfo({
    required this.orderId,
    required this.packageId,
    required this.packageName,
    required this.price,
    required this.grossAmount,
    required this.qris,
    required this.paymentInfo,
  });

  factory OrderInfo.fromJson(Map<String, dynamic> json) => OrderInfo(
        orderId: json['order_id'] as String,
        packageId: json['package_id'] as String,
        packageName: json['package_name'] as String? ?? json['package_id'],
        price: json['price'] as int,
        grossAmount: json['gross_amount'] as String? ?? '',
        qris: json['qris'] as String? ?? '',
        paymentInfo: json['payment_info'] as String? ?? '',
      );
}
