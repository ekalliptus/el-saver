import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';

import '../../../../core/helpers/media_file_utils.dart';
import '../../domain/entities/resolved_media.dart';
import '../../domain/entities/video_link.dart';
import '../models/video_link_model.dart';
import '../models/video_model.dart';
import '../models/video_stats_model.dart';

typedef MediaMuxerFn = Future<void> Function({
  required String videoPath,
  required String audioPath,
  required String outputPath,
});

class YoutubeClientProfile {
  final String clientName;
  final String clientVersion;
  final String clientId;
  final String userAgent;
  final String deviceMake;
  final String deviceModel;
  final String osName;
  final String osVersion;

  const YoutubeClientProfile({
    required this.clientName,
    required this.clientVersion,
    required this.clientId,
    required this.userAgent,
    required this.deviceMake,
    required this.deviceModel,
    required this.osName,
    required this.osVersion,
  });

  // Unauthenticated InnerTube mobile/vision clients return direct MP4/M4A URLs
  // on residential IPs without requiring cookies, PO tokens, or JS execution.
  static const iosProducer = YoutubeClientProfile(
    clientName: 'IOS_PRODUCER',
    clientVersion: '0.147.945',
    clientId: '92',
    userAgent:
        'com.google.ios.youtubeproducer/0.147.945 (iPhone16,2; U; CPU iOS 18_3_2 like Mac OS X;)',
    deviceMake: 'Apple',
    deviceModel: 'iPhone16,2',
    osName: 'iPhone',
    osVersion: '18.3.2.22D82',
  );

  static const visionOs = YoutubeClientProfile(
    clientName: 'VISIONOS',
    clientVersion: '1.02',
    clientId: '101',
    userAgent:
        'Mozilla/5.0 (Macintosh; Intel Mac OS X 15_7_3) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/26.0 Safari/605.1.15',
    deviceMake: 'Apple',
    deviceModel: 'RealityDevice17,1',
    osName: 'visionOS',
    osVersion: '26.5.23O471',
  );
}

class YoutubeStreamVariant {
  final String url;
  final int itag;
  final String mimeType;
  final int? height;
  final int fps;
  final int bitrate;
  final int? contentLength;
  final bool isDrc;
  final bool audioIsDefault;

  const YoutubeStreamVariant({
    required this.url,
    required this.itag,
    required this.mimeType,
    required this.height,
    required this.fps,
    required this.bitrate,
    required this.contentLength,
    required this.isDrc,
    required this.audioIsDefault,
  });
}

class YoutubeExtractedStreams {
  final String videoId;
  final String title;
  final String thumbnail;
  final String author;
  final int? durationSeconds;
  final String? viewCount;
  final String userAgent;
  final List<YoutubeStreamVariant> videoStreams;
  final YoutubeStreamVariant? audioStream;
  final DateTime extractedAt;

  const YoutubeExtractedStreams({
    required this.videoId,
    required this.title,
    required this.thumbnail,
    required this.author,
    required this.durationSeconds,
    required this.viewCount,
    required this.userAgent,
    required this.videoStreams,
    required this.audioStream,
    required this.extractedAt,
  });
}

class _LiveStreamUnsupportedException implements Exception {
  final String message;
  const _LiveStreamUnsupportedException(this.message);
  @override
  String toString() => message;
}

class _PermanentHttpException implements Exception {
  final int statusCode;
  final String message;
  const _PermanentHttpException(this.statusCode, this.message);
  @override
  String toString() => message;
}

/// Extracts and downloads YouTube and YouTube Music streams directly on-device
/// via InnerTube plus chunked HTTP Range requests and native Android MediaMuxer.
class YoutubeDirectExtractor {
  static const _muxerChannel = MethodChannel('media_muxer');
  static const _visitorIdEndpoint =
      'https://www.youtube.com/youtubei/v1/visitor_id?prettyPrint=false';
  static const _playerEndpoint =
      'https://www.youtube.com/youtubei/v1/player?prettyPrint=false';
  static const _visitorTtl = Duration(minutes: 20);
  static const _maxCacheEntries = 32;
  static const _retryDelaysSeconds = [1, 2, 4, 6];

