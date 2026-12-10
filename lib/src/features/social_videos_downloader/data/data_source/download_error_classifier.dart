import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';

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

  static String? describeFailure(Object error) {
    if (error is Failure) {
      return _describeRawText(error.message);
    }
    if (error is HandshakeException || error is TlsException) {
      return AppStrings.serverTlsError;
    }
    if (error is SocketException) {
      return AppStrings.serverConnectionError;
    }
    if (error is TimeoutException) {
      return AppStrings.serverTimeoutError;
    }
    if (error is DioException) {
      switch (error.type) {
        case DioExceptionType.connectionTimeout:
        case DioExceptionType.sendTimeout:
        case DioExceptionType.receiveTimeout:
        case DioExceptionType.transformTimeout:
          return AppStrings.serverTimeoutError;
        case DioExceptionType.badCertificate:
          return AppStrings.serverTlsError;
        case DioExceptionType.connectionError:
          final inner = error.error;
          final rawLower = error.toString().toLowerCase();
          if (inner is HandshakeException ||
              inner is TlsException ||
              _looksLikeTlsError(rawLower)) {
            return AppStrings.serverTlsError;
          }
          return AppStrings.serverConnectionError;
        case DioExceptionType.badResponse:
          final statusCode = error.response?.statusCode;
          final data = error.response?.data;
          if (data is Map) {
            final errorType = data['errorType']?.toString() ?? '';
            final detail = data['detail']?.toString().trim() ?? '';
            final lower = detail.toLowerCase();
            if (errorType == 'bot-challenge' || _looksLikeBotChallenge(lower)) {
              return AppStrings.serverBotChallengeError;
            }
            if (detail.isNotEmpty) {
              if (lower.contains('only public http(s) urls are supported')) {
                return AppStrings.invalidLinkError;
              }
              if (_isSafeHumanMessage(detail)) {
                return statusCode != null && !lower.contains('http')
                    ? '$detail (HTTP $statusCode)'
                    : detail;
              }
            }
          }
          if (statusCode != null) {
            return AppStrings.serverHttpError(statusCode);
          }
          return null;
        case DioExceptionType.unknown:
          final inner = error.error;
          if (inner is HandshakeException || inner is TlsException) {
            return AppStrings.serverTlsError;
          }
          if (inner is SocketException) {
            return AppStrings.serverConnectionError;
          }
          if (inner is TimeoutException) {
            return AppStrings.serverTimeoutError;
          }
          return _describeRawText(error.toString());
        case DioExceptionType.cancel:
          return null;
      }
    }
    return _describeRawText(error.toString());
  }

  static String? _describeRawText(String raw) {
    var clean = raw.trim();
    if (clean.startsWith('Exception: ')) {
      clean = clean.substring(11).trim();
    }
    if (clean.isEmpty) return null;
    final lower = clean.toLowerCase();

    if (lower.contains('only public http(s) urls are supported')) {
      return AppStrings.invalidLinkError;
    }
    if (_looksLikeTlsError(lower)) {
      return AppStrings.serverTlsError;
    }
    if (lower.contains('socketexception') ||
        lower.contains('failed host lookup') ||
        lower.contains('connection refused') ||
        lower.contains('network is unreachable') ||
        lower.contains('connection reset by peer')) {
      return AppStrings.serverConnectionError;
    }
    if (lower.contains('timed out') || lower.contains('timeout')) {
      return AppStrings.serverTimeoutError;
    }
    if (_isLowValueInternalMessage(lower)) {
      return null;
    }
    if (_looksLikeBotChallenge(lower)) {
      return AppStrings.serverBotChallengeError;
    }
    if (_isSafeHumanMessage(clean)) {
      return clean;
    }
    return null;
  }

  static bool _looksLikeBotChallenge(String lower) =>
      lower.contains('not a bot') ||
      lower.contains('prove that it') ||
      lower.contains('bot-challenge');

  static bool _looksLikeTlsError(String lower) =>
      lower.contains('handshakeexception') ||
      lower.contains('certificate_verify_failed') ||
      lower.contains('tlsexception') ||
      lower.contains('bad certificate');

  static bool _isLowValueInternalMessage(String lower) =>
      lower.contains('empty response') ||
      lower.startsWith('cobalt error:') ||
      lower.contains('cobalt requires local processing') ||
      lower == 'yt-dlp info failed' ||
      lower == 'yt-dlp error: unknown';

  static bool _isSafeHumanMessage(String text) {
    if (text.isEmpty || text.length > 140) return false;
    final lower = text.toLowerCase();
    return !lower.contains('<html') &&
        !lower.contains('<!doctype') &&
        !lower.contains('stack trace') &&
        !lower.contains('traceback');
  }
}
