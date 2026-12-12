import 'package:equatable/equatable.dart';
import 'package:el_saver/src/features/social_videos_downloader/domain/entities/video.dart';

import '../../../../core/utils/app_constants.dart';
import '../../../../core/utils/app_enums.dart';

class DownloadItem extends Equatable {
  final Video video;
  final String selectedLink;
  final String selectedLinkId;
  final DownloadStatus status;
  final String path;
  final double progress;
  final SocialPlatform platform;
  final String videoTitle;
  final DateTime downloadTime;
  final String? thumbnailPath;
  final String? errorMessage;

  DownloadItem({
    required this.video,
    required this.selectedLink,
    this.selectedLinkId = '',
    required this.status,
    required this.path,
    this.progress = 0.0,
    this.platform = SocialPlatform.unknown,
    this.videoTitle = "",
    this.thumbnailPath,
    this.errorMessage,
    DateTime? downloadTime,
  }) : downloadTime = downloadTime ?? DateTime.now();

  @override
  List<Object?> get props => [
        video,
        selectedLink,
        selectedLinkId,
        status,
        path,
        progress,
        platform,
        videoTitle,
        downloadTime,
        thumbnailPath,
        errorMessage,
      ];

  String get platformName => _platformNames[platform] ?? "Unknown";

  DownloadItem copyWith({
    Video? video,
    String? selectedLink,
    String? selectedLinkId,
    DownloadStatus? status,
    String? path,
    double? progress,
    SocialPlatform? platform,
    String? videoTitle,
    DateTime? downloadTime,
    String? thumbnailPath,
    String? errorMessage,
    bool clearError = false,
  }) {
    return DownloadItem(
      video: video ?? this.video,
      selectedLink: selectedLink ?? this.selectedLink,
      selectedLinkId: selectedLinkId ?? this.selectedLinkId,
      status: status ?? this.status,
      path: path ?? this.path,
      progress: progress ?? this.progress,
      platform: platform ?? this.platform,
      videoTitle: videoTitle ?? this.videoTitle,
      downloadTime: downloadTime ?? this.downloadTime,
      thumbnailPath: thumbnailPath ?? this.thumbnailPath,
      errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
    );
  }

  Map<String, dynamic> toJson() {
    return {
      'video': video.toJson(),
      'selectedLink': selectedLink,
      'selectedLinkId': selectedLinkId,
      'status': status.name,
      'path': path,
      'progress': progress,
      'platform': platform.name,
      'videoTitle': videoTitle,
      'downloadTime': downloadTime.toIso8601String(),
      'thumbnailPath': thumbnailPath,
      'errorMessage': errorMessage,
    };
  }

  factory DownloadItem.fromJson(Map<String, dynamic> json) {
    return DownloadItem(
      video: Video.fromJson(json['video']),
      selectedLink: json['selectedLink'],
      selectedLinkId: json['selectedLinkId']?.toString() ?? '',
      status: DownloadStatus.values.firstWhere(
        (e) => e.name == json['status'],
        orElse: () => DownloadStatus.error,
      ),
      path: json['path'],
      progress: json['progress']?.toDouble() ?? 0.0,
      platform: SocialPlatform.values.firstWhere(
        (e) => e.name == json['platform'],
        orElse: () => SocialPlatform.unknown,
      ),
      videoTitle: json['videoTitle'] ?? "",
      downloadTime: DateTime.parse(json['downloadTime']),
      thumbnailPath: json['thumbnailPath'],
      errorMessage: json['errorMessage']?.toString(),
    );
  }

  static SocialPlatform detectPlatform(String url) {
    final u = url.toLowerCase();

    // Order matters: check more-specific subdomains first
    // (music.youtube.com contains youtube.com; threads.net is Meta).
    for (final entry in _urlPatterns.entries) {
      for (final pattern in entry.value) {
        if (u.contains(pattern)) return entry.key;
      }
    }

    return SocialPlatform.unknown;
  }

  static const Map<SocialPlatform, List<String>> _urlPatterns = {
    SocialPlatform.youtubeMusic: ['music.youtube.com'],
    SocialPlatform.threads: ['threads.net', 'threads.com'],
    SocialPlatform.tiktok: ['tiktok.com', 'douyin.com', 'v.douyin.com'],
    SocialPlatform.instagram: ['instagram.com'],
    SocialPlatform.facebook: ['facebook.com', 'fb.watch', 'fb.com'],
    SocialPlatform.youtube: ['youtube.com', 'youtu.be', 'youtube-nocookie.com'],
    SocialPlatform.twitter: ['twitter.com', 'x.com', 't.co'],
    SocialPlatform.bilibili: [
      'bilibili.tv',
      'biliintl.com',
      'bili.im',
      'b23.tv',
      'bilibili.com',
    ],
  };

  static String platformNameOf(SocialPlatform p) =>
      _platformNames[p] ?? "Unknown";

  static const Map<SocialPlatform, String> _platformNames = {
    SocialPlatform.facebook: "Facebook",
    SocialPlatform.instagram: "Instagram",
    SocialPlatform.threads: "Threads",
    SocialPlatform.twitter: "Twitter/X",
    SocialPlatform.youtube: "YouTube",
    SocialPlatform.youtubeMusic: "YouTube Music",
    SocialPlatform.tiktok: "TikTok",
    SocialPlatform.bilibili: "Bilibili Global / Bstation",
    SocialPlatform.unknown: "Unknown",
  };
}
