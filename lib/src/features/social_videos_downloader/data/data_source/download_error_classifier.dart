import '../../../../core/error/failure.dart';
import '../../../../core/utils/app_constants.dart';
import '../../../../core/utils/app_strings.dart';
import '../../domain/entities/download_item.dart';

class DownloadErrorClassifier {
  static bool isRateLimited(String rawMessage) {
    final message = rawMessage.toLowerCase();
    return message.contains('http error 429') ||
        message.contains('429: too many requests') ||
        message.contains('too many requests') ||
        message.contains('rate limit') ||
        message.contains('rate-limit') ||
        message.contains('terlalu banyak permintaan') ||
        message.contains('please wait a few minutes') ||
        (message.contains('429') &&
            (message.contains('limit') ||
                message.contains('many requests') ||
                message.contains('dibatasi')));
  }

  static Failure classify(String rawMessage, String sourceUrl,
      {String sourceCode = ''}) {
    final message = rawMessage.toLowerCase();
    final detected = DownloadItem.detectPlatform(sourceUrl);
    final platform = detected == SocialPlatform.youtubeMusic
        ? SocialPlatform.youtube
        : detected;

    if (isRateLimited(message)) {
      return TooManyRequestsFailure(
        message: AppStrings.rateLimitedMessage(_name(platform)),
      );
    }

    final excluded = message.contains('not a bot') ||
        message.contains('prove that it') ||
        message.contains('not available in your country') ||
        message.contains('geo') ||
        message.contains('drm') ||
        message.contains('unsupported') ||
        message.contains('invalid url');
    if (!excluded && _requiresLogin(message)) {
      return AuthRequiredFailure(
        platform: platform,
        sourceCode: sourceCode,
        message: AppStrings.authRequiredMessage(_name(platform)),
      );
    }
    return ServerFailure(message: rawMessage);
  }

  static bool _requiresLogin(String message) =>
      message.contains('login required') ||
      message.contains('log in') ||
      message.contains('sign in') ||
      message.contains('registered users') ||
      message.contains('login page') ||
      message.contains('private account') ||
      message.contains('requires authentication') ||
      message.contains('age-restricted') ||
      message.contains('members-only') ||
      message.contains('members only');

  static String _name(SocialPlatform platform) =>
      DownloadItem.platformNameOf(platform);
}
