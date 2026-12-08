import 'package:flutter_test/flutter_test.dart';
import 'package:el_saver/src/core/services/update_service.dart';

void main() {
  test('semver: remote newer', () {
    expect(isNewerVersionName('1.6.0', '1.5.0'), isTrue);
    expect(isNewerVersionName('1.5.1', '1.5.0'), isTrue);
    expect(isNewerVersionName('2.0.0', '1.9.9'), isTrue);
    // numeric, not lexicographic
    expect(isNewerVersionName('1.10.0', '1.9.0'), isTrue);
  });

  test('semver: not newer / equal', () {
    expect(isNewerVersionName('1.5.0', '1.5.0'), isFalse);
    expect(isNewerVersionName('1.5.0', '1.6.0'), isFalse);
    expect(isNewerVersionName('1.5', '1.5.0'), isFalse); // 1.5 == 1.5.0
  });

  test('semver: tolerates build suffix / stray chars', () {
    expect(isNewerVersionName('1.6.0+8', '1.5.0+7'), isTrue);
    expect(isNewerVersionName('v1.6.0', '1.5.0'), isTrue);
  });

  test('abi apk filename selection by priority', () {
    expect(abiApkFileName(['arm64-v8a', 'armeabi-v7a']),
        'app-arm64-v8a-release.apk');
    expect(abiApkFileName(['armeabi-v7a']), 'app-armeabi-v7a-release.apk');
    expect(abiApkFileName(['x86_64']), 'app-x86_64-release.apk');
    expect(abiApkFileName([]), 'app-arm64-v8a-release.apk'); // fallback
  });

  test('candidateApkFileNames orders versioned before legacy and strips build',
      () {
    expect(
      candidateApkFileNames(['arm64-v8a'], '1.14.23+51'),
      ['el-saver-v1.14.23-arm64.apk', 'app-arm64-v8a-release.apk'],
    );
    expect(
      candidateApkFileNames(['armeabi-v7a'], 'v1.14.23'),
      ['el-saver-v1.14.23-armeabi-v7a.apk', 'app-armeabi-v7a-release.apk'],
    );
    expect(
      candidateApkFileNames(['x86_64'], '1.14.23'),
      ['el-saver-v1.14.23-x86_64.apk', 'app-x86_64-release.apk'],
    );
    expect(
      candidateApkFileNames([], '1.14.23'),
      ['el-saver-v1.14.23-arm64.apk', 'app-arm64-v8a-release.apk'],
    );
  });

  test('resolveApkDownloadUrl selects versioned, falls back to legacy, skips 404 ABI',
      () async {
    const base = 'https://github.com/ekalliptus/el-saver/releases/download/v1.14.23';

    final versioned = await UpdateService.resolveApkDownloadUrl(
      base: base,
      legacy: '',
      supportedAbis: ['arm64-v8a'],
      versionName: '1.14.23+51',
      headStatusProbe: (url) async =>
          url.endsWith('el-saver-v1.14.23-arm64.apk') ? 200 : 404,
    );
    expect(versioned, '$base/el-saver-v1.14.23-arm64.apk');

    final legacyFallback = await UpdateService.resolveApkDownloadUrl(
      base: base,
      legacy: '',
      supportedAbis: ['armeabi-v7a'],
      versionName: '1.14.23',
      headStatusProbe: (url) async =>
          url.endsWith('app-armeabi-v7a-release.apk') ? 200 : 404,
    );
    expect(legacyFallback, '$base/app-armeabi-v7a-release.apk');

    final missingAbi = await UpdateService.resolveApkDownloadUrl(
      base: base,
      legacy: '',
      supportedAbis: ['x86_64'],
      versionName: '1.14.23',
      headStatusProbe: (_) async => 404,
    );
    expect(missingAbi, '');

    final offlineFallback = await UpdateService.resolveApkDownloadUrl(
      base: base,
      legacy: '',
      supportedAbis: ['arm64-v8a'],
      versionName: '1.14.23',
      headStatusProbe: (_) async => null,
    );
    expect(offlineFallback, '$base/el-saver-v1.14.23-arm64.apk');
  });

  test('isTrustedUpdateUri enforces HTTPS and ekalliptus/el-saver path prefix', () {
    expect(
      UpdateService.isTrustedUpdateUri(Uri.parse(
        'https://github.com/ekalliptus/el-saver/releases/download/v1.14.23/el-saver-v1.14.23-arm64.apk',
      )),
      isTrue,
    );
    expect(
      UpdateService.isTrustedUpdateUri(Uri.parse(
        'https://objects.githubusercontent.com/github-production-release-asset-123/foo.apk',
      ), isRedirect: true),
      isTrue,
    );
    expect(
      UpdateService.isTrustedUpdateUri(Uri.parse(
        'http://github.com/ekalliptus/el-saver/releases/download/v1.14.23/a.apk',
      )),
      isFalse,
    );
    expect(
      UpdateService.isTrustedUpdateUri(Uri.parse(
        'https://github.com/evil/other-repo/releases/download/v1.0.0/evil.apk',
      )),
      isFalse,
    );
  });
}
