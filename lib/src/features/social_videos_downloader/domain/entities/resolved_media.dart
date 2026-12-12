import 'package:equatable/equatable.dart';

import 'video_link.dart';

class ResolvedMedia extends Equatable {
  final String url;
  final String filename;
  final String extension;
  final MediaKind mediaKind;
  final String? audioUrl;
  final Map<String, String>? headers;
  final int? expectedBytes;
  final int? audioExpectedBytes;
  final bool useChunkedRange;

  const ResolvedMedia({
    required this.url,
    required this.filename,
    required this.extension,
    required this.mediaKind,
    this.audioUrl,
    this.headers,
    this.expectedBytes,
    this.audioExpectedBytes,
    this.useChunkedRange = false,
  });

  @override
  List<Object?> get props => [
        url,
        filename,
        extension,
        mediaKind,
        audioUrl,
        headers,
        expectedBytes,
        audioExpectedBytes,
        useChunkedRange,
      ];
}
