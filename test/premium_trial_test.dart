import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:el_saver/src/core/services/language_service.dart';
import 'package:el_saver/src/core/services/premium_service.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubAdapter implements HttpClientAdapter {
  final dynamic payload;
  _StubAdapter(this.payload);

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    return ResponseBody.fromString(
      jsonEncode(payload),
      200,
      headers: {
        Headers.contentTypeHeader: ['application/json'],
      },
    );
  }
}

Dio _mockTrialDio(dynamic payload) {
  final dio = Dio();
  dio.httpClientAdapter = _StubAdapter(payload);
  return dio;
}

void main() {
  final fixedNow = DateTime.utc(2026, 12, 4, 12, 0, 0);

  test('startTrial activates Premium only when status=active and unexpired',
      () async {
    final stored = <String, String>{};
    final service = PremiumService(
      dio: _mockTrialDio({
        'trial_key': 'ELS-1111-2222-3333',
        'status': 'active',
        'expires_at': fixedNow.add(const Duration(days: 3)).toIso8601String(),
      }),
      readStorage: (k) async => stored[k],
      writeStorage: (k, v) async => stored[k] = v,
      resolveDeviceId: () async => '0123456789abcdef',
      clock: () => fixedNow,
    );

    final ok = await service.startTrial();
    expect(ok, isTrue);
    expect(service.isPremium, isTrue);
    expect(stored['premium_license'], 'ELS-1111-2222-3333');
  });

  test('startTrial rejects expired trial even when trial_key is returned',
      () async {
    final stored = <String, String>{};
    final service = PremiumService(
      dio: _mockTrialDio({
        'trial_key': 'ELS-1111-2222-3333',
        'status': 'expired',
        'expires_at':
            fixedNow.subtract(const Duration(days: 1)).toIso8601String(),
      }),
      readStorage: (k) async => stored[k],
      writeStorage: (k, v) async => stored[k] = v,
      resolveDeviceId: () async => '0123456789abcdef',
      clock: () => fixedNow,
    );

    final ok = await service.startTrial();
    expect(ok, isFalse);
    expect(service.isPremium, isFalse);
    expect(stored.containsKey('premium_license'), isFalse);
  });

  test('startTrial rejects past expires_at or missing status field', () async {
    final pastService = PremiumService(
      dio: _mockTrialDio({
        'trial_key': 'ELS-1111-2222-3333',
        'status': 'active',
        'expires_at':
            fixedNow.subtract(const Duration(minutes: 1)).toIso8601String(),
      }),
      readStorage: (_) async => null,
      writeStorage: (_, __) async {},
      resolveDeviceId: () async => '0123456789abcdef',
      clock: () => fixedNow,
    );
    expect(await pastService.startTrial(), isFalse);
    expect(pastService.isPremium, isFalse);

    final missingStatus = PremiumService(
      dio: _mockTrialDio({'trial_key': 'ELS-1111-2222-3333'}),
      readStorage: (_) async => null,
      writeStorage: (_, __) async {},
      resolveDeviceId: () async => '0123456789abcdef',
      clock: () => fixedNow,
    );
    expect(await missingStatus.startTrial(), isFalse);
    expect(missingStatus.isPremium, isFalse);
  });

  test('pitchBody reflects live yearly per-day/per-month unit in ID and EN',
      () async {
    SharedPreferences.setMockInitialValues({});
    final prevLang = LanguageService.instance.currentLanguage;

    await LanguageService.instance.changeLanguage(SupportedLanguage.indonesian);
    expect(AppStrings.pitchBody, contains('Rp55/hari'));
    expect(AppStrings.pitchBody, isNot(contains('1.700')));

    await LanguageService.instance.changeLanguage(SupportedLanguage.english);
    expect(AppStrings.pitchBody, contains('Rp55/day'));
    expect(AppStrings.pitchBody, isNot(contains('1,700')));

    await LanguageService.instance.changeLanguage(prevLang);
  });

  test('verify activates background payment when previously non-premium and enforces stored expiry offline',
      () async {
    final stored = <String, String>{};
    final service = PremiumService(
      dio: _mockTrialDio({
        'premium': true,
        'expires_at': fixedNow.add(const Duration(days: 30)).toIso8601String(),
      }),
      readStorage: (k) async => stored[k],
      writeStorage: (k, v) async => stored[k] = v,
      resolveDeviceId: () async => '0123456789abcdef',
      clock: () => fixedNow,
    );

    expect(service.isPremium, isFalse);
    await service.verify();
    expect(service.isPremium, isTrue);
    expect(stored['premium_expires_at'], isNotNull);

    // Later clock past expiry clears cached entitlement on cold start even offline
    final expiredStored = <String, String>{
      'premium_license': 'ELS-1111-2222-3333',
      'premium_expires_at':
          fixedNow.subtract(const Duration(minutes: 5)).toIso8601String(),
    };
    final expiredService = PremiumService(
      readStorage: (k) async => expiredStored[k],
      writeStorage: (k, v) async => expiredStored[k] = v,
      resolveDeviceId: () async => '0123456789abcdef',
      clock: () => fixedNow,
    );
    await expiredService.initialize();
    expect(expiredService.isPremium, isFalse);
    expect(expiredStored['premium_license'], isEmpty);
  });
}
