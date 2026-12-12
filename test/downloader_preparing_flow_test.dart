import 'dart:async';
import 'dart:io';

import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:el_saver/src/core/error/failure.dart';
import 'package:el_saver/src/core/utils/app_enums.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/models/video_model.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/resolved_media.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/repositories/video_base_repo.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/usecase/get_audio_url_usecase.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/usecase/get_video_usecase.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/usecase/resolve_media_usecase.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/usecase/save_video_usecase.dart';
import 'package:el_saver/src/features/social_videos_downloader/presentation/bloc/downloader_bloc/downloader_bloc.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _StubVideoRepo implements VideoBaseRepo {
  Future<Either<Failure, ResolvedMedia>> Function(
    String sourceUrl,
    VideoLink option,
    CancelToken? cancelToken,
  )? onResolveMedia;

  Future<Either<Failure, String>> Function(
    String videoLink,
    String savePath,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  )? onSaveVideo;

  @override
  Future<Either<Failure, Video>> getVideo(String videoLink) async {
    return Right(VideoModel.fromYtdlpInfo(const {'title': 'x', 'formats': []}, videoLink));
  }

  @override
  Future<Either<Failure, String>> getAudioUrl(String videoLink,
      {CancelToken? cancelToken}) async {
    return const Right('https://cdn.example/audio.mp3');
  }

  @override
  Future<Either<Failure, ResolvedMedia>> resolveMedia(
    String sourceUrl,
    VideoLink option, {
    CancelToken? cancelToken,
  }) {
    if (onResolveMedia != null) {
      return onResolveMedia!(sourceUrl, option, cancelToken);
    }
    return Future.value(
      Right(ResolvedMedia(
        url: 'https://cdn.example/video.mp4',
        filename: 'video.mp4',
        extension: option.extension,
        mediaKind: option.mediaKind,
      )),
    );
  }

  @override
  Future<Either<Failure, String>> saveVideo({
    required String videoLink,
    required String savePath,
    ResolvedMedia? media,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) {
    if (onSaveVideo != null) {
      return onSaveVideo!(videoLink, savePath, cancelToken, onReceiveProgress);
    }
    return Future.value(const Right('Saved'));
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    tempDir = await Directory.systemTemp.createTemp('elsaver_bloc_test_');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async => tempDir.path);
  });

  tearDown(() async {
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    if (tempDir.existsSync()) {
      await tempDir.delete(recursive: true);
    }
  });

  Video sampleVideo() => const Video(
        success: true,
        message: 'Success',
        srcUrl: 'https://youtu.be/X4OW-LJW7jk',
        ogUrl: 'https://youtu.be/X4OW-LJW7jk',
        title: 'Upin & Ipin',
        picture: '',
        images: [],
        timeTaken: 'now',
        rId: 'vid-123',
        videoLinks: [
          VideoLink(
            id: 'quality-1080',
            quality: '1080p',
            link: '',
            height: 1080,
            extension: '.webm',
            isDeferred: true,
          ),
        ],
      );

  test(
      'inserts preparing item immediately while resolveMedia runs and migrates path when resolved extension differs',
      () async {
    final resolveCompleter = Completer<Either<Failure, ResolvedMedia>>();
    final repo = _StubVideoRepo();
    repo.onResolveMedia = (_, __, ___) => resolveCompleter.future;
    repo.onSaveVideo = (url, savePath, cancelToken, onProgress) async {
      onProgress?.call(50, 100);
      return const Right('Saved');
    };

    final bloc = DownloaderBloc(
      getVideoUseCase: GetVideoUseCase(videoRepo: repo),
      getAudioUrlUseCase: GetAudioUrlUseCase(videoRepo: repo),
      resolveMediaUseCase: ResolveMediaUseCase(videoRepo: repo),
      saveVideoUseCase: SaveVideoUseCase(videoRepo: repo),
    );
    addTearDown(bloc.close);

    final loadingReached = Completer<void>();
    final doneReached = Completer<void>();
    final states = <DownloaderState>[];
    final sub = bloc.stream.listen((state) {
      states.add(state);
      if (state is DownloaderSaveVideoLoading &&
          state.path != null &&
          state.path!.endsWith('.webm') &&
          !loadingReached.isCompleted) {
        loadingReached.complete();
      }
      if (state is DownloaderSaveVideoSuccess && !doneReached.isCompleted) {
        doneReached.complete();
      }
    });
    addTearDown(sub.cancel);

    final video = sampleVideo();
    bloc.add(DownloaderSaveVideo(
      video: video,
      selectedLink: video.videoLinks.single,
    ));

    await loadingReached.future;
    expect(bloc.newDownloads, hasLength(1));
    expect(bloc.newDownloads.single.status, DownloadStatus.downloading);
    expect(bloc.newDownloads.single.progress, 0.0);
    expect(bloc.newDownloads.single.path, endsWith('.webm'));

    resolveCompleter.complete(
      const Right(ResolvedMedia(
        url: 'https://api.ekalliptus.com/ytdlp/files/abc.mp4',
        filename: 'Upin & Ipin.mp4',
        extension: '.mp4',
        mediaKind: MediaKind.video,
      )),
    );

    await doneReached.future;
    expect(bloc.newDownloads, hasLength(1));
    expect(bloc.newDownloads.single.status, DownloadStatus.success);
    expect(bloc.newDownloads.single.progress, 100.0);
    expect(bloc.newDownloads.single.path, endsWith('.mp4'));
    expect(bloc.newDownloads.single.selectedLink,
        'https://api.ekalliptus.com/ytdlp/files/abc.mp4');
  });

  test('marks preparing item as error when resolveMedia fails', () async {
    final resolveCompleter = Completer<Either<Failure, ResolvedMedia>>();
    final repo = _StubVideoRepo();
    repo.onResolveMedia = (_, __, ___) => resolveCompleter.future;

    final bloc = DownloaderBloc(
      getVideoUseCase: GetVideoUseCase(videoRepo: repo),
      getAudioUrlUseCase: GetAudioUrlUseCase(videoRepo: repo),
      resolveMediaUseCase: ResolveMediaUseCase(videoRepo: repo),
      saveVideoUseCase: SaveVideoUseCase(videoRepo: repo),
    );
    addTearDown(bloc.close);

    final loadingReached = Completer<void>();
    final failureReached = Completer<void>();
    final sub = bloc.stream.listen((state) {
      if (state is DownloaderSaveVideoLoading && !loadingReached.isCompleted) {
        loadingReached.complete();
      }
      if (state is DownloaderSaveVideoFailure && !failureReached.isCompleted) {
        failureReached.complete();
      }
    });
    addTearDown(sub.cancel);

    final video = sampleVideo();
    bloc.add(DownloaderSaveVideo(
      video: video,
      selectedLink: video.videoLinks.single,
    ));

    await loadingReached.future;
    expect(bloc.newDownloads, hasLength(1));
    expect(bloc.newDownloads.single.status, DownloadStatus.downloading);

    resolveCompleter.complete(
      const Left(ServerFailure(message: 'YouTube bot verification required')),
    );

    await failureReached.future;
    expect(bloc.newDownloads, hasLength(1));
    expect(bloc.newDownloads.single.status, DownloadStatus.error);
    expect(bloc.newDownloads.single.progress, 0.0);
  });
}