  static final RegExp _videoIdRegex = RegExp(r'^[A-Za-z0-9_-]{11}$');

  final Dio _dio;
  final MediaMuxerFn _muxer;
  final Duration cacheTtl;
  final int videoChunkBytes;
  final int audioChunkBytes;

  final Map<String, YoutubeExtractedStreams> _streamCache = {};
  String? _visitorData;
  DateTime? _visitorFetchedAt;

  YoutubeDirectExtractor({
    Dio? dio,
    MediaMuxerFn? muxer,
    this.cacheTtl = const Duration(minutes: 15),
    this.videoChunkBytes = 4 * 1024 * 1024,
    this.audioChunkBytes = 2 * 1024 * 1024,
  })  : _dio = dio ??
            Dio(BaseOptions(
              connectTimeout: const Duration(seconds: 15),
              receiveTimeout: const Duration(seconds: 25),
              sendTimeout: const Duration(seconds: 15),
              receiveDataWhenStatusError: true,
            )),
        _muxer = muxer ?? _defaultMuxer;

  static Future<void> _defaultMuxer({
    required String videoPath,
    required String audioPath,
    required String outputPath,
  }) async {
    await _muxerChannel.invokeMethod<void>('mux', {
      'videoPath': videoPath,
      'audioPath': audioPath,
      'outputPath': outputPath,
    });
  }

  static bool _isValidVideoId(String candidate) =>
      _videoIdRegex.hasMatch(candidate);

  static bool _hostMatches(String host, String domain) =>
      host == domain || host.endsWith('.$domain');

  static String? extractVideoId(String rawUrl) {
    final parsed = Uri.tryParse(rawUrl.trim());
    if (parsed == null) return null;
    if (parsed.scheme != 'http' && parsed.scheme != 'https') return null;

    final host = parsed.host.toLowerCase();
    if (host.isEmpty) return null;

    if (host == 'youtu.be') {
      final segment = parsed.pathSegments.firstWhere(
        (s) => s.isNotEmpty,
        orElse: () => '',
      );
      return _isValidVideoId(segment) ? segment : null;
    }

    if (_hostMatches(host, 'youtube.com') ||
        _hostMatches(host, 'youtube-nocookie.com')) {
      final v = parsed.queryParameters['v'] ?? '';
      if (_isValidVideoId(v)) return v;

      final parts = parsed.pathSegments.where((s) => s.isNotEmpty).toList();
      if (parts.length >= 2 &&
          const {'shorts', 'embed', 'live', 'v'}.contains(parts[0]) &&
          _isValidVideoId(parts[1])) {
        return parts[1];
      }
    }

    return null;
  }

  static bool isYoutubeMusicUrl(String rawUrl) {
    final host = Uri.tryParse(rawUrl.trim())?.host.toLowerCase();
    if (host == null || host.isEmpty) return false;
    return host == 'music.youtube.com' || host.endsWith('.music.youtube.com');
  }

  Future<String> _getVisitorData({CancelToken? cancelToken}) async {
    final cached = _visitorData;
    final fetchedAt = _visitorFetchedAt;
    if (cached != null &&
        fetchedAt != null &&
        DateTime.now().difference(fetchedAt) < _visitorTtl) {
      return cached;
    }

    try {
      const profile = YoutubeClientProfile.iosProducer;
      final response = await _dio.post<dynamic>(
        _visitorIdEndpoint,
        cancelToken: cancelToken,
        options: Options(
          headers: {
            'Accept': 'application/json',
            'Content-Type': 'application/json',
            'User-Agent': profile.userAgent,
          },
        ),
        data: {
          'context': {
            'client': {
              'clientName': profile.clientName,
              'clientVersion': profile.clientVersion,
              'hl': 'en',
              'gl': 'ID',
            },
          },
        },
      );
      final map = _asMap(response.data);
      final responseCtx = _asMap(map?['responseContext']);
      final vd = responseCtx?['visitorData']?.toString() ?? '';
      if (vd.isEmpty) {
        throw Exception('Missing visitorData from YouTube');
      }
      _visitorData = vd;
      _visitorFetchedAt = DateTime.now();
      return vd;
    } catch (e) {
      _visitorData = null;
      _visitorFetchedAt = null;
      rethrow;
    }
  }

