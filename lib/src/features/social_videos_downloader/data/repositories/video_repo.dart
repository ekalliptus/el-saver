import 'package:dartz/dartz.dart';
import 'package:dio/dio.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/models/video_model.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/resolved_media.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/mappers.dart';

import '../../../../core/error/error_handler.dart';
import '../../../../core/error/failure.dart';
import '../../domain/repositories/video_base_repo.dart';
import '../data_source/download_error_classifier.dart';
import '../data_source/video_remote_data_source.dart';

class VideoRepo implements VideoBaseRepo {
  final VideoBaseRemoteDataSource remoteDataSource;
  //final NetworkInfo networkInfo;

  VideoRepo({required this.remoteDataSource /*, required this.networkInfo*/});

  @override
  Future<Either<Failure, Video>> getVideo(String videoLink) async {
    try {
      final VideoModel video = await remoteDataSource.getVideo(videoLink);
      return Right(video.toDomain());
    } on DioException catch (error) {
      return Left(ErrorHandler.handle(error).failure);
    } on Failure catch (failure) {
      return Left(failure);
    } catch (error) {
      final text = error.toString();
      return Left(ServerFailure(
          message: text.startsWith('Exception: ') ? text.substring(11) : text));
    }
  }

  @override
  Future<Either<Failure, String>> getAudioUrl(String videoLink,
      {CancelToken? cancelToken}) async {
    try {
      final url = await remoteDataSource.getAudioUrl(
        videoLink,
        cancelToken: cancelToken,
      );
      return Right(url);
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        return const Left(CancelRequestFailure());
      }
      final described = DownloadErrorClassifier.describeFailure(error);
      if (described != null) {
        return Left(ServerFailure(message: described));
      }
      return Left(ErrorHandler.handle(error).failure);
    } on Failure catch (failure) {
      return Left(failure);
    } catch (error) {
      final text = error.toString();
      return Left(ServerFailure(
          message: text.startsWith('Exception: ') ? text.substring(11) : text));
    }
  }

  @override
  Future<Either<Failure, ResolvedMedia>> resolveMedia(
      String sourceUrl, VideoLink option,
      {CancelToken? cancelToken}) async {
    try {
      return Right(await remoteDataSource.resolveMedia(
        sourceUrl,
        option,
        cancelToken: cancelToken,
      ));
    } on DioException catch (error) {
      if (error.type == DioExceptionType.cancel) {
        return const Left(CancelRequestFailure());
      }
      final described = DownloadErrorClassifier.describeFailure(error);
      if (described != null) {
        return Left(ServerFailure(message: described));
      }
      return Left(ErrorHandler.handle(error).failure);
    } on Failure catch (failure) {
      return Left(failure);
    } catch (error) {
      // Data source failures are already localized user-facing strings
      // ("Exception: <pesan>"); keep them instead of a generic fallback.
      final text = error.toString();
      return Left(ServerFailure(
          message: text.startsWith('Exception: ') ? text.substring(11) : text));
    }
  }

  @override
  Future<Either<Failure, String>> saveVideo({
    required String videoLink,
    required String savePath,
    ResolvedMedia? media,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) async {
    try {
      final String message = await remoteDataSource.saveVideo(
        savePath: savePath,
        videoLink: videoLink,
        media: media,
        cancelToken: cancelToken,
        onReceiveProgress: onReceiveProgress,
      );
      return Right(message);
    } on DioException catch (error) {
      return Left(ErrorHandler.handle(error).failure);
    } on Failure catch (failure) {
      return Left(failure);
    } catch (error) {
      final text = error.toString();
      return Left(ServerFailure(
          message: text.startsWith('Exception: ') ? text.substring(11) : text));
    }
  }
}
