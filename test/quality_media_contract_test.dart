import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:el_saver/src/core/utils/app_constants.dart';
import 'package:el_saver/src/features/social_videos_downloader/data/models/video_model.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/download_item.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video_link.dart';
import 'package:el_saver/src/features/social_videos_downloader/presentation/widgets/downloader_Screen/bottom_sheet/count_view.dart';

void main() {
  test('yt-dlp info preserves all quality options as deferred video links', () {
    final video = VideoModel.fromYtdlpInfo({
      'status': 'ok',
      'title': 'Example',
      'thumbnail': 'https://x/thumb.jpg',
      'formats': [
        {'quality': '1080p', 'height': 1080, 'ext': 'mp4', 'filesize': 300},
        {'quality': '720p', 'height': 720, 'ext': 'mp4', 'filesize': 200},
        {'quality': '480p', 'height': 480, 'ext': 'mp4', 'filesize': 100},
      ],
      'audio': {'quality': 'Audio (MP3)', 'ext': 'mp3', 'mode': 'audio'},
    }, 'https://youtube.com/watch?v=x');

    expect(video.videoLinks, hasLength(4));
    expect(video.videoLinks.take(3).map((e) => e.height), [1080, 720, 480]);
    expect(video.videoLinks.take(3).every((e) => e.isDeferred), isTrue);
    expect(video.videoLinks.last.mediaKind, MediaKind.audio);
    expect(video.videoLinks.last.extension, '.mp3');
  });

  test('Threads info preserves video-first mixed media types and extensions',
      () {
    final video = VideoModel.fromYtdlpInfo({
      'status': 'ok',
      'title': 'Thread',
      'formats': [
        {
          'quality': 'Video 1',
          'height': 1,
          'extension': '.mp4',
          'mediaKind': 'video',
        },
        {
          'quality': 'Image 2',
          'height': 2,
          'extension': '.jpg',
          'mediaKind': 'image',
        },
      ],
    }, 'https://threads.com/@u/post/x');

    expect(video.videoLinks.map((e) => e.mediaKind), [
      MediaKind.video,
      MediaKind.image,
    ]);
    expect(video.videoLinks.map((e) => e.extension), ['.mp4', '.jpg']);
    expect(video.videoLinks.first.isDeferred, isTrue);
  });

  test('Cobalt metadata keeps audio and picker media kinds', () {
    final audio = VideoModel.fromCobalt({
      'status': 'tunnel',
      'url': 'https://x/signed',
      'filename': 'song.mp3',
    }, 'https://music.youtube.com/watch?v=x');
    expect(audio.videoLinks.single.mediaKind, MediaKind.audio);
    expect(audio.videoLinks.single.extension, '.mp3');

    final picker = VideoModel.fromCobalt({
      'status': 'picker',
      'picker': [
        {'type': 'photo', 'url': 'https://x/no-extension'},
        {'type': 'gif', 'url': 'https://x/animated'},
        {'type': 'video', 'url': 'https://x/video'},
      ],
    }, 'https://instagram.com/p/x');
    expect(picker.videoLinks.map((e) => e.mediaKind), [
      MediaKind.image,
      MediaKind.gif,
      MediaKind.video,
    ]);
    expect(picker.videoLinks.map((e) => e.extension), ['.jpg', '.gif', '.mp4']);
  });

  test('VideoLink JSON remains backward compatible while preserving metadata',
      () {
    final link = VideoLink.fromJson({
      'quality': '720p',
      'link': '',
      'height': 720,
      'extension': '.webm',
      'mediaKind': 'video',
      'isDeferred': true,
      'id': '720-video',
    });
    expect(VideoLink.fromJson(link.toJson()), link);

    final old = VideoLink.fromJson({'quality': 'Best', 'link': 'https://x/v'});
    expect(old.mediaKind, MediaKind.video);
    expect(old.extension, '.mp4');
    expect(old.isDeferred, isFalse);
  });

  test('target platform detection includes Bilibili Global and aliases', () {
    expect(DownloadItem.detectPlatform('https://www.bilibili.tv/id/video/123'),
        SocialPlatform.bilibili);
    expect(DownloadItem.detectPlatform('https://biliintl.com/en/play/1/2'),
        SocialPlatform.bilibili);
    expect(DownloadItem.detectPlatform('https://bili.im/NbJJu0u'),
        SocialPlatform.bilibili);
    expect(DownloadItem.detectPlatform('https://b23.tv/abc123'),
        SocialPlatform.bilibili);
    expect(DownloadItem.detectPlatform('https://www.bilibili.com/video/BV1xx411c7mD'),
        SocialPlatform.bilibili);
    expect(DownloadItem.platformNameOf(SocialPlatform.bilibili),
        'Bilibili Global / Bstation');
  });

  testWidgets(
      'BottomSheetCountItems defaults to audio for YouTube Music and video for YouTube',
      (tester) async {
    const links = [
      VideoLink(
        id: 'yt-direct-1080p',
        quality: '📺 1080p',
        link: '',
        height: 1080,
        mediaKind: MediaKind.video,
        mode: 'video',
        extension: '.mp4',
        isDeferred: true,
      ),
      VideoLink(
        id: 'yt-direct-audio',
        quality: '🎵 Audio Only',
        link: '',
        mediaKind: MediaKind.audio,
        mode: 'audio',
        extension: '.m4a',
        isDeferred: true,
      ),
    ];

    VideoLink? selectedMusic;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BottomSheetCountItems(
            key: const ValueKey('ytm'),
            videoData: const Video(
              success: true,
              message: 'Success',
              srcUrl: 'https://music.youtube.com/watch?v=fHI8X4OXluQ',
              ogUrl: '',
              title: 'Blinding Lights',
              picture: '',
              images: [],
              timeTaken: '',
              rId: 'ytm-1',
              videoLinks: links,
            ),
            onChanged: (link) => selectedMusic = link,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(selectedMusic?.mediaKind, MediaKind.audio);

    VideoLink? selectedVideo;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: BottomSheetCountItems(
            key: const ValueKey('yt'),
            videoData: const Video(
              success: true,
              message: 'Success',
              srcUrl: 'https://youtu.be/k7d0FANlZwQ',
              ogUrl: '',
              title: 'Kelakuan Tetangga',
              picture: '',
              images: [],
              timeTaken: '',
              rId: 'yt-1',
              videoLinks: links,
            ),
            onChanged: (link) => selectedVideo = link,
          ),
        ),
      ),
    );
    await tester.pump();
    expect(selectedVideo?.height, 1080);
    expect(selectedVideo?.mediaKind, MediaKind.video);
  });
}