  Future<YoutubeExtractedStreams> extractStreams(
    String videoId, {
    CancelToken? cancelToken,
    bool forceRefresh = false,
  }) async {
    if (!forceRefresh) {
      final cached = _streamCache[videoId];
      if (cached != null &&
          DateTime.now().difference(cached.extractedAt) < cacheTtl) {
        return cached;
      }
    } else {
      _streamCache.remove(videoId);
    }

    final visitorData = await _getVisitorData(cancelToken: cancelToken);
    Object? lastError;

    for (final profile in const [
      YoutubeClientProfile.iosProducer,
      YoutubeClientProfile.visionOs,
    ]) {
      if (cancelToken?.isCancelled == true) {
        throw DioException.requestCancelled(
          requestOptions: RequestOptions(path: _playerEndpoint),
          reason: 'Cancelled',
        );
      }

      try {
        final streams = await _queryPlayer(
          videoId: videoId,
          profile: profile,
          visitorData: visitorData,
          cancelToken: cancelToken,
        );
        _cacheStreams(videoId, streams);
        return streams;
      } on _LiveStreamUnsupportedException {
        rethrow;
      } on DioException catch (e) {
        if (e.type == DioExceptionType.cancel ||
            cancelToken?.isCancelled == true) {
          rethrow;
        }
        lastError = e;
      } catch (e) {
        lastError = e;
      }
    }

    throw lastError ?? Exception('YouTube direct extraction failed');
  }

  Future<YoutubeExtractedStreams> _queryPlayer({
    required String videoId,
    required YoutubeClientProfile profile,
    required String visitorData,
    CancelToken? cancelToken,
  }) async {
    final response = await _dio.post<dynamic>(
      _playerEndpoint,
      cancelToken: cancelToken,
      options: Options(
        headers: {
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'User-Agent': profile.userAgent,
          'X-YouTube-Client-Name': profile.clientId,
          'X-YouTube-Client-Version': profile.clientVersion,
          'X-Goog-Visitor-Id': visitorData,
        },
      ),
      data: {
        'videoId': videoId,
        'contentCheckOk': true,
        'racyCheckOk': true,
        'context': {
          'client': {
            'clientName': profile.clientName,
            'clientVersion': profile.clientVersion,
            'deviceMake': profile.deviceMake,
            'deviceModel': profile.deviceModel,
            'osName': profile.osName,
            'osVersion': profile.osVersion,
            'userAgent': profile.userAgent,
            'visitorData': visitorData,
            'hl': 'en',
            'gl': 'ID',
          },
        },
      },
    );

    final payload = _asMap(response.data);
    if (payload == null) {
      throw Exception('Invalid InnerTube player payload');
    }

    final playability = _asMap(payload['playabilityStatus']);
    final status = playability?['status']?.toString() ?? '';
    if (status != 'OK') {
      final reason = playability?['reason']?.toString().trim() ?? '';
      throw Exception(reason.isNotEmpty
          ? reason
          : 'YouTube playback unavailable ($status)');
    }

    final details = _asMap(payload['videoDetails']);
    if (details == null) {
      throw Exception('Missing videoDetails in InnerTube response');
    }
    if (details['isLive'] == true || details['isUpcoming'] == true) {
      throw const _LiveStreamUnsupportedException(
        'Live streams are not supported',
      );
    }

    final streamingData = _asMap(payload['streamingData']);
    final adaptiveRaw = streamingData?['adaptiveFormats'];
    if (adaptiveRaw is! List) {
      throw Exception('Missing adaptiveFormats in InnerTube response');
    }

    final videoStreams = _parseVideoStreams(adaptiveRaw);
    final audioStream = _selectBestAudioStream(adaptiveRaw);

    if (audioStream == null && videoStreams.isEmpty) {
      throw Exception('No direct MP4/M4A streams returned by InnerTube');
    }

    final title = details['title']?.toString().trim() ?? '';
    final author = details['author']?.toString().trim() ?? '';
    final durationSeconds = _parseInt(details['lengthSeconds']);
    final viewCount = details['viewCount']?.toString();
    final thumbnail = _extractThumbnail(details, videoId);

    return YoutubeExtractedStreams(
      videoId: videoId,
      title: title.isEmpty ? 'YouTube Video' : title,
      thumbnail: thumbnail,
      author: author,
      durationSeconds: durationSeconds,
      viewCount: viewCount,
      userAgent: profile.userAgent,
      videoStreams: videoStreams,
      audioStream: audioStream,
      extractedAt: DateTime.now(),
    );
  }

