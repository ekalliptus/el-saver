import 'package:el_saver/src/features/social_videos_downloader/data/repositories/video_repo.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/repositories/video_base_repo.dart';

import '../../container_injector.dart';
import 'data/data_source/video_remote_data_source.dart';
import 'data/data_source/youtube_direct_extractor.dart';
import 'domain/usecase/get_video_usecase.dart';
import 'domain/usecase/get_audio_url_usecase.dart';
import 'domain/usecase/resolve_media_usecase.dart';
import 'domain/usecase/save_video_usecase.dart';
import 'presentation/bloc/downloader_bloc/downloader_bloc.dart';
import 'presentation/bloc/theme_bloc/theme_bloc.dart';

void initDownloader() {
  // data source
  sl.registerLazySingleton<YoutubeDirectExtractor>(
    () => YoutubeDirectExtractor(),
  );
  sl.registerLazySingleton<VideoBaseRemoteDataSource>(
    () => TiktokVideoRemoteDataSource(
      dioHelper: sl(),
      youtubeDirectExtractor: sl(),
    ),
  );
  // repository
  sl.registerLazySingleton<VideoBaseRepo>(
    () => VideoRepo(remoteDataSource: sl() /*, networkInfo: sl()*/),
  );
  // use-case
  sl.registerLazySingleton<GetVideoUseCase>(
    () => GetVideoUseCase(videoRepo: sl()),
  );
  sl.registerLazySingleton<GetAudioUrlUseCase>(
    () => GetAudioUrlUseCase(videoRepo: sl()),
  );
  sl.registerLazySingleton<ResolveMediaUseCase>(
    () => ResolveMediaUseCase(videoRepo: sl()),
  );
  sl.registerLazySingleton<SaveVideoUseCase>(
    () => SaveVideoUseCase(videoRepo: sl()),
  );
  // downloader bloc
  sl.registerFactory(
    () => DownloaderBloc(
      getVideoUseCase: sl(),
      getAudioUrlUseCase: sl(),
      resolveMediaUseCase: sl(),
      saveVideoUseCase: sl(),
    ),
  );
  // theme bloc
  sl.registerFactory(
    () => ThemeBloc(),
  );
}
