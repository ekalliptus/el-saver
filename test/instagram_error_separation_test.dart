import 'package:dio/dio.dart';
import 'package:el_saver/src/core/error/failure.dart';
import 'package:el_saver/src/core/helpers/dio_helper.dart';
import 'package:el_saver/src/core/utils/api_config.dart';
import 'package:el_saver/src/core/utils/app_constants.dart';
import 'package:el_saver/src/core/utils/app_strings.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/download_error_classifier.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/data_source/video_remote_data_source.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/models/video_model.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/repositories/video_repo.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/resolved_media.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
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
  void resetClient(String baseUrl) {}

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

class _SaveErrorDataSource implements VideoBaseRemoteDataSource {
  @override
  Future<String> getAudioUrl(String videoLink,
          {CancelToken? cancelToken}) async =>
      '';

  @override
  Future<VideoModel> getVideo(String videoLink) async =>
      throw UnimplementedError();

  @override
  Future<ResolvedMedia> resolveMedia(String sourceUrl, VideoLink option,
          {CancelToken? cancelToken}) async =>
      throw UnimplementedError();

  @override
  Future<String> saveVideo({
    required String videoLink,
    required String savePath,
    ResolvedMedia? media,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) async {
    throw Exception('Download failed: File is empty');
  }
}

void main() {
  const igReelUrl = 'https://www.instagram.com/reel/Cxyz12345/';

  test('separates 429 rate-limit, Cobalt fetch.empty, and genuine Instagram auth', () {
    final rateLimit = DownloadErrorClassifier.classify(
      'HTTP Error 429: Too Many Requests',
      igReelUrl,
    );
    expect(rateLimit, isA<TooManyRequestsFailure>());
    expect(rateLimit, isNot(isA<AuthRequiredFailure>()));

    final indonesianLimit = DownloadErrorClassifier.classify(
      'Terlalu banyak permintaan, coba lagi nanti',
      igReelUrl,
    );
    expect(indonesianLimit, isA<TooManyRequestsFailure>());

    final cobaltEmpty = DownloadErrorClassifier.classify(
      'Cobalt error: error.api.fetch.empty',
      igReelUrl,
    );
    expect(cobaltEmpty, isA<ServerFailure>());
    expect(cobaltEmpty, isNot(isA<AuthRequiredFailure>()));

    final cannotAccess = DownloadErrorClassifier.classify(
      AppStrings.cannotAccessContent,
      igReelUrl,
    );
    expect(cannotAccess, isA<ServerFailure>());
    expect(cannotAccess, isNot(isA<AuthRequiredFailure>()));

    final genuineAuth = DownloadErrorClassifier.classify(
      'This video is private; login required to view',
      igReelUrl,
    );
    expect(genuineAuth, isA<AuthRequiredFailure>());
    expect((genuineAuth as AuthRequiredFailure).platform, SocialPlatform.instagram);
  });

  test('getVideo stops immediately without retrying when primary returns 429', () async {
    final calls = <String>[];
    final dio = _FakeDioHelper(({required path, baseUrl, data}) async {
      calls.add('$baseUrl$path');
      return Response<dynamic>(
        requestOptions: RequestOptions(path: path),
        statusCode: 200,
        data: {
          'status': 'error',
          'error': {'code': 'error.api.rate_limited'},
        },
      );
    });

    final ds = TiktokVideoRemoteDataSource(dioHelper: dio);
    await expectLater(
      ds.getVideo(igReelUrl),
      throwsA(isA<TooManyRequestsFailure>()),
    );
    expect(calls, hasLength(1));
  });

  test('yt-dlp 429 on /info does not retry with /download for Instagram', () async {
    final calls = <String>[];
    final dio = _FakeDioHelper(({required path, baseUrl, data}) async {
      calls.add('$baseUrl$path');
      if (baseUrl == ApiConfig.ytdlpApiUrl && path == '/info') {
        throw DioException(
          requestOptions: RequestOptions(path: path),
          response: Response<dynamic>(
            requestOptions: RequestOptions(path: path),
            statusCode: 429,
            data: {'detail': 'Terlalu banyak permintaan, coba lagi nanti'},
          ),
        );
      }
      return Response<dynamic>(
        requestOptions: RequestOptions(path: path),
        statusCode: 200,
        data: {
          'status': 'error',
          'error': {'code': 'error.api.fetch.empty'},
        },
      );
    });

    final ds = TiktokVideoRemoteDataSource(dioHelper: dio);
    await expectLater(
      ds.getVideo(igReelUrl),
      throwsA(isA<TooManyRequestsFailure>()),
    );
    expect(
      calls.where((c) => c == '${ApiConfig.ytdlpApiUrl}/download'),
      isEmpty,
    );
  });

  test('VideoRepo.saveVideo preserves file-save failure separately from auth/429',
      () async {
    final repo = VideoRepo(remoteDataSource: _SaveErrorDataSource());
    final res = await repo.saveVideo(
      videoLink: 'https://cdn.example/reel.mp4',
      savePath: '/tmp/reel.mp4',
    );
    res.fold(
      (failure) {
        expect(failure, isA<ServerFailure>());
        expect(failure.message, 'Download failed: File is empty');
      },
      (_) => fail('Expected failure'),
    );
  });
}