  List<YoutubeStreamVariant> _parseVideoStreams(List<dynamic> adaptiveRaw) {
    final byHeightAll = <int, YoutubeStreamVariant>{};
    for (final raw in adaptiveRaw) {
      final map = _asMap(raw);
      if (map == null) continue;
      final url = map['url']?.toString() ?? '';
      final mime = map['mimeType']?.toString().toLowerCase() ?? '';
      if (url.isEmpty || !mime.startsWith('video/mp4') || !mime.contains('avc1')) {
        continue;
      }
      final height = _parseInt(map['height']) ?? 0;
      if (height <= 0) continue;

      final variant = YoutubeStreamVariant(
        url: url,
        itag: _parseInt(map['itag']) ?? 0,
        mimeType: mime,
        height: height,
        fps: _parseInt(map['fps']) ?? 0,
        bitrate: _parseInt(map['bitrate']) ?? 0,
        contentLength: _parseInt(map['contentLength']),
        isDrc: false,
        audioIsDefault: false,
      );

      final existing = byHeightAll[height];
      if (existing == null ||
          variant.fps > existing.fps ||
          (variant.fps == existing.fps && variant.bitrate > existing.bitrate)) {
        byHeightAll[height] = variant;
      }
    }

    var filtered = byHeightAll.values.where((v) => (v.height ?? 0) <= 1080).toList();
    if (filtered.isEmpty) {
      filtered = byHeightAll.values.toList();
    }
    filtered.sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
    return filtered;
  }

  YoutubeStreamVariant? _selectBestAudioStream(List<dynamic> adaptiveRaw) {
    final candidates = <YoutubeStreamVariant>[];
    for (final raw in adaptiveRaw) {
      final map = _asMap(raw);
      if (map == null) continue;
      final url = map['url']?.toString() ?? '';
      final mime = map['mimeType']?.toString().toLowerCase() ?? '';
      if (url.isEmpty || !mime.startsWith('audio/mp4') || !mime.contains('mp4a')) {
        continue;
      }
      final audioTrack = _asMap(map['audioTrack']);
      candidates.add(YoutubeStreamVariant(
        url: url,
        itag: _parseInt(map['itag']) ?? 0,
        mimeType: mime,
        height: null,
        fps: 0,
        bitrate: _parseInt(map['bitrate']) ?? 0,
        contentLength: _parseInt(map['contentLength']),
        isDrc: map['isDrc'] == true,
        audioIsDefault: audioTrack?['audioIsDefault'] == true,
      ));
    }

    if (candidates.isEmpty) return null;

    final nonDrc = candidates.where((c) => !c.isDrc).toList();
    var pool = nonDrc.isNotEmpty ? nonDrc : candidates;

    final defaultTracks = pool.where((c) => c.audioIsDefault).toList();
    if (defaultTracks.isNotEmpty) {
      pool = defaultTracks;
    }

    pool.sort((a, b) => b.bitrate.compareTo(a.bitrate));
    return pool.first;
  }

  String _extractThumbnail(Map<String, dynamic> details, String videoId) {
    final thumbObj = _asMap(details['thumbnail']);
    final thumbs = thumbObj?['thumbnails'];
    if (thumbs is List) {
      for (var i = thumbs.length - 1; i >= 0; i--) {
        final item = _asMap(thumbs[i]);
        final url = item?['url']?.toString().trim() ?? '';
        if (url.isNotEmpty) return url;
      }
    }
    return 'https://i.ytimg.com/vi/$videoId/hqdefault.jpg';
  }

