import 'dart:io';

import 'package:dio/dio.dart';
import 'package:el_saver/src/core/helpers/dio_helper.dart';
import 'package:el_saver/src/core/utils/api_config.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/video_remote_data_source.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDioHelper implements DioHelper {
  final Future<Response<dynamic>> Function({
    required String path,
    String? baseUrl,
    dynamic data,
  }) onPost;

  _FakeDioHelper(this.onPost);

  @override
  Dio get dio => Dio();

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
  }) {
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

    final ds = TiktokVideoRemoteDataSource(
      dioHelper: _FakeDioHelper(({required path, baseUrl, data}) async {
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
  });
}
