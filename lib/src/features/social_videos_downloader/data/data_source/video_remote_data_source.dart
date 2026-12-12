import 'package:el_saver/src/features/social_videos_downloader/data/models/video_model.dart';
import 'package:dio/dio.dart';
import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import '../../../../core/error/failure.dart';
import '../../domain/entities/download_item.dart';
import '../../../../core/helpers/dio_helper.dart';
import '../../../../core/services/app_settings_service.dart';
import '../../../../core/services/share_intent_service.dart';
import '../../../../core/utils/app_constants.dart';
import '../../../../core/utils/app_strings.dart';
import '../../../../core/utils/api_config.dart';
import '../../domain/entities/resolved_media.dart';
import '../../domain/entities/video_link.dart';
import 'download_error_classifier.dart';
import 'youtube_direct_extractor.dart';

abstract class VideoBaseRemoteDataSource {
  Future<VideoModel> getVideo(String videoLink);

  /// Resolve an audio-only (MP3) download URL for [videoLink] on demand.
  Future<String> getAudioUrl(String videoLink, {CancelToken? cancelToken});

  Future<ResolvedMedia> resolveMedia(String sourceUrl, VideoLink option,
      {CancelToken? cancelToken});

  Future<String> saveVideo({
    required String videoLink,
    required String savePath,
    ResolvedMedia? media,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  });
}

class _BotChallengeException implements Exception {
  final String message;
  const _BotChallengeException(this.message);

  @override
  String toString() => message;
}

class TiktokVideoRemoteDataSource implements VideoBaseRemoteDataSource {
  final DioHelper dioHelper;
  final YoutubeDirectExtractor? youtubeDirectExtractor;
  final Duration pollInterval;
  late final Dio _tunnelCheckDio = Dio(BaseOptions(
    connectTimeout: const Duration(seconds: 3),
    receiveTimeout: const Duration(seconds: 3),
  ));

  TiktokVideoRemoteDataSource({
    required this.dioHelper,
    this.youtubeDirectExtractor,
    this.pollInterval = const Duration(seconds: 2),
  });

  @override
  Future<VideoModel> getVideo(String videoLink) async {
    final normalizedLink =
        ShareIntentService.extractUrl(videoLink) ?? videoLink.trim();
    // Collect meaningful failures so the final error is useful.
    Object? ytdlpFailure;
    Object? ownCobaltFailure;
    Object? relevantFailure;
    TooManyRequestsFailure? rateLimitFailure;
    AuthRequiredFailure? authFailure;
    void recordFailure(Object e, {bool isYtdlp = false, bool isOwnCobalt = false}) {
      if (isYtdlp) ytdlpFailure ??= e;
      if (isOwnCobalt) ownCobaltFailure ??= e;
      relevantFailure ??= e;
      if (e is TooManyRequestsFailure) {
        rateLimitFailure ??= e;
        return;
      }
      if (e is AuthRequiredFailure) {
        authFailure ??= e;
        return;
      }
      final classified =
          DownloadErrorClassifier.classify(e.toString(), normalizedLink);
      if (classified is TooManyRequestsFailure) {
        rateLimitFailure ??= classified;
      } else if (classified is AuthRequiredFailure) {
        authFailure ??= classified;
      }
    }

    // Build the extractor candidates in an order tuned to the platform, so we
    // hit the most-likely-to-succeed source first instead of always paying the
    // yt-dlp /info leg. Each candidate is an async task returning a VideoModel.
    final tasks = _extractorsFor(
      normalizedLink,
      onOwnBackendFailure: (e, {required isYtdlp}) => recordFailure(
        e,
        isYtdlp: isYtdlp,
        isOwnCobalt: !isYtdlp,
      ),
    );

    // 1) Primary extractor first (fast, platform-specific).
    try {
      final result = await tasks.first();
      if (result.success && result.videoLinks.isNotEmpty) return result;
    } catch (e) {
      recordFailure(e);
      developer.log('Primary extractor failed: $e', name: 'VideoAPI');
      // Never hammer fallbacks or repeat requests once rate-limited (429).
      if (rateLimitFailure != null) throw rateLimitFailure!;
    }

    // 2) Race the rest in parallel — take the first that returns a usable
    //    result. This turns the old ~sequential worst-case (minutes) into
    //    roughly a single slow request.
    final rest = tasks.skip(1).toList();
    if (rest.isNotEmpty) {
      try {
        final result = await _raceExtractors(rest, recordFailure);
        if (result != null) return result;
      } catch (e) {
        recordFailure(e);
      }
    }

    if (rateLimitFailure != null) throw rateLimitFailure!;
    if (authFailure != null) throw authFailure!;
    if (relevantFailure != null) {
      developer.log('Final extractor failure: $relevantFailure',
          name: 'VideoAPI');
    }
    String? detailedMessage;
    for (final candidate in [ytdlpFailure, ownCobaltFailure, relevantFailure]) {
      if (candidate == null) continue;
      detailedMessage = DownloadErrorClassifier.describeFailure(candidate);
      if (detailedMessage != null) break;
    }
    return VideoModel(
      success: false,
      message: detailedMessage ?? ApiConfig.allApisFailed,
      srcUrl: normalizedLink,
      ogUrl: "",
      title: "Download Failed",
      picture: "",
      images: const [],
      timeTaken: DateTime.now().toString(),
      rId: DateTime.now().millisecondsSinceEpoch.toString(),
      videoLinks: const [],
    );
  }