  Future<VideoModel> extractVideo(String rawUrl) async {
    final videoId = extractVideoId(rawUrl);
    if (videoId == null) {
      throw Exception('Invalid YouTube URL');
    }

    final streams = await extractStreams(videoId);
    final links = <VideoLinkModel>[];
    final audio = streams.audioStream;

    if (audio != null) {
      for (final video in streams.videoStreams) {
        final combinedSize =
            (video.contentLength != null && audio.contentLength != null)
                ? video.contentLength! + audio.contentLength!
                : video.contentLength;
        links.add(VideoLinkModel(
          id: 'yt-direct-${video.height}p',
          quality: '📺 ${video.height}p',
          link: '',
          size: combinedSize,
          mediaKind: MediaKind.video,
          mode: 'video',
          extension: '.mp4',
          height: video.height,
          isDeferred: true,
        ));
      }

      links.add(VideoLinkModel(
        id: 'yt-direct-audio',
        quality: '🎵 Audio Only',
        link: '',
        size: audio.contentLength,
        mediaKind: MediaKind.audio,
        mode: 'audio',
        extension: '.m4a',
        isDeferred: true,
      ));
    }

    if (links.isEmpty) {
      throw Exception('No downloadable YouTube streams found');
    }

    VideoStatsModel? stats;
    if (streams.durationSeconds != null || streams.viewCount != null) {
      stats = VideoStatsModel(
        videoLenght: (streams.durationSeconds ?? 0).toString(),
        viewsCount: streams.viewCount ?? '0',
      );
    }

    return VideoModel(
      success: true,
      message: 'Success',
      srcUrl: rawUrl,
      ogUrl: rawUrl,
      title: streams.title,
      picture: streams.thumbnail,
      images: const [],
      timeTaken: DateTime.now().toString(),
      rId: DateTime.now().millisecondsSinceEpoch.toString(),
      videoLinks: links,
      stats: stats,
    );
  }

  Future<ResolvedMedia> resolveMedia(
    String sourceUrl,
    VideoLink option, {
    CancelToken? cancelToken,
  }) async {
    final videoId = extractVideoId(sourceUrl);
    if (videoId == null) {
      throw Exception('Invalid YouTube URL');
    }

    final streams = await extractStreams(videoId, cancelToken: cancelToken);
    final audio = streams.audioStream;
    if (audio == null) {
      throw Exception('No direct audio stream available for $videoId');
    }

    final safeTitle = _sanitizeFilenameStem(streams.title);
    final headers = {'User-Agent': streams.userAgent};

    if (option.mode == 'audio' || option.isAudio) {
      return ResolvedMedia(
        url: audio.url,
        filename: '$safeTitle.m4a',
        extension: '.m4a',
        mediaKind: MediaKind.audio,
        headers: headers,
        expectedBytes: audio.contentLength,
        useChunkedRange: true,
      );
    }

    if (streams.videoStreams.isEmpty) {
      throw Exception('No direct video stream available for $videoId');
    }

    final requestedHeight = option.height ?? 1080;
    final chosen = streams.videoStreams.firstWhere(
      (v) => v.height == requestedHeight,
      orElse: () => streams.videoStreams.firstWhere(
        (v) => (v.height ?? 0) <= requestedHeight,
        orElse: () => streams.videoStreams.first,
      ),
    );

    return ResolvedMedia(
      url: chosen.url,
      audioUrl: audio.url,
      filename: '$safeTitle.mp4',
      extension: '.mp4',
      mediaKind: MediaKind.video,
      headers: headers,
      expectedBytes: chosen.contentLength,
      audioExpectedBytes: audio.contentLength,
      useChunkedRange: true,
    );
  }

