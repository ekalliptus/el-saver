import 'dart:io';

import 'package:dio/dio.dart';
import 'package:el_saver/src/core/error/failure.dart';
import 'package:el_saver/src/core/helpers/dio_helper.dart';
import 'package:el_saver/src/core/utils/api_config.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/video_remote_data_source.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDioHelper implements DioHelper {
  final Future<Response<dynamic>> Function({
    required String path,
    String? baseUrl,
    dynamic data,
  }) onPost;

  final Future<Response<dynamic>> Function({
    required String path,
    String? baseUrl,
  })? onGet;

  final void Function(String baseUrl)? onResetClient;

  _FakeDioHelper(this.onPost, {this.onGet, this.onResetClient});

  @override
  Dio get dio => Dio();

  @override
  void resetClient(String baseUrl) {
    onResetClient?.call(baseUrl);
  }

  @override
  Future<Response<dynamic>> post({
    required String path,
    dynamic data,
    Map<String, dynamic>? queryParams,
    String? baseUrl,
    Map<String, dynamic>? customHeaders,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) {
    return onPost(path: path, baseUrl: baseUrl, data: data);
  }

  @override
  Future<Response<dynamic>> get({
    required String path,
    Map<String, dynamic>? queryParams,
    String? baseUrl,
    Map<String, dynamic>? customHeaders,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) {
    if (onGet != null) {
      return onGet!(path: path, baseUrl: baseUrl);
    }
    throw UnimplementedError();
  }

  @override
  Future<Response<dynamic>> download({
    required String downloadLink,
    required String savePath,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) {
    throw UnimplementedError();
  }

  @override
  Future<Response<dynamic>> downloadImage({
    required String savePath,
    required String downloadLink,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) {
    throw UnimplementedError();
  }
}

void main() {
  const ytUrl = 'https://youtu.be/X4OW-LJW7jk';

  test('timeout config matches expected YouTube resilience values', () {
    expect(ApiConfig.ytdlpConnectTimeoutSeconds, 15);
    expect(ApiConfig.ytdlpInfoTimeoutSeconds, 45);
  });

  test(
      'connectionError surfaces serverConnectionError and skips redundant /download retry',
      () async {
    final calls = <String>[];
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        calls.add('$baseUrl$path');
        throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.connectionError,
          error: const SocketException('Failed host lookup: api.ekalliptus.com'),
        );
      }),
    );

    final result = await ds.getVideo(ytUrl);
    expect(result.success, isFalse);
    expect(result.message, AppStrings.serverConnectionError);
    expect(
      calls.where((c) => c == '${ApiConfig.ytdlpApiUrl}/download'),
      isEmpty,
    );
  });

  test('badCertificate surfaces serverTlsError', () async {
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        if (baseUrl == ApiConfig.ytdlpApiUrl) {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badCertificate,
            error: const HandshakeException('CERTIFICATE_VERIFY_FAILED'),
          );
        }
        return Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'status': 'error',
            'error': {'code': 'error.api.youtube.api_error'},
          },
        );
      }),
    );

    final result = await ds.getVideo(ytUrl);
    expect(result.success, isFalse);
    expect(result.message, AppStrings.serverTlsError);
  });

  test('receiveTimeout surfaces serverTimeoutError', () async {
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        if (baseUrl == ApiConfig.ytdlpApiUrl) {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.receiveTimeout,
          );
        }
        return Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'status': 'error',
            'error': {'code': 'error.api.youtube.api_error'},
          },
        );
      }),
    );

    final result = await ds.getVideo(ytUrl);
    expect(result.success, isFalse);
    expect(result.message, AppStrings.serverTimeoutError);
  });

  test('HTTP 400 public URL validation error maps to invalidLinkError',
      () async {
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        if (baseUrl == ApiConfig.ytdlpApiUrl) {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: path),
              statusCode: 400,
              data: {'detail': 'Only public HTTP(S) URLs are supported'},
            ),
          );
        }
        throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.connectionError,
        );
      }),
    );

    final result = await ds.getVideo('not a valid url');
    expect(result.success, isFalse);
    expect(result.message, AppStrings.invalidLinkError);
  });

  test('HTTP 500 server detail surfaces message and status instead of generic failure',
      () async {
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        if (baseUrl == ApiConfig.ytdlpApiUrl) {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: path),
              statusCode: 500,
              data: {'detail': 'Video unavailable'},
            ),
          );
        }
        throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.badResponse,
          response: Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 502,
          ),
        );
      }),
    );

    final result = await ds.getVideo(ytUrl);
    expect(result.success, isFalse);
    expect(result.message, 'Video unavailable (HTTP 500)');
  });

  test('getVideo extracts clean URL from caption + URL paste input', () async {
    String? sentUrl;
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        if (baseUrl == ApiConfig.ytdlpApiUrl && path == '/info') {
          sentUrl = (data as Map)['url'] as String?;
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'status': 'ok',
              'title': 'Upin & Ipin',
              'thumbnail': '',
              'formats': [
                {'height': 720, 'quality': '720p', 'ext': 'mp4'}
              ],
            },
          );
        }
        throw UnimplementedError();
      }),
    );

    final result =
        await ds.getVideo('Upin & Ipin https://youtu.be/X4OW-LJW7jk!');
    expect(sentUrl, ytUrl);
    expect(result.success, isTrue);
    expect(result.srcUrl, ytUrl);
  });

  test('HTTP 500 long YouTube bot-challenge surfaces friendly message without auth dialog',
      () async {
    final longBotError =
        'ERROR: [youtube] X4OW-LJW7jk: Sign in to confirm you’re not a bot. '
        'This helps protect our community. Use --cookies-from-browser or --cookies '
        'for the authentication. See https://github.com/yt-dlp/yt-dlp/wiki/FAQ#how-do-i-pass-cookies-to-yt-dlp '
        'for how to manually pass cookies. Also see https://github.com/yt-dlp/yt-dlp/wiki/Extractors#exporting-youtube-cookies';
    expect(longBotError.length, greaterThan(140));

    final calls = <String>[];
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        calls.add('$baseUrl$path');
        if (baseUrl == ApiConfig.ytdlpApiUrl) {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: path),
              statusCode: 500,
              data: {
                'detail': longBotError,
                'errorType': 'bot-challenge',
              },
            ),
          );
        }
        return Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'status': 'error',
            'error': {'code': 'error.api.youtube.api_error'},
          },
        );
      }),
    );

    final result = await ds.getVideo(ytUrl);
    expect(result.success, isFalse);
    expect(result.message, AppStrings.serverBotChallengeError);
    expect(
      calls.where((c) => c == '${ApiConfig.ytdlpApiUrl}/download'),
      isEmpty,
    );
    expect(
      ApiConfig.cobaltInstances.any((u) => u.contains('co.eepy.today')),
      isFalse,
    );
  });

  test('Threads URL routes directly to yt-dlp /info before Cobalt', () async {
    const threadsUrl = 'https://www.threads.com/%40zuck/post/Dgps-VkkfXs';
    final calls = <String>[];
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        calls.add('$baseUrl$path');
        if (baseUrl == ApiConfig.ytdlpApiUrl && path == '/info') {
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'status': 'ok',
              'title': 'Public thread',
              'thumbnail': 'https://cdn.example/thumb.jpg',
              'formats': [
                {
                  'quality': 'Video 1',
                  'height': 1,
                  'extension': '.mp4',
                  'mediaKind': 'video',
                }
              ],
            },
          );
        }
        throw UnimplementedError('Unexpected fallback call to $baseUrl$path');
      }),
    );

    final result = await ds.getVideo(threadsUrl);
    expect(result.success, isTrue);
    expect(calls, ['${ApiConfig.ytdlpApiUrl}/info']);
  });

  test('resolveMedia uses async /jobs/download polling and resolves /files URL',
      () async {
    final calls = <String>[];
    var polls = 0;
    final ds = TiktokVideoRemoteDataSource(
      pollInterval: const Duration(milliseconds: 1),
      dioHelper: _FakeDioHelper(
        ({required path, baseUrl, data}) async {
          calls.add('POST $baseUrl$path');
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 202,
            data: {'jobId': '0123456789abcdef0123456789abcdef', 'status': 'queued'},
          );
        },
        onGet: ({required path, baseUrl}) async {
          calls.add('GET $baseUrl$path');
          polls++;
          if (polls == 1) {
            return Response<dynamic>(
              requestOptions: RequestOptions(path: path),
              statusCode: 200,
              data: {
                'jobId': '0123456789abcdef0123456789abcdef',
                'status': 'processing',
              },
            );
          }
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'jobId': '0123456789abcdef0123456789abcdef',
              'status': 'done',
              'result': {
                'status': 'tunnel',
                'url': '/files/merged123.mp4',
                'filename': 'Upin & Ipin.mp4',
                'mediaKind': 'video',
              },
            },
          );
        },
      ),
    );

    final media = await ds.resolveMedia(
      ytUrl,
      const VideoLink(
        id: 'quality-1080',
        quality: '1080p',
        link: '',
        height: 1080,
        isDeferred: true,
      ),
    );

    expect(media.url, '${ApiConfig.ytdlpApiUrl}/files/merged123.mp4');
    expect(media.extension, '.mp4');
    expect(calls, [
      'POST ${ApiConfig.ytdlpApiUrl}/jobs/download',
      'GET ${ApiConfig.ytdlpApiUrl}/jobs/0123456789abcdef0123456789abcdef',
      'GET ${ApiConfig.ytdlpApiUrl}/jobs/0123456789abcdef0123456789abcdef',
    ]);
  });

  test('resolveMedia falls back to synchronous /download when /jobs/download returns 404',
      () async {
    final calls = <String>[];
    final ds = TiktokVideoRemoteDataSource(
      pollInterval: const Duration(milliseconds: 1),
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        calls.add('POST $path');
        if (path == '/jobs/download') {
          throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.badResponse,
            response: Response<dynamic>(
              requestOptions: RequestOptions(path: path),
              statusCode: 404,
              data: {'detail': 'Not Found'},
            ),
          );
        }
        return Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'status': 'tunnel',
            'url': '/files/legacy.mp4',
            'filename': 'video.mp4',
            'mediaKind': 'video',
          },
        );
      }),
    );

    final media = await ds.resolveMedia(
      ytUrl,
      const VideoLink(
        id: 'quality-720',
        quality: '720p',
        link: '',
        height: 720,
        isDeferred: true,
      ),
    );

    expect(media.url, '${ApiConfig.ytdlpApiUrl}/files/legacy.mp4');
    expect(calls, ['POST /jobs/download', 'POST /download']);
  });

  test('resolveMedia surfaces job error classification and honors CancelToken',
      () async {
    final botDs = TiktokVideoRemoteDataSource(
      pollInterval: const Duration(milliseconds: 1),
      dioHelper: _FakeDioHelper(
        ({required path, baseUrl, data}) async => Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 202,
          data: {'jobId': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'status': 'queued'},
        ),
        onGet: ({required path, baseUrl}) async => Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'jobId': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
            'status': 'error',
            'detail': 'Sign in to confirm you are not a bot',
            'errorType': 'bot-challenge',
          },
        ),
      ),
    );

    await expectLater(
      botDs.resolveMedia(
        ytUrl,
        const VideoLink(
          id: 'quality-720',
          quality: '720p',
          link: '',
          height: 720,
          isDeferred: true,
        ),
      ),
      throwsA(
        isA<Exception>().having(
          (e) => e.toString(),
          'message',
          contains(AppStrings.serverBotChallengeError),
        ),
      ),
    );

    final authDs = TiktokVideoRemoteDataSource(
      pollInterval: const Duration(milliseconds: 1),
      dioHelper: _FakeDioHelper(
        ({required path, baseUrl, data}) async => Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 202,
          data: {'jobId': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'status': 'queued'},
        ),
        onGet: ({required path, baseUrl}) async => Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {
            'jobId': 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb',
            'status': 'error',
            'detail': 'Private video',
            'errorType': 'auth-required',
          },
        ),
      ),
    );

    await expectLater(
      authDs.resolveMedia(
        ytUrl,
        const VideoLink(
          id: 'quality-720',
          quality: '720p',
          link: '',
          height: 720,
          isDeferred: true,
        ),
      ),
      throwsA(isA<AuthRequiredFailure>()),
    );

    final cancelToken = CancelToken();
    final cancelDs = TiktokVideoRemoteDataSource(
      pollInterval: const Duration(seconds: 30),
      dioHelper: _FakeDioHelper(
        ({required path, baseUrl, data}) async {
          Future<void>.delayed(
            const Duration(milliseconds: 10),
            () => cancelToken.cancel('user paused'),
          );
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 202,
            data: {
              'jobId': 'cccccccccccccccccccccccccccccccc',
              'status': 'queued',
            },
          );
        },
        onGet: ({required path, baseUrl}) async => Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 200,
          data: {'status': 'processing'},
        ),
      ),
    );

    await expectLater(
      cancelDs.resolveMedia(
        ytUrl,
        const VideoLink(
          id: 'quality-720',
          quality: '720p',
          link: '',
          height: 720,
          isDeferred: true,
        ),
        cancelToken: cancelToken,
      ),
      throwsA(
        isA<DioException>().having(
          (e) => e.type,
          'type',
          DioExceptionType.cancel,
        ),
      ),
    );
  });

  test('bilibili shortlinks route directly to Rust /info before Cobalt', () async {
    final calls = <String>[];
    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
        calls.add('$baseUrl$path');
        if (baseUrl == ApiConfig.ytdlpApiUrl && path == '/info') {
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'status': 'ok',
              'title': 'Spider-Man Bstation',
              'thumbnail': 'https://pic.bstarstatic.com/thumb.jpg',
              'formats': [
                {
                  'height': 532,
                  'ext': 'mp4',
                  'quality': '532p',
                  'filesize': 299894289,
                  'extension': '.mp4',
                  'mediaKind': 'video',
                },
                {
                  'height': 356,
                  'ext': 'mp4',
                  'quality': '356p',
                  'filesize': 194638755,
                  'extension': '.mp4',
                  'mediaKind': 'video',
                },
              ],
              'audio': {
                'quality': 'Audio (MP3)',
                'ext': 'mp3',
                'height': 0,
                'filesize': null,
                'mode': 'audio',
                'extension': '.mp3',
                'mediaKind': 'audio',
              },
            },
          );
        }
        throw StateError('Unexpected request to $baseUrl$path');
      }),
    );

    final model = await ds.getVideo('https://bili.im/NbJJu0u');
    expect(model.success, isTrue);
    expect(model.title, 'Spider-Man Bstation');
    expect(model.videoLinks.length, 3);
    expect(calls, ['${ApiConfig.ytdlpApiUrl}/info']);
  });

  test('resolveMedia survives transient polling errors and resets pooled client',
      () async {
    var pollCount = 0;
    var resetCount = 0;
    final ds = TiktokVideoRemoteDataSource(
      pollInterval: const Duration(milliseconds: 5),
      dioHelper: _FakeDioHelper(
        ({required path, baseUrl, data}) async => Response<dynamic>(
          requestOptions: RequestOptions(path: path),
          statusCode: 202,
          data: {
            'jobId': 'dddddddddddddddddddddddddddddddd',
            'status': 'queued',
          },
        ),
        onResetClient: (_) => resetCount++,
        onGet: ({required path, baseUrl}) async {
          pollCount++;
          if (pollCount <= 5) {
            throw DioException(
              requestOptions: RequestOptions(path: path),
              type: DioExceptionType.connectionError,
              error: const SocketException('Software caused connection abort'),
            );
          }
          return Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 200,
            data: {
              'status': 'done',
              'result': {
                'status': 'tunnel',
                'url': '/files/bili_retry.mp4',
                'filename': 'bili_retry.mp4',
                'mediaKind': 'video',
              },
            },
          );
        },
      ),
    );

    final resolved = await ds.resolveMedia(
      'https://bili.im/NbJJu0u',
      const VideoLink(
        id: 'quality-532',
        quality: '532p',
        link: '',
        height: 532,
        isDeferred: true,
      ),
    );
    expect(pollCount, 6);
    expect(resetCount, 5);
    expect(resolved.url, '${ApiConfig.ytdlpApiUrl}/files/bili_retry.mp4');
  });
}