  bool _isUnreachableNetworkError(Object error) {
    if (error is DioException) {
      return error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.badCertificate ||
          error.type == DioExceptionType.connectionTimeout ||
          (error.type == DioExceptionType.unknown &&
              (error.error is SocketException ||
                  error.error is HandshakeException ||
                  error.error is TlsException));
    }
    return error is SocketException ||
        error is HandshakeException ||
        error is TlsException;
  }

  /// Ordered extractor tasks tuned per platform. The first entry is the primary
  /// (run alone, fast); the remainder are raced in parallel as fallbacks.
  List<Future<VideoModel> Function()> _extractorsFor(
    String url, {
    void Function(Object error, {required bool isYtdlp})? onOwnBackendFailure,
  }) {
    Future<VideoModel> tikwm() => _tryGetVideoFromTikwm(url);
    Future<VideoModel> ytSequential() async {
      Object? infoError;
      try {
        final info = await _tryGetVideoInfoFromYtdlp(url);
        if (info.success && info.videoLinks.isNotEmpty) return info;
      } catch (e) {
        if (e is TooManyRequestsFailure ||
            e is AuthRequiredFailure ||
            e is _BotChallengeException) {
          onOwnBackendFailure?.call(e, isYtdlp: true);
          rethrow;
        }
        if (DownloadErrorClassifier.classify(e.toString(), url)
            is TooManyRequestsFailure) {
          onOwnBackendFailure?.call(e, isYtdlp: true);
          rethrow;
        }
        if (_isUnreachableNetworkError(e)) {
          onOwnBackendFailure?.call(e, isYtdlp: true);
          rethrow;
        }
        infoError = e;
      }
      try {
        return await _tryGetVideoFromYtdlp(url);
      } catch (e) {
        if (e is TooManyRequestsFailure ||
            e is AuthRequiredFailure ||
            e is _BotChallengeException) {
          onOwnBackendFailure?.call(e, isYtdlp: true);
          rethrow;
        }
        final chosen = (infoError != null &&
                DownloadErrorClassifier.describeFailure(e) == null &&
                DownloadErrorClassifier.describeFailure(infoError) != null)
            ? infoError
            : e;
        onOwnBackendFailure?.call(chosen, isYtdlp: true);
        if (!identical(chosen, e)) throw chosen;
        rethrow;
      }
    }

    final cobalt = <Future<VideoModel> Function()>[
      for (final instance in ApiConfig.cobaltInstances)
        () async {
          try {
            return await _tryGetVideoFromCobalt(instance, url);
          } catch (e) {
            if (Uri.tryParse(instance)?.host.toLowerCase() ==
                'api.ekalliptus.com') {
              onOwnBackendFailure?.call(e, isYtdlp: false);
            }
            rethrow;
          }
        },
    ];

    if (_isTikTokUrl(url) && ApiConfig.useTikwmFallback) {
      // TikTok: TikWM is fastest & watermark-free; fall back to cobalt/yt-dlp.
      return [tikwm, ...cobalt, ytSequential];
    }
    if (_isYoutubeUrl(url)) {
      if (youtubeDirectExtractor != null &&
          AppSettingsService.instance.directYoutubeExtraction) {
        return [
          () => youtubeDirectExtractor!.extractVideo(url),
          ytSequential,
          ...cobalt,
        ];
      }
      // YouTube: yt-dlp /info gives real qualities; cobalt as backup.
      return [ytSequential, ...cobalt];
    }
    if (_isThreadsUrl(url)) {
      // Threads: Cobalt rejects these with link.invalid; hit Rust's
      // threads-public extractor via yt-dlp /info first.
      return [ytSequential, ...cobalt];
    }
    if (_isBilibiliUrl(url)) {
      // Bilibili / Bstation (including bili.im shortlinks): Rust /info resolves
      // shortlinks and exposes real title, thumbnail, and quality choices.
      return [ytSequential, ...cobalt];
    }
    if (_isLoginGatedUrl(url)) {
      // Stories / private content: Cobalt returns link.invalid, only yt-dlp
      // with synced cookies can extract these. Try yt-dlp first.
      return [ytSequential, ...cobalt];
    }
    // Instagram/Twitter/X/Facebook: cobalt (with synced cookies) first,
    // then yt-dlp. Primary = first cobalt instance.
    return [...cobalt, ytSequential];
  }