  Future<void> downloadResolvedMedia({
    required ResolvedMedia media,
    required String savePath,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) async {
    if (cancelToken?.isCancelled == true) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: media.url),
        reason: 'Cancelled',
      );
    }

    final headers = media.headers ??
        {'User-Agent': YoutubeClientProfile.iosProducer.userAgent};
    final audioUrl = media.audioUrl;

    try {
      if (audioUrl == null || audioUrl.isEmpty) {
        await _downloadChunkedStream(
          url: media.url,
          destPath: savePath,
          headers: headers,
          chunkSize: audioChunkBytes,
          expectedBytes: media.expectedBytes,
          cancelToken: cancelToken,
          onProgress: onReceiveProgress,
        );
        return;
      }

      final videoTemp = '$savePath.yt_video.mp4';
      final audioTemp = '$savePath.yt_audio.m4a';
      final muxedTemp = '$savePath.yt_muxed.mp4';

      try {
        final rawTotal =
            (media.expectedBytes ?? 0) + (media.audioExpectedBytes ?? 0);
        final muxReserve = rawTotal > 0 ? math.max((rawTotal * 5) ~/ 100, 1) : 0;
        final combinedTotal = rawTotal + muxReserve;
        var videoCompletedBytes = 0;

        await _downloadChunkedStream(
          url: media.url,
          destPath: videoTemp,
          headers: headers,
          chunkSize: videoChunkBytes,
          expectedBytes: media.expectedBytes,
          cancelToken: cancelToken,
          onProgress: (received, total) {
            videoCompletedBytes = received;
            if (onReceiveProgress == null) return;
            if (combinedTotal > 0) {
              onReceiveProgress(
                received.clamp(0, combinedTotal - 1),
                combinedTotal,
              );
            } else if (total > 0) {
              final scaled = ((received * 85) ~/ total).clamp(1, 85);
              onReceiveProgress(scaled, 100);
            }
          },
        );

        _throwIfCancelled(cancelToken, audioUrl);

        if (videoCompletedBytes == 0 && File(videoTemp).existsSync()) {
          videoCompletedBytes = File(videoTemp).lengthSync();
        }

        await _downloadChunkedStream(
          url: audioUrl,
          destPath: audioTemp,
          headers: headers,
          chunkSize: audioChunkBytes,
          expectedBytes: media.audioExpectedBytes,
          cancelToken: cancelToken,
          onProgress: (received, total) {
            if (onReceiveProgress == null) return;
            if (combinedTotal > 0) {
              onReceiveProgress(
                (videoCompletedBytes + received).clamp(0, combinedTotal - 1),
                combinedTotal,
              );
            } else if (total > 0) {
              final scaled = 85 + ((received * 12) ~/ total).clamp(0, 12);
              onReceiveProgress(scaled, 100);
            }
          },
        );

        _throwIfCancelled(cancelToken, media.url);

        await _muxer(
          videoPath: videoTemp,
          audioPath: audioTemp,
          outputPath: muxedTemp,
        );

        final muxedFile = File(muxedTemp);
        if (!muxedFile.existsSync()) {
          throw Exception('Download failed: Muxed file was not created');
        }
        final muxedSize = muxedFile.lengthSync();
        if (muxedSize == 0) {
          throw Exception('Download failed: Muxed file is empty');
        }
        final prefix = _readPrefixBytes(muxedFile, 32);
        MediaFileUtils.validate(
          bytes: prefix,
          contentType: 'video/mp4',
          received: muxedSize,
          expected: muxedSize,
        );

        final destination = File(savePath);
        if (!destination.parent.existsSync()) {
          await destination.parent.create(recursive: true);
        }
        if (destination.existsSync()) {
          await destination.delete();
        }
        await muxedFile.rename(savePath);

        if (onReceiveProgress != null) {
          final finalTotal = combinedTotal > 0 ? combinedTotal : 100;
          onReceiveProgress(finalTotal, finalTotal);
        }
      } finally {
        for (final candidate in [
          videoTemp,
          '$videoTemp.part',
          audioTemp,
          '$audioTemp.part',
          muxedTemp,
        ]) {
          try {
            final f = File(candidate);
            if (f.existsSync()) await f.delete();
          } catch (_) {}
        }
      }
    } catch (e) {
      if (e is _PermanentHttpException && e.statusCode == 403) {
        _evictCachedUrl(media.url);
        if (audioUrl != null) _evictCachedUrl(audioUrl);
      }
      rethrow;
    }
  }

  Future<void> _downloadChunkedStream({
    required String url,
    required String destPath,
    required Map<String, String> headers,
    required int chunkSize,
    int? expectedBytes,
    CancelToken? cancelToken,
    void Function(int received, int total)? onProgress,
  }) async {
    final partFile = File('$destPath.part');
    if (!partFile.parent.existsSync()) {
      await partFile.parent.create(recursive: true);
    }

    int offset = 0;
    int total = expectedBytes ?? -1;
    String? lastContentType;
    RandomAccessFile? raf;

    try {
      raf = partFile.openSync(mode: FileMode.write);

      while (true) {
        _throwIfCancelled(cancelToken, url);
        if (total > 0 && offset >= total) break;

        final chunkStart = offset;
        final requestedEnd = total > 0
            ? math.min(chunkStart + chunkSize - 1, total - 1)
            : chunkStart + chunkSize - 1;
        final requestedLen = requestedEnd - chunkStart + 1;

        var chunkWritten = 0;
        var isFull200Stream = false;

        const maxAttempts = 5;
        for (var attempt = 0; attempt < maxAttempts; attempt++) {
          _throwIfCancelled(cancelToken, url);
          // Rewind and truncate to chunkStart before every attempt so a partial
          // mid-chunk socket drop never leaves duplicate bytes in the container.
          raf.setPositionSync(chunkStart);
          raf.truncateSync(chunkStart);
          chunkWritten = 0;
          isFull200Stream = false;

          try {
            final requestHeaders = <String, dynamic>{
              'Accept': '*/*',
              ...headers,
              'Range': 'bytes=$chunkStart-$requestedEnd',
              if (attempt > 0) 'Connection': 'close',
            };

            final response = await _dio.get<ResponseBody>(
              url,
              cancelToken: cancelToken,
              options: Options(
                headers: requestHeaders,
                responseType: ResponseType.stream,
                receiveTimeout: const Duration(seconds: 60),
              ),
            );

            final status = response.statusCode ?? 0;
            if (status != 200 && status != 206) {
              throw DioException(
                requestOptions: response.requestOptions,
                type: DioExceptionType.badResponse,
                response: response,
                message: 'Download failed with status code: $status',
              );
            }

            lastContentType =
                response.headers.value('content-type') ?? lastContentType;

            if (status == 206) {
              final rangeTotal =
                  _parseContentRangeTotal(response.headers.value('content-range'));
              if (rangeTotal != null && rangeTotal > 0) {
                total = rangeTotal;
              }
            } else {
              isFull200Stream = true;
              if (chunkStart > 0) {
                raf.setPositionSync(0);
                raf.truncateSync(0);
                offset = 0;
              }
              final cl = _parseInt(response.headers.value('content-length'));
              if (cl != null && cl > 0) {
                total = cl;
              }
            }

            final activeStart = isFull200Stream ? 0 : chunkStart;
            final bodyStream = response.data?.stream;
            if (bodyStream == null) {
              throw Exception('Empty response stream');
            }

            await for (final data in bodyStream) {
              _throwIfCancelled(cancelToken, url);
              if (data.isEmpty) continue;
              raf.writeFromSync(data);
              chunkWritten += data.length;
              final progressReceived = activeStart + chunkWritten;
              final progressTotal = total > 0 ? total : progressReceived;
              onProgress?.call(progressReceived, progressTotal);
            }

            if (isFull200Stream) {
              offset = chunkWritten;
              if (total <= 0) total = chunkWritten;
            } else {
              offset = chunkStart + chunkWritten;
            }
            break;
          } catch (e) {
            if (_isCancelError(e, cancelToken)) rethrow;

            if (e is DioException && e.type == DioExceptionType.badResponse) {
              final code = e.response?.statusCode ?? 0;
              if (code == 416 && total > 0 && chunkStart >= total) {
                offset = total;
                break;
              }
              if (_isPermanentHttpStatus(code)) {
                throw _PermanentHttpException(
                  code,
                  'Download failed with status code: $code',
                );
              }
            }

            if (attempt + 1 >= maxAttempts) {
              rethrow;
            }

            final delay = Duration(
              seconds: _retryDelaysSeconds[
                  attempt.clamp(0, _retryDelaysSeconds.length - 1)],
            );
            await _waitWithCancel(delay, cancelToken, url);
          }
        }

        if (isFull200Stream) break;
        if (chunkWritten == 0) break;
        if (total <= 0 && chunkWritten < requestedLen) break;
      }

      await raf.close();
      raf = null;

      if (!partFile.existsSync()) {
        throw Exception('Download failed: File was not created');
      }
      final fileSize = partFile.lengthSync();
      if (fileSize == 0) {
        await partFile.delete();
        throw Exception('Download failed: File is empty');
      }
      final prefix = _readPrefixBytes(partFile, 32);
      MediaFileUtils.validate(
        bytes: prefix,
        contentType: lastContentType,
        received: fileSize,
        expected: total,
      );

      final destFile = File(destPath);
      if (destFile.existsSync()) await destFile.delete();
      await partFile.rename(destPath);
    } catch (_) {
      try {
        await raf?.close();
      } catch (_) {}
      try {
        if (partFile.existsSync()) await partFile.delete();
      } catch (_) {}
      rethrow;
    }
  }

  void _cacheStreams(String videoId, YoutubeExtractedStreams streams) {
    _streamCache.remove(videoId);
    if (_streamCache.length >= _maxCacheEntries) {
      _streamCache.remove(_streamCache.keys.first);
    }
    _streamCache[videoId] = streams;
  }

  void _evictCachedUrl(String url) {
    _streamCache.removeWhere((_, entry) {
      if (entry.audioStream?.url == url) return true;
      return entry.videoStreams.any((v) => v.url == url);
    });
  }

  static bool _isPermanentHttpStatus(int status) =>
      status == 400 ||
      status == 401 ||
      status == 403 ||
      status == 404 ||
      status == 410;

  static int? _parseContentRangeTotal(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash == -1 || slash + 1 >= header.length) return null;
    final raw = header.substring(slash + 1).trim();
    if (raw == '*') return null;
    return int.tryParse(raw);
  }

  static Map<String, dynamic>? _asMap(dynamic raw) {
    if (raw is Map<String, dynamic>) return raw;
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return null;
  }

  static int? _parseInt(dynamic raw) {
    if (raw == null) return null;
    if (raw is int) return raw;
    return int.tryParse(raw.toString().trim());
  }

  static String _sanitizeFilenameStem(String raw) {
    final cleaned = raw
        .replaceAll(RegExp(r'[\\/:*?"<>|\x00-\x1F]+'), ' ')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();
    if (cleaned.isEmpty) return 'YouTube Video';
    return cleaned.length <= 120 ? cleaned : cleaned.substring(0, 120).trim();
  }

  static List<int> _readPrefixBytes(File file, int count) {
    final handle = file.openSync(mode: FileMode.read);
    try {
      return handle.readSync(count);
    } finally {
      handle.closeSync();
    }
  }

  static void _throwIfCancelled(CancelToken? cancelToken, String path) {
    if (cancelToken?.isCancelled == true) {
      throw DioException.requestCancelled(
        requestOptions: RequestOptions(path: path),
        reason: 'Cancelled',
      );
    }
  }

  static bool _isCancelError(Object e, CancelToken? cancelToken) {
    return cancelToken?.isCancelled == true ||
        (e is DioException && e.type == DioExceptionType.cancel);
  }

  static Future<void> _waitWithCancel(
    Duration delay,
    CancelToken? cancelToken,
    String path,
  ) async {
    _throwIfCancelled(cancelToken, path);
    if (cancelToken == null) {
      await Future<void>.delayed(delay);
      return;
    }
    await Future.any<void>([
      Future<void>.delayed(delay),
      cancelToken.whenCancel.then((_) {}),
    ]);
    _throwIfCancelled(cancelToken, path);
  }
}
