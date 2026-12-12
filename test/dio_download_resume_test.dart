import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:el_saver/src/core/helpers/dio_helper.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('DioHelper.download resumes partial transfer with Range 206 after socket drop',
      () async {
    final fullBytes = Uint8List(256 * 1024);
    const header = [0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x69, 0x73, 0x6F, 0x6D];
    for (int i = 0; i < header.length; i++) {
      fullBytes[i] = header[i];
    }
    for (int i = header.length; i < fullBytes.length; i++) {
      fullBytes[i] = i % 251;
    }

    const splitOffset = 64 * 1024;
    final seenRangeHeaders = <String?>[];
    var requestCount = 0;

    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));

    server.listen((HttpRequest request) async {
      requestCount++;
      seenRangeHeaders.add(request.headers.value(HttpHeaders.rangeHeader));

      if (requestCount == 1) {
        final socket = await request.response.detachSocket(writeHeaders: false);
        final head = 'HTTP/1.1 200 OK\r\n'
            'Content-Type: video/mp4\r\n'
            'Accept-Ranges: bytes\r\n'
            'Content-Length: ${fullBytes.length}\r\n'
            'Connection: close\r\n\r\n';
        socket.add(head.codeUnits);
        socket.add(fullBytes.sublist(0, splitOffset));
        await socket.flush();
        socket.destroy();
        return;
      }

      final range = request.headers.value(HttpHeaders.rangeHeader) ?? '';
      final match = RegExp(r'^bytes=(\d+)-$').firstMatch(range);
      final start = match != null ? int.parse(match.group(1)!) : 0;
      final chunk = fullBytes.sublist(start);
      request.response.statusCode = HttpStatus.partialContent;
      request.response.headers.set(HttpHeaders.contentTypeHeader, 'video/mp4');
      request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
      request.response.headers.set(
        HttpHeaders.contentRangeHeader,
        'bytes $start-${fullBytes.length - 1}/${fullBytes.length}',
      );
      request.response.contentLength = chunk.length;
      request.response.add(chunk);
      await request.response.close();
    });

    final tmpDir = Directory.systemTemp.createTempSync('dio_resume_test_');
    addTearDown(() {
      if (tmpDir.existsSync()) tmpDir.deleteSync(recursive: true);
    });
    final savePath = '${tmpDir.path}${Platform.pathSeparator}video.mp4';

    final helper = DioHelper(dio: Dio());
    final progressSamples = <List<int>>[];

    await helper.download(
      downloadLink: 'http://${server.address.address}:${server.port}/video.mp4',
      savePath: savePath,
      onReceiveProgress: (received, total) =>
          progressSamples.add([received, total]),
    );

    expect(requestCount, 2);
    expect(seenRangeHeaders, [null, 'bytes=$splitOffset-']);
    expect(File('$savePath.part').existsSync(), isFalse);
    expect(File(savePath).readAsBytesSync(), orderedEquals(fullBytes));
    expect(progressSamples.last, [fullBytes.length, fullBytes.length]);
  });
}