  /// Runs [tasks] concurrently and completes with the first usable result.
  /// Individual failures are recorded but don't abort the race; returns null
  /// only when every task fails or yields no media.
  Future<VideoModel?> _raceExtractors(
    List<Future<VideoModel> Function()> tasks,
    void Function(Object) onFailure,
  ) {
    final completer = Completer<VideoModel?>();
    var remaining = tasks.length;

    for (final task in tasks) {
      task().then((result) {
        if (completer.isCompleted) return;
        if (result.success && result.videoLinks.isNotEmpty) {
          completer.complete(result);
        } else {
          if (--remaining == 0 && !completer.isCompleted) {
            completer.complete(null);
          }
        }
      }).catchError((Object e) {
        onFailure(e);
        if (--remaining == 0 && !completer.isCompleted) {
          completer.complete(null);
        }
      });
    }

    return completer.future;
  }

  bool _isYoutubeUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains("youtube.com") ||
        lower.contains("youtu.be") ||
        lower.contains("youtube-nocookie.com");
  }

  bool _isThreadsUrl(String url) {
    final host = Uri.tryParse(url)?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    return host == 'threads.net' ||
        host.endsWith('.threads.net') ||
        host == 'threads.com' ||
        host.endsWith('.threads.com');
  }

  bool _isBilibiliUrl(String url) {
    final host = Uri.tryParse(url.trim())?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    const domains = [
      'bilibili.tv',
      'biliintl.com',
      'bili.im',
      'b23.tv',
      'bilibili.com',
    ];
    return domains.any((d) => host == d || host.endsWith('.$d'));
  }

  /// Login-gated content (stories, private posts) that Cobalt can't fetch —
  /// only yt-dlp with synced cookies can, so it should lead the extractor list.
  bool _isLoginGatedUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains("/stories/") ||
        lower.contains("/story/") ||
        lower.contains("facebook.com/share") ||
        lower.contains("facebook.com/stories");
  }

  Future<VideoModel> _tryGetVideoFromCobalt(
      String instanceUrl, String videoLink) async {
    final headers = <String, dynamic>{
      "Accept": "application/json",
      "Content-Type": "application/json",
    };

    final host = Uri.tryParse(instanceUrl)?.host.toLowerCase();
    if (host == 'api.ekalliptus.com') {
      headers["Authorization"] = "Api-Key ${ApiConfig.cobaltApiKey}";
    }

    // Single request: Cobalt auto-selects the best stream up to videoQuality.
    // (Looping every lower quality per instance was the main fetch slowdown.)
    final response = await dioHelper.post(
      path: AppConstants.cobaltEndpoint,
      baseUrl: instanceUrl,
      customHeaders: headers,
      // Short connect timeout: skip dead instances fast in the fallback chain
      connectTimeout:
          const Duration(seconds: ApiConfig.cobaltConnectTimeoutSeconds),
      receiveTimeout:
          const Duration(seconds: ApiConfig.cobaltReceiveTimeoutSeconds),
      data: {
        "url": videoLink,
        "videoQuality": AppSettingsService.instance.defaultQuality.cobaltQuality,
        "filenameStyle": "basic",
        "downloadMode": "auto",
      },
    );

    if (response.data == null) {
      throw Exception("Empty response from Cobalt");
    }

    final data = response.data as Map<String, dynamic>;
    final status = data["status"] as String?;

    if (status == "local-processing") {
      throw Exception("Cobalt requires local processing; use yt-dlp fallback");
    }

    if (status == "error") {
      final error = data["error"];
      final code = error is Map ? error["code"]?.toString() : error?.toString();
      if (code != null &&
          (code.toLowerCase().contains("rate") || code.contains("429"))) {
        final platformName = DownloadItem.platformNameOf(
            DownloadItem.detectPlatform(videoLink));
        throw TooManyRequestsFailure(
            message: AppStrings.rateLimitedMessage(platformName));
      }
      if (code != null && code.contains("youtube.login")) {
        throw Exception(AppStrings.cobaltYoutubeAuthRequired);
      }
      if (code != null && code.contains("link.invalid")) {
        throw Exception(AppStrings.invalidOrUnsupportedLink);
      }
      if (code != null && code.contains("fetch.empty")) {
        throw Exception(AppStrings.cannotAccessContent);
      }
      throw Exception("Cobalt error: $code");
    }

    if (status == "redirect") {
      final directUrl = data["url"] as String? ?? "";
      if (directUrl.isNotEmpty) {
        return VideoModel.fromCobalt(data, videoLink);
      }
      throw Exception(AppStrings.tunnelNotValidForVideo);
    }

    if (status == "tunnel") {
      final tunnelUrl = data["url"] as String? ?? "";
      if (tunnelUrl.isNotEmpty && await _validateTunnelUrl(tunnelUrl)) {
        return VideoModel.fromCobalt(data, videoLink);
      }
      throw Exception(AppStrings.tunnelNotValidForVideo);
    }

    if (status == "picker") {
      return VideoModel.fromCobalt(data, videoLink);
    }

    throw Exception(AppStrings.serverCannotProcessVideo);
  }

  /// Resolve an audio-only URL on demand (direct YouTube first, then yt-dlp).
  @override
  Future<String> getAudioUrl(String videoLink, {CancelToken? cancelToken}) async {
    if (youtubeDirectExtractor != null &&
        _isYoutubeUrl(videoLink) &&
        AppSettingsService.instance.directYoutubeExtraction) {
      try {
        final resolved = await youtubeDirectExtractor!.resolveMedia(
          videoLink,
          const VideoLink(
            id: 'audio-m4a',
            quality: 'Audio',
            link: '',
            isAudio: true,
            mode: 'audio',
            extension: '.m4a',
            isDeferred: true,
          ),
          cancelToken: cancelToken,
        );
        return resolved.url;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel ||
            cancelToken?.isCancelled == true) {
          rethrow;
        }
        developer.log(
          'Direct YouTube audio resolution failed, falling back to server: $e',
          name: 'VideoAPI',
        );
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        developer.log(
          'Direct YouTube audio resolution failed, falling back to server: $e',
          name: 'VideoAPI',
        );
      }
    }

    final baseUrl = ApiConfig.ytdlpApiUrl;
    final data = await _downloadViaYtdlpJob(
      payload: {"url": videoLink, "mode": "audio"},
      cancelToken: cancelToken,
    );
    final status = data["status"] as String?;
    if (status == "tunnel" || status == "redirect") {
      var url = data["url"] as String? ?? "";
      if (url.isNotEmpty) {
        if (url.startsWith("/")) url = "$baseUrl$url"; // served file
        return url;
      }
    }
    throw Exception(data["detail"]?.toString() ?? AppStrings.failedToExtractAudio);
  }

  /// HEAD check tunnel URL to verify it will return actual data
  Future<bool> _validateTunnelUrl(String tunnelUrl) async {
    try {
      final response = await _tunnelCheckDio.head(tunnelUrl);
      if (response.statusCode != 200) return false;

      final estimated = response.headers.value('estimated-content-length');
      final contentLength = response.headers.value('content-length');

      // If Content-Length is present and > 0, it's valid
      if (contentLength != null) {
        final size = int.tryParse(contentLength) ?? 0;
        return size > 0;
      }

      // If Estimated-Content-Length is -1, Cobalt can't process this video
      if (estimated != null) {
        final size = int.tryParse(estimated) ?? -1;
        return size > 0;
      }

      // No size headers at all - assume it works (chunked streaming)
      return true;
    } catch (e) {
      developer.log("Tunnel validation failed: $e", name: "VideoAPI");
      return false;
    }
  }

  Future<VideoModel> _tryGetVideoFromTikwm(String videoLink) async {
    final response = await dioHelper.get(
      path: AppConstants.tikwmEndpoint,
      baseUrl: AppConstants.tikwmBaseUrl,
      queryParams: {"url": videoLink, "hd": "1"},
      customHeaders: {
        "Accept": "application/json",
        "User-Agent":
            "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36",
      },
    );

    if (response.data == null) {
      throw Exception("Empty response from TikWM");
    }

    final data = response.data as Map<String, dynamic>;
    if (data["code"] != 0 && data["code"] != "0") {
      throw Exception("TikWM error: ${data["msg"]}");
    }

    return VideoModel.fromTikwm(data, videoLink);
  }

  bool _isTikTokUrl(String url) {
    final lower = url.toLowerCase();
    return lower.contains("tiktok.com") ||
        lower.contains("douyin.com") ||
        lower.contains("v.douyin.com");
  }

  Never _throwClassifiedYtdlpBodyError(
    Map<dynamic, dynamic> body, {
    required String targetUrl,
    int? statusCode,
  }) {
    final platform = DownloadItem.detectPlatform(targetUrl);
    final detail = body['detail']?.toString() ?? '';
    if (statusCode == 429 || DownloadErrorClassifier.isRateLimited(detail)) {
      throw TooManyRequestsFailure(
        message: AppStrings.rateLimitedMessage(
            DownloadItem.platformNameOf(platform)),
      );
    }
    // Trust the server's own classification: a substring guess on the
    // client misses half the auth-required variants and never opens the cookie login flow.
    if (body['errorType']?.toString() == 'auth-required') {
      throw AuthRequiredFailure(
        platform: platform,
        sourceCode: 'ytdlp',
        message: detail,
      );
    }
    if (body['errorType']?.toString() == 'bot-challenge') {
      throw _BotChallengeException(AppStrings.serverBotChallengeError);
    }
    if (detail.trim().isNotEmpty) {
      final detailText = detail.trim();
      final lowerDetail = detailText.toLowerCase();
      final safeDetail = detailText.length <= 140 &&
          !lowerDetail.contains('<html') &&
          !lowerDetail.contains('<!doctype') &&
          !lowerDetail.contains('stack trace') &&
          !lowerDetail.contains('traceback');
      if (statusCode != null &&
          safeDetail &&
          !lowerDetail.contains('http') &&
          !lowerDetail.contains('only public http(s) urls are supported')) {
        throw Exception('$detailText (HTTP $statusCode)');
      }
      throw Exception(detailText);
    }
    throw Exception(AppStrings.failedToPrepareMedia);
  }

  Future<Response> _postYtdlp({
    required String path,
    required String baseUrl,
    required Map<String, dynamic> customHeaders,
    required Duration connectTimeout,
    required Duration receiveTimeout,
    required Map<String, dynamic> data,
    bool rethrowNotFound = false,
  }) async {
    try {
      return await dioHelper.post(
        path: path,
        baseUrl: baseUrl,
        customHeaders: customHeaders,
        connectTimeout: connectTimeout,
        receiveTimeout: receiveTimeout,
        data: data,
      );
    } on DioException catch (error) {
      final status = error.response?.statusCode;
      if (rethrowNotFound && status == 404) {
        rethrow;
      }
      final targetUrl = data['url']?.toString() ?? '';
      final platform = DownloadItem.detectPlatform(targetUrl);
      if (status == 429) {
        throw TooManyRequestsFailure(
          message: AppStrings.rateLimitedMessage(
              DownloadItem.platformNameOf(platform)),
        );
      }
      final body = error.response?.data;
      if (body is Map) {
        _throwClassifiedYtdlpBodyError(
          body,
          targetUrl: targetUrl,
          statusCode: status,
        );
      }
      rethrow;
    }
  }

  Future<Map<String, dynamic>> _downloadViaYtdlpJob({
    required Map<String, dynamic> payload,
    CancelToken? cancelToken,
    Duration maxWait = const Duration(seconds: 310),
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: '/jobs/download'),
        reason: 'Cancelled',
      );
    }

    final baseUrl = ApiConfig.ytdlpApiUrl;
    final targetUrl = payload['url']?.toString() ?? '';
    const postHeaders = {
      'Accept': 'application/json',
      'Content-Type': 'application/json',
      'X-Api-Key': ApiConfig.ytdlpApiKey,
    };

    Response startResp;
    try {
      startResp = await _postYtdlp(
        path: '/jobs/download',
        baseUrl: baseUrl,
        customHeaders: postHeaders,
        connectTimeout:
            const Duration(seconds: ApiConfig.ytdlpConnectTimeoutSeconds),
        receiveTimeout: const Duration(seconds: 20),
        data: payload,
        rethrowNotFound: true,
      );
    } on DioException catch (e) {
      if (e.response?.statusCode == 404) {
        // Older worker without /jobs/download: fall back to synchronous /download.
        final legacyResp = await _postYtdlp(
          path: '/download',
          baseUrl: baseUrl,
          customHeaders: postHeaders,
          connectTimeout:
              const Duration(seconds: ApiConfig.ytdlpConnectTimeoutSeconds),
          receiveTimeout: const Duration(seconds: 210),
          data: payload,
        );
        final legacyData = legacyResp.data;
        if (legacyData is Map) {
          return Map<String, dynamic>.from(legacyData);
        }
        throw Exception(AppStrings.failedToPrepareMedia);
      }
      rethrow;
    }

    if (cancelToken?.isCancelled == true) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: '/jobs/download'),
        reason: 'Cancelled',
      );
    }

    final startData = startResp.data is Map
        ? Map<String, dynamic>.from(startResp.data as Map)
        : null;
    if (startData == null) {
      throw Exception(AppStrings.failedToPrepareMedia);
    }
    if (startData['status'] == 'done' && startData['result'] is Map) {
      return Map<String, dynamic>.from(startData['result'] as Map);
    }
    final jobId = startData['jobId']?.toString() ?? '';
    if (jobId.isEmpty) {
      throw Exception(
          startData['detail']?.toString() ?? AppStrings.failedToPrepareMedia);
    }

    final deadline = DateTime.now().add(maxWait);
    var consecutivePollErrors = 0;
    var pollAttempt = 0;
    const warmupMs = [350, 700, 1200];

    while (true) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: '/jobs/$jobId'),
          reason: 'Cancelled',
        );
      }
      if (DateTime.now().isAfter(deadline)) {
        throw Exception(AppStrings.serverTimeoutError);
      }

      Duration stepDelay = pollAttempt < warmupMs.length
          ? Duration(
              milliseconds:
                  warmupMs[pollAttempt].clamp(0, pollInterval.inMilliseconds),
            )
          : pollInterval;
      if (consecutivePollErrors > 0 && pollInterval.inMilliseconds >= 500) {
        final backoffMs =
            (pollInterval.inMilliseconds * consecutivePollErrors.clamp(1, 3))
                .clamp(500, 5000);
        stepDelay = Duration(milliseconds: backoffMs);
      }
      pollAttempt++;

      if (cancelToken != null) {
        await Future.any<void>([
          Future<void>.delayed(stepDelay),
          cancelToken.whenCancel.then((_) {}),
        ]);
      } else {
        await Future<void>.delayed(stepDelay);
      }

      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: '/jobs/$jobId'),
          reason: 'Cancelled',
        );
      }

      Response pollResp;
      try {
        pollResp = await dioHelper.get(
          path: '/jobs/$jobId',
          baseUrl: baseUrl,
          customHeaders: const {
            'Accept': 'application/json',
            'X-Api-Key': ApiConfig.ytdlpApiKey,
          },
          cancelToken: cancelToken,
          connectTimeout: const Duration(seconds: 10),
          receiveTimeout: const Duration(seconds: 15),
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel ||
            cancelToken?.isCancelled == true) {
          rethrow;
        }
        final status = e.response?.statusCode;
        if (status == 429) {
          final platform = DownloadItem.detectPlatform(targetUrl);
          throw TooManyRequestsFailure(
            message: AppStrings.rateLimitedMessage(
                DownloadItem.platformNameOf(platform)),
          );
        }
        if (status == 401 || status == 403 || status == 404) {
          rethrow;
        }
        dioHelper.resetClient(baseUrl);
        consecutivePollErrors++;
        if (consecutivePollErrors >= 15) rethrow;
        continue;
      }

      final pollCode = pollResp.statusCode ?? 200;
      final pollMap = pollResp.data is Map
          ? Map<String, dynamic>.from(pollResp.data as Map)
          : null;

      if (pollCode == 429) {
        final platform = DownloadItem.detectPlatform(targetUrl);
        throw TooManyRequestsFailure(
          message: AppStrings.rateLimitedMessage(
              DownloadItem.platformNameOf(platform)),
        );
      }
      if (pollCode == 401 || pollCode == 403 || pollCode == 404) {
        throw DioException(
          requestOptions: RequestOptions(path: '/jobs/$jobId'),
          type: DioExceptionType.badResponse,
          response: pollResp,
        );
      }
      if (pollCode >= 500 || pollMap == null) {
        dioHelper.resetClient(baseUrl);
        consecutivePollErrors++;
        if (consecutivePollErrors >= 15) {
          throw Exception(
              pollMap?['detail']?.toString() ?? AppStrings.failedToPrepareMedia);
        }
        continue;
      }

      consecutivePollErrors = 0;
      final jobStatus = pollMap['status']?.toString();
      if (jobStatus == 'done' && pollMap['result'] is Map) {
        return Map<String, dynamic>.from(pollMap['result'] as Map);
      }
      if (jobStatus == 'error') {
        _throwClassifiedYtdlpBodyError(pollMap, targetUrl: targetUrl);
      }
    }
  }

  Future<VideoModel> _tryGetVideoInfoFromYtdlp(String videoLink) async {
    final baseUrl = ApiConfig.ytdlpApiUrl;
    final response = await _postYtdlp(
      path: "/info",
      baseUrl: baseUrl,
      customHeaders: {
        "Accept": "application/json",
        "Content-Type": "application/json",
        "X-Api-Key": ApiConfig.ytdlpApiKey,
      },
      connectTimeout: const Duration(seconds: ApiConfig.ytdlpConnectTimeoutSeconds),
      receiveTimeout:
          const Duration(seconds: ApiConfig.ytdlpInfoTimeoutSeconds),
      data: {"url": videoLink},
    );
    final data = response.data as Map<String, dynamic>?;
    if (data == null || data["status"] != "ok") {
      throw Exception(data?["detail"]?.toString() ?? "yt-dlp info failed");
    }
    return VideoModel.fromYtdlpInfo(data, videoLink);
  }

  @override
  Future<ResolvedMedia> resolveMedia(String sourceUrl, VideoLink option,
      {CancelToken? cancelToken}) async {
    if (!option.isDeferred && option.link.isNotEmpty) {
      return ResolvedMedia(
        url: option.link,
        filename: 'media${option.extension}',
        extension: option.extension,
        mediaKind: option.mediaKind,
      );
    }

    if (youtubeDirectExtractor != null &&
        _isYoutubeUrl(sourceUrl) &&
        AppSettingsService.instance.directYoutubeExtraction) {
      try {
        return await youtubeDirectExtractor!.resolveMedia(
          sourceUrl,
          option,
          cancelToken: cancelToken,
        );
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel ||
            cancelToken?.isCancelled == true) {
          rethrow;
        }
        developer.log(
          'Direct YouTube resolveMedia failed, falling back to server: $e',
          name: 'VideoAPI',
        );
      } catch (e) {
        if (cancelToken?.isCancelled == true) rethrow;
        developer.log(
          'Direct YouTube resolveMedia failed, falling back to server: $e',
          name: 'VideoAPI',
        );
      }
    }

    final baseUrl = ApiConfig.ytdlpApiUrl;
    final data = await _downloadViaYtdlpJob(
      payload: {
        "url": sourceUrl,
        "quality": option.height?.toString() ??
            AppSettingsService.instance.defaultQuality.ytdlpQuality,
        "mode": option.mode,
      },
      cancelToken: cancelToken,
    );
    if (data["status"] != "redirect" && data["status"] != "tunnel") {
      throw Exception(
          data["detail"]?.toString() ?? AppStrings.failedToPrepareMedia);
    }
    var url = data["url"]?.toString() ?? '';
    if (url.startsWith('/')) url = '$baseUrl$url';
    if (url.isEmpty) throw Exception(AppStrings.mediaUrlEmpty);
    final filename = data["filename"]?.toString() ?? 'media${option.extension}';
    final extension = _extensionFromFilename(filename, option.extension);
    final kindName = data["mediaKind"]?.toString();
    final kind = MediaKind.values.firstWhere(
      (value) => value.name == kindName,
      orElse: () => (extension == '.mp3' || extension == '.m4a')
          ? MediaKind.audio
          : option.mediaKind,
    );
    return ResolvedMedia(
      url: url,
      filename: filename,
      extension: extension,
      mediaKind: kind,
    );
  }

  String _extensionFromFilename(String filename, String fallback) {
    final match = RegExp(r'\.([A-Za-z0-9]+)$').firstMatch(filename);
    if (match == null) return fallback;
    return '.${match.group(1)!.toLowerCase()}';
  }

  Future<VideoModel> _tryGetVideoFromYtdlp(String videoLink) async {
    final baseUrl = ApiConfig.ytdlpApiUrl;
    final apiKey = ApiConfig.ytdlpApiKey;

    final response = await _postYtdlp(
      path: "/download",
      baseUrl: baseUrl,
      customHeaders: {
        "Accept": "application/json",
        "Content-Type": "application/json",
        "X-Api-Key": apiKey,
      },
      connectTimeout: const Duration(seconds: ApiConfig.ytdlpConnectTimeoutSeconds),
      receiveTimeout: const Duration(seconds: 210),
      data: {
        "url": videoLink,
        "quality": AppSettingsService.instance.defaultQuality.ytdlpQuality,
      },
    );

    if (response.data == null) {
      throw Exception("Empty response from yt-dlp API");
    }

    final data = response.data as Map<String, dynamic>;
    final status = data["status"] as String?;

    if (status == "error" || status == null) {
      throw Exception("yt-dlp error: ${data["detail"] ?? "unknown"}");
    }

    return VideoModel.fromYtdlp(data, videoLink, baseUrl);
  }

  @override
  Future<String> saveVideo({
    required String videoLink,
    required String savePath,
    ResolvedMedia? media,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) async {
    try {
      if (videoLink.isEmpty) {
        throw Exception(AppStrings.videoLinkEmpty);
      }

      if (savePath.isEmpty) {
        throw Exception(AppStrings.savePathEmpty);
      }

      developer.log("Starting download: $videoLink to $savePath",
          name: "DownloadService");

      if (media != null &&
          media.useChunkedRange &&
          youtubeDirectExtractor != null) {
        await youtubeDirectExtractor!.downloadResolvedMedia(
          media: media,
          savePath: savePath,
          cancelToken: cancelToken,
          onReceiveProgress: onReceiveProgress,
        );
      } else if (_isImagePath(savePath)) {
        await dioHelper.downloadImage(
          savePath: savePath,
          downloadLink: videoLink,
          cancelToken: cancelToken,
          onReceiveProgress: onReceiveProgress,
        );
      } else {
        await dioHelper.download(
          savePath: savePath,
          downloadLink: videoLink,
          cancelToken: cancelToken,
          onReceiveProgress: onReceiveProgress,
        );
      }

      final file = File(savePath);
      if (!file.existsSync()) {
        throw Exception(AppStrings.downloadFailedFileNotCreated);
      }

      final fileSize = file.lengthSync();
      if (fileSize == 0) {
        await file.delete();
        throw Exception(AppStrings.downloadFailedFileEmpty);
      }

      developer.log("Download completed successfully: $fileSize bytes",
          name: "DownloadService");
      return AppStrings.downloadSuccess;
    } catch (error) {
      developer.log("Download error: $error", name: "DownloadService");

      try {
        final file = File(savePath);
        if (file.existsSync()) {
          await file.delete();
        }
      } catch (cleanupError) {
        developer.log("Failed to cleanup: $cleanupError",
            name: "DownloadService");
      }

      rethrow;
    }
  }

  bool _isImagePath(String path) {
    final lower = path.toLowerCase();
    return lower.endsWith('.jpg') ||
        lower.endsWith('.jpeg') ||
        lower.endsWith('.png') ||
        lower.endsWith('.webp') ||
        lower.endsWith('.gif');
  }
}
