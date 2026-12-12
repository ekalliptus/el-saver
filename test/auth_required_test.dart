import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:el_saver/src/core/error/failure.dart';
import 'package:el_saver/src/core/services/language_service.dart';
import 'package:el_saver/src/core/utils/app_constants.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/download_error_classifier.dart';

void main() {
  test('auth classifier identifies private or restricted platform responses', () {
    final instagram = DownloadErrorClassifier.classify(
      'This content is only available for registered users who follow this account',
      'https://instagram.com/p/x',
    );
    expect(instagram, isA<AuthRequiredFailure>());
    expect(
        (instagram as AuthRequiredFailure).platform, SocialPlatform.instagram);

    final music = DownloadErrorClassifier.classify(
      'Sign in to confirm your age',
      'https://music.youtube.com/watch?v=x',
    );
    expect((music as AuthRequiredFailure).platform, SocialPlatform.youtube);
  });

  test('restricted content messages contain no end-user login instructions',
      () async {
    SharedPreferences.setMockInitialValues({});
    for (final lang in SupportedLanguage.values) {
      await LanguageService.instance.changeLanguage(lang);
      final msg = AppStrings.authRequiredMessage('Instagram').toLowerCase();
      expect(msg.contains('login sekali'), isFalse);
      expect(msg.contains('log in once'), isFalse);
      expect(msg.contains('akun & cookies'), isFalse);
    }
    await LanguageService.instance.changeLanguage(SupportedLanguage.indonesian);
  });

  test(
      'bot challenge, geo restriction, and unsupported Threads are classified separately',
      () {
    expect(
      DownloadErrorClassifier.classify(
        'youtube asked the processing instance to prove that it is not a bot',
        'https://youtube.com/watch?v=x',
      ),
      isNot(isA<AuthRequiredFailure>()),
    );
    expect(
      DownloadErrorClassifier.classify(
        'This content is not available in your country',
        'https://bilibili.tv/id/video/1',
      ),
      isNot(isA<AuthRequiredFailure>()),
    );
    expect(
      DownloadErrorClassifier.classify(
        'Unsupported URL',
        'https://threads.net/@x/post/y',
      ),
      isNot(isA<AuthRequiredFailure>()),
    );
  });
}
