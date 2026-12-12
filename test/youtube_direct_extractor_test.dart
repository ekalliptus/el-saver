import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:el_saver/src/core/helpers/dio_helper.dart';
import 'package:el_saver/src/core/utils/api_config.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/video_remote_data_source.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/youtube_direct_extractor.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/resolved_media.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
import 'package:flutter_test/flutter_test.dart';

class _MockAdapter implements HttpClientAdapter {
  final Future<ResponseBody> Function(
    RequestOptions options,
    Future<void>? cancelFuture,
  ) onFetch;

  _MockAdapter(this.onFetch);

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) =>
      onFetch(options, cancelFuture);

  @override
  void close({bool force = false}) {}
}

ResponseBody _jsonBody(Map<String, dynamic> data, {int statusCode = 200}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType],
    },
  );
}

class _StubServerDioHelper implements DioHelper {
  final Future<Response<dynamic>> Function({
    required String path,
    String? baseUrl,
    dynamic data,
  }) onPost;

  _StubServerDioHelper(this.onPost);

  @override
  Dio get dio => Dio();

  @override
  void resetClient(String baseUrl) {}

  @override
  Future<Response<dynamic>> post({
    required String path,
    dynamic data,
    Map<String, dynamic>? queryParams,
    String? baseUrl,
    Map<String, dynamic>? customHeaders,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) =>
      onPost(path: path, baseUrl: baseUrl, data: data);

  @override
  Future<Response<dynamic>> get({
    required String path,
    Map<String, dynamic>? queryParams,
    String? baseUrl,
    Map<String, dynamic>? customHeaders,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) =>
      throw UnimplementedError();

  @override
  Future<Response<dynamic>> download({
    required String downloadLink,
    required String savePath,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) =>
      throw UnimplementedError();

  @override
  Future<Response<dynamic>> downloadImage({
    required String savePath,
    required String downloadLink,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) =>
      throw UnimplementedError();
}

Uint8List _makeMp4Payload(int length, int seedOffset) {
  final bytes = Uint8List(length);
  const ftyp = [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x6D, 0x70, 0x34, 0x32];
  for (var i = 0; i < ftyp.length && i < length; i++) {
    bytes[i] = ftyp[i];
  }
  for (var i = ftyp.length; i < length; i++) {
    bytes[i] = (i + seedOffset) % 251;
  }
  return bytes;
}

Map<String, dynamic> _samplePlayerPayload({
  String title = 'Kelakuan Tetangga',
  String status = 'OK',
  String reason = '',
  bool isLive = false,
}) {
  return {
    'playabilityStatus': {
      'status': status,
      if (reason.isNotEmpty) 'reason': reason,
    },
    'videoDetails': {
      'videoId': 'k7d0FANlZwQ',
      'title': title,
      'author': 'Tekotok',
      'lengthSeconds': '291',
      'viewCount': '125000',
      'isLive': isLive,
      'thumbnail': {
        'thumbnails': [
          {'url': 'https://i.ytimg.com/vi/k7d0FANlZwQ/default.jpg'},
          {'url': 'https://i.ytimg.com/vi/k7d0FANlZwQ/maxresdefault.jpg'},
        ],
      },
    },
    'streamingData': {
      'adaptiveFormats': [
        {
          'itag': 399,
          'mimeType': 'video/mp4; codecs="av01.0.08M.08"',
          'height': 1080,
          'fps': 30,
          'bitrate': 1200000,
          'contentLength': '9999999',
          'url': 'https://cdn.example/av1_1080',
        },
        {
          'itag': 137,
          'mimeType': 'video/mp4; codecs="avc1.640028"',
          'height': 1080,
          'fps': 30,
          'bitrate': 2500000,
          'contentLength': '12000000',
          'url': 'https://cdn.example/avc1_1080_30',
        },
        {
          'itag': 299,
          'mimeType': 'video/mp4; codecs="avc1.64002A"',
          'height': 1080,
          'fps': 60,
          'bitrate': 3600000,
          'contentLength': '15000000',
          'url': 'https://cdn.example/avc1_1080_60',
        },
        {
          'itag': 136,
          'mimeType': 'video/mp4; codecs="avc1.4D401F"',
          'height': 720,
          'fps': 30,
          'bitrate': 1100000,
          'contentLength': '6000000',
          'url': 'https://cdn.example/avc1_720',
        },
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 130000,
          'contentLength': '4720714',
          'isDrc': true,
          'url': 'https://cdn.example/audio_drc',
        },
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 129000,
          'contentLength': '4720714',
          'isDrc': false,
          'audioTrack': {'audioIsDefault': false},
          'url': 'https://cdn.example/audio_alt_lang',
        },
        {
          'itag': 140,
          'mimeType': 'audio/mp4; codecs="mp4a.40.2"',
          'bitrate': 128000,
          'contentLength': '4720714',
          'isDrc': false,
          'audioTrack': {'audioIsDefault': true},
          'url': 'https://cdn.example/audio_default',
        },
      ],
    },
  };
}

void main() {
  test('extractVideoId and isYoutubeMusicUrl cover valid and invalid URLs', () {
    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://youtu.be/k7d0FANlZwQ?si=XXsXQIGyeI9KFJlm',
      ),
      'k7d0FANlZwQ',
    );
    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://www.youtube.com/watch?v=X4OW-LJW7jk&t=12s',
      ),
      'X4OW-LJW7jk',
    );
    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://m.youtube.com/shorts/dQw4w9WgXcQ',
      ),
      'dQw4w9WgXcQ',
    );
    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://music.youtube.com/watch?v=fHI8X4OXluQ&feature=share',
      ),
      'fHI8X4OXluQ',
    );
    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://www.youtube-nocookie.com/embed/JGwWNGJdvx8',
      ),
      'JGwWNGJdvx8',
    );
    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://www.youtube.com/live/aqz-KE-bpKQ',
      ),
      'aqz-KE-bpKQ',
    );

    expect(
      YoutubeDirectExtractor.extractVideoId(
        'https://www.youtube.com/playlist?list=PL12345',
      ),
      isNull,
    );
    expect(
      YoutubeDirectExtractor.extractVideoId('ftp://youtu.be/k7d0FANlZwQ'),
      isNull,
    );
    expect(
      YoutubeDirectExtractor.extractVideoId('https://youtu.be/too_short'),
      isNull,
    );
    expect(
      YoutubeDirectExtractor.extractVideoId('https://instagram.com/p/abc'),
      isNull,
    );

    expect(
      YoutubeDirectExtractor.isYoutubeMusicUrl(
        'https://music.youtube.com/watch?v=fHI8X4OXluQ',
      ),
      isTrue,
    );
    expect(
      YoutubeDirectExtractor.isYoutubeMusicUrl(
        'https://youtu.be/k7d0FANlZwQ',
      ),
      isFalse,
    );
  });

  test('InnerTube extraction deduplicates heights, prefers non-DRC default audio, and caches',
      () async {
    var visitorCalls = 0;
    var playerCalls = 0;
    final dio = Dio();
    dio.httpClientAdapter = _MockAdapter((options, _) async {
      if (options.path.contains('visitor_id')) {
        visitorCalls++;
        return _jsonBody({
          'responseContext': {'visitorData': 'vd_token_123'},
        });
      }
      playerCalls++;
      expect(options.headers['X-Goog-Visitor-Id'], 'vd_token_123');
      expect(options.headers['X-YouTube-Client-Name'], '92');
      return _jsonBody(_samplePlayerPayload());
    });

    final extractor = YoutubeDirectExtractor(dio: dio);
    final model = await extractor.extractVideo(
      'https://youtu.be/k7d0FANlZwQ?si=XXsXQIGyeI9KFJlm',
    );

    expect(model.success, isTrue);
    expect(model.title, 'Kelakuan Tetangga');
    expect(model.picture, 'https://i.ytimg.com/vi/k7d0FANlZwQ/maxresdefault.jpg');
    expect(model.videoLinks.map((e) => e.height), [1080, 720, null]);
    expect(model.videoLinks[0].size, 15000000 + 4720714);
    expect(model.videoLinks[2].mediaKind, MediaKind.audio);
    expect(model.videoLinks[2].extension, '.m4a');

    // resolveMedia reuses cached stream metadata (no second InnerTube call)
    final resolvedVideo = await extractor.resolveMedia(
      'https://youtu.be/k7d0FANlZwQ',
      model.videoLinks.first,
    );
    expect(resolvedVideo.url, 'https://cdn.example/avc1_1080_60');
    expect(resolvedVideo.audioUrl, 'https://cdn.example/audio_default');
    expect(resolvedVideo.extension, '.mp4');
    expect(resolvedVideo.useChunkedRange, isTrue);

    final resolvedAudio = await extractor.resolveMedia(
      'https://music.youtube.com/watch?v=k7d0FANlZwQ',
      model.videoLinks.last,
    );
    expect(resolvedAudio.url, 'https://cdn.example/audio_default');
    expect(resolvedAudio.audioUrl, isNull);
    expect(resolvedAudio.extension, '.m4a');
    expect(resolvedAudio.mediaKind, MediaKind.audio);

    expect(visitorCalls, 1);
    expect(playerCalls, 1);
  });

  test('fails over from IOS_PRODUCER to VISIONOS and rejects live streams immediately',
      () async {
    final seenClientNames = <String>[];
    final dio = Dio();
    dio.httpClientAdapter = _MockAdapter((options, _) async {
      if (options.path.contains('visitor_id')) {
        return _jsonBody({
          'responseContext': {'visitorData': 'vd_token'},
        });
      }
      final clientName = options.headers['X-YouTube-Client-Name'].toString();
      seenClientNames.add(clientName);
      if (clientName == '92') {
        return _jsonBody(_samplePlayerPayload(
          status: 'UNPLAYABLE',
          reason: 'This video is not available',
        ));
      }
      return _jsonBody(_samplePlayerPayload(title: 'VisionOS Fallback OK'));
    });

    final extractor = YoutubeDirectExtractor(dio: dio);
    final video = await extractor.extractVideo('https://youtu.be/k7d0FANlZwQ');
    expect(video.title, 'VisionOS Fallback OK');
    expect(seenClientNames, ['92', '101']);

    // Live stream throws on IOS_PRODUCER without invoking VISIONOS
    seenClientNames.clear();
    final liveDio = Dio();
    liveDio.httpClientAdapter = _MockAdapter((options, _) async {
      if (options.path.contains('visitor_id')) {
        return _jsonBody({
          'responseContext': {'visitorData': 'vd_live'},
        });
      }
      seenClientNames.add(options.headers['X-YouTube-Client-Name'].toString());
      return _jsonBody(_samplePlayerPayload(isLive: true));
    });
    final liveExtractor = YoutubeDirectExtractor(dio: liveDio);
    await expectLater(
      liveExtractor.extractStreams('aqz-KE-bpKQ'),
      throwsA(isA<Exception>()),
    );
    expect(seenClientNames, ['92']);
  });

  test('TiktokVideoRemoteDataSource uses direct YouTube first and falls back on bot check',
      () async {
    final serverCalls = <String>[];
    final okDio = Dio();
    okDio.httpClientAdapter = _MockAdapter((options, _) async {
      if (options.path.contains('visitor_id')) {
        return _jsonBody({
          'responseContext': {'visitorData': 'vd_ok'},
        });
      }
      return _jsonBody(_samplePlayerPayload(title: 'Direct Device OK'));
    });

    final okDs = TiktokVideoRemoteDataSource(
      youtubeDirectExtractor: YoutubeDirectExtractor(dio: okDio),
      dioHelper: _StubServerDioHelper(({required path, baseUrl, data}) async {
        serverCalls.add('$baseUrl$path');
        throw StateError('Server should not be called when direct succeeds');
      }),
    );

    final directResult = await okDs.getVideo('https://youtu.be/k7d0FANlZwQ');
    expect(directResult.success, isTrue);
    expect(directResult.title, 'Direct Device OK');
    expect(serverCalls, isEmpty);

    // When device IP gets LOGIN_REQUIRED on InnerTube, falls back to ytdlp + Cobalt
    final blockedDio = Dio();
    blockedDio.httpClientAdapter = _MockAdapter((options, _) async {
      if (options.path.contains('visitor_id')) {
        return _jsonBody({
          'responseContext': {'visitorData': 'vd_blk'},
        });
      }
      return _jsonBody(_samplePlayerPayload(
        status: 'LOGIN_REQUIRED',
        reason: "Sign in to confirm you're not a bot",
      ));
    });

    final fallbackCalls = <String>[];
    final fallbackDs = TiktokVideoRemoteDataSource(
      youtubeDirectExtractor: YoutubeDirectExtractor(dio: blockedDio),
      dioHelper: _StubServerDioHelper(({required path, baseUrl, data}) async {
        fallbackCalls.add('$baseUrl$path');
        if (baseUrl == ApiConfig.ytdlpApiUrl) {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: path),
              statusCode: 500,
              data: {
                'detail': 'Sign in to confirm you are not a bot',
                'errorType': 'bot-challenge',
              },
            ),
          );
        }
        return Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 400,
          data: {
            'status': 'error',
            'error': {'code': 'error.api.youtube.login'},
          },
        );
      }),
    );

    final failedResult =
        await fallbackDs.getVideo('https://youtu.be/k7d0FANlZwQ');
    expect(failedResult.success, isFalse);
    expect(failedResult.message, AppStrings.serverBotChallengeError);
    expect(fallbackCalls, contains('${ApiConfig.ytdlpApiUrl}/info'));

    // CancelToken propagates without server fallback
    final cancelToken = CancelToken();
    final cancelDio = Dio();
    cancelDio.httpClientAdapter = _MockAdapter((options, _) async {
      cancelToken.cancel('user paused');
      throw DioException.requestCancelled(
        requestOptions: options,
        reason: 'Cancelled',
      );
    });
    final cancelDs = TiktokVideoRemoteDataSource(
      youtubeDirectExtractor: YoutubeDirectExtractor(dio: cancelDio),
      dioHelper: _StubServerDioHelper(({required path, baseUrl, data}) async {
        throw StateError('Should not fall back on cancel');
      }),
    );
    await expectLater(
      cancelDs.resolveMedia(
        'https://youtu.be/k7d0FANlZwQ',
        const VideoLink(
          id: 'quality-720',
          quality: '720p',
          link: '',
          height: 720,
          isDeferred: true,
        ),
        cancelToken: cancelToken,
      ),
      throwsA(isA<DioException>().having(
        (e) => e.type,
        'type',
        DioExceptionType.cancel,
      )),
    );
  });

  test('chunked Range download downloads multi-chunk audio, recovers from partial drop, and muxes video+audio',
      () async {
    final audioBytes = _makeMp4Payload(5000, 17);
    final videoBytes = _makeMp4Payload(9000, 41);

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    final seenRanges = <String>[];
    var videoChunk1Attempts = 0;

    server.listen((HttpRequest request) async {
      final path = request.uri.path;
      if (path == '/forbidden') {
        request.response.statusCode = HttpStatus.forbidden;
        await request.response.close();
        return;
      }

      final payload = path == '/video' ? videoBytes : audioBytes;
      final rangeHeader = request.headers.value(HttpHeaders.rangeHeader) ?? '';
      seenRanges.add('$path:$rangeHeader');

      final match = RegExp(r'^bytes=(\d+)-(\d+)$').firstMatch(rangeHeader);
      final start = match != null ? int.parse(match.group(1)!) : 0;
      final requestedEnd = match != null
          ? int.parse(match.group(2)!)
          : payload.length - 1;
      final end = requestedEnd < payload.length ? requestedEnd : payload.length - 1;

      // Simulate mid-chunk socket drop on video chunk 2 (offset 2048) first attempt
      if (path == '/video' && start == 2048) {
        videoChunk1Attempts++;
        if (videoChunk1Attempts == 1) {
          final socket = await request.response.detachSocket(writeHeaders: false);
          final chunkEnd = start + 512;
          final head = 'HTTP/1.1 206 Partial Content\r\n'
              'Content-Type: video/mp4\r\n'
              'Content-Range: bytes $start-$end/${payload.length}\r\n'
              'Content-Length: ${end - start + 1}\r\n'
              'Connection: close\r\n\r\n';
          socket.add(head.codeUnits);
          socket.add(payload.sublist(start, chunkEnd));
          await socket.flush();
          socket.destroy();
          return;
        }
      }

      final slice = payload.sublist(start, end + 1);
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(
        HttpHeaders.contentTypeHeader,
        path == '/video' ? 'video/mp4' : 'audio/mp4',
      );
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-$end/${payload.length}',
      );
      request.response.contentLength = slice.length;
      request.response.add(slice);
      await request.response.close();
    });

    final base = 'http://${server.address.address}:${server.port}';
    final tmpDir = Directory.systemTemp.createTempSync('yt_chunk_test_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });

    String? muxVideoPath;
    String? muxAudioPath;
    final extractor = YoutubeDirectExtractor(
      audioChunkBytes: 1024,
      videoChunkBytes: 2048,
      muxer: ({required videoPath, required audioPath, required outputPath}) async {
        muxVideoPath = videoPath;
        muxAudioPath = audioPath;
        expect(File(videoPath).readAsBytesSync(), orderedEquals(videoBytes));
        expect(File(audioPath).readAsBytesSync(), orderedEquals(audioBytes));
        final out = File(outputPath);
        out.writeAsBytesSync([...videoBytes, ...audioBytes]);
      },
    );

    // 1) Audio-only chunked download
    final audioSave = '${tmpDir.path}${Platform.pathSeparator}track.m4a';
    final audioProgress = <List<int>>[];
    await extractor.downloadResolvedMedia(
      media: ResolvedMedia(
        url: '$base/audio',
        filename: 'track.m4a',
        extension: '.m4a',
        mediaKind: MediaKind.audio,
        expectedBytes: audioBytes.length,
        useChunkedRange: true,
      ),
      savePath: audioSave,
      onReceiveProgress: (r, t) => audioProgress.add([r, t]),
    );
    expect(File(audioSave).readAsBytesSync(), orderedEquals(audioBytes));
    expect(File('$audioSave.part').existsSync(), isFalse);
    expect(audioProgress.last, [audioBytes.length, audioBytes.length]);
    expect(
      seenRanges.where((r) => r.startsWith('/audio:bytes=')).length,
      5,
    );

    // 2) Dual video + audio download with mid-chunk recovery + mux + temp cleanup
    final videoSave = '${tmpDir.path}${Platform.pathSeparator}video.mp4';
    final muxProgress = <double>[];
    await extractor.downloadResolvedMedia(
      media: ResolvedMedia(
        url: '$base/video',
        audioUrl: '$base/audio',
        filename: 'video.mp4',
        extension: '.mp4',
        mediaKind: MediaKind.video,
        expectedBytes: videoBytes.length,
        audioExpectedBytes: audioBytes.length,
        useChunkedRange: true,
      ),
      savePath: videoSave,
      onReceiveProgress: (r, t) {
        if (t > 0) muxProgress.add(r / t);
      },
    );
    expect(videoChunk1Attempts, 2);
    expect(File(videoSave).readAsBytesSync(), orderedEquals([...videoBytes, ...audioBytes]));
    expect(File(muxVideoPath!).existsSync(), isFalse);
    expect(File(muxAudioPath!).existsSync(), isFalse);
    expect(muxProgress.last, 1.0);
    for (var i = 1; i < muxProgress.length; i++) {
      expect(muxProgress[i], greaterThanOrEqualTo(muxProgress[i - 1]));
    }

    // 3) HTTP 403 fails immediately without burning 5 retries
    var forbiddenCount = 0;
    final forbiddenDio = Dio();
    forbiddenDio.httpClientAdapter = _MockAdapter((options, _) async {
      forbiddenCount++;
      return ResponseBody.fromString('', 403);
    });
    final forbiddenExtractor = YoutubeDirectExtractor(dio: forbiddenDio);
    final failPath = '${tmpDir.path}${Platform.pathSeparator}forbidden.m4a';
    await expectLater(
      forbiddenExtractor.downloadResolvedMedia(
        media: const ResolvedMedia(
          url: 'https://cdn.example/forbidden',
          filename: 'forbidden.m4a',
          extension: '.m4a',
          mediaKind: MediaKind.audio,
          expectedBytes: 1024,
          useChunkedRange: true,
        ),
        savePath: failPath,
      ),
      throwsA(anything),
    );
    expect(forbiddenCount, 1);
    expect(File('$failPath.part').existsSync(), isFalse);

    // 4) CancelToken cancels mid-download cleanly and deletes temp/part files
    final midCancel = CancelToken();
    final stalledServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => stalledServer.close(force: true));
    stalledServer.listen((HttpRequest req) async {
      req.response.statusCode = HttpStatus.partialContent;
      req.response.headers.set(HttpHeaders.contentTypeHeader, 'audio/mp4');
      req.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes 0-1023/10240',
      );
      req.response.add(_makeMp4Payload(256, 3));
      await req.response.flush();
      midCancel.cancel('paused by user');
    });

    final cancelExtractor = YoutubeDirectExtractor(audioChunkBytes: 1024);
    final cancelSave = '${tmpDir.path}${Platform.pathSeparator}cancelled.m4a';
    await expectLater(
      cancelExtractor.downloadResolvedMedia(
        media: ResolvedMedia(
          url: 'http://${stalledServer.address.address}:${stalledServer.port}/audio',
          filename: 'cancelled.m4a',
          extension: '.m4a',
          mediaKind: MediaKind.audio,
          expectedBytes: 10240,
          useChunkedRange: true,
        ),
        savePath: cancelSave,
        cancelToken: midCancel,
      ),
      throwsA(isA<DioException>().having(
        (e) => e.type,
        'type',
        DioExceptionType.cancel,
      )),
    );
    expect(File(cancelSave).existsSync(), isFalse);
    expect(File('$cancelSave.part').existsSync(), isFalse);
  });
}
