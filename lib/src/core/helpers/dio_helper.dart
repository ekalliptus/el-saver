import 'dart:async';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../container_injector.dart';
import 'media_file_utils.dart';
import '../api/interceptors.dart';
import '../utils/app_constants.dart';

class DioHelper {
  final Dio dio;
  final Map<String, Dio> _baseClients = {};

  DioHelper({required this.dio}) {
    dio.options = BaseOptions(
      baseUrl: AppConstants.cobaltBaseUrl,
      receiveDataWhenStatusError: true,
      headers: {
        "Content-Type": "application/json",
        "Accept": "application/json",
      },
    );
    if (kDebugMode && sl.isRegistered<LogInterceptor>()) {
      dio.interceptors.add(sl<LogInterceptor>());
    }
    if (sl.isRegistered<AppInterceptors>()) {
      dio.interceptors.add(sl<AppInterceptors>());
    }
  }

  Dio _clientFor(String baseUrl, Duration connectTimeout) {
    final key = '$baseUrl|${connectTimeout.inMilliseconds}';
    return _baseClients.putIfAbsent(key, () {
      final client = Dio(BaseOptions(
        baseUrl: baseUrl,
        receiveDataWhenStatusError: true,
        connectTimeout: connectTimeout,
      ));
      if (kDebugMode && sl.isRegistered<LogInterceptor>()) {
        client.interceptors.add(sl<LogInterceptor>());
      }
      return client;
    });
  }

  /// Close and drop cached Keep-Alive HTTP clients for [baseUrl] so the next
  /// request opens a fresh TLS/TCP socket after a background suspension.
  void resetClient(String baseUrl) {
    final prefix = '$baseUrl|';
    final keys = _baseClients.keys.where((k) => k.startsWith(prefix)).toList();
    for (final key in keys) {
      _baseClients.remove(key)?.close(force: true);
    }
  }

  Future<Response> get({
    required String path,
    Map<String, dynamic>? queryParams,
    String? baseUrl,
    Map<String, dynamic>? customHeaders,
    CancelToken? cancelToken,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) async {
    if (baseUrl != null) {
      final client =
          _clientFor(baseUrl, connectTimeout ?? const Duration(seconds: 15));
      return await client.get(
        path,
        queryParameters: queryParams,
        cancelToken: cancelToken,
        options: Options(
          headers: customHeaders ?? dio.options.headers,
          receiveTimeout: receiveTimeout ?? const Duration(seconds: 30),
        ),
      );
    }
    return await dio.get(
      path,
      queryParameters: queryParams,
      cancelToken: cancelToken,
    );
  }

  Future<Response> post({
    required String path,
    dynamic data,
    Map<String, dynamic>? queryParams,
    String? baseUrl,
    Map<String, dynamic>? customHeaders,
    Duration? connectTimeout,
    Duration? receiveTimeout,
  }) async {
    if (baseUrl != null) {
      final resolvedConnect = connectTimeout ?? const Duration(seconds: 15);
      final client = _clientFor(baseUrl, resolvedConnect);
      return await client.post(
        path,
        data: data,
        queryParameters: queryParams,
        options: Options(
          headers: customHeaders ?? const {"Content-Type": "application/json"},
          receiveTimeout: receiveTimeout ?? const Duration(seconds: 30),
        ),
      );
    }

    return await dio.post(
      path,
      data: data,
      queryParameters: queryParams,
    );
  }

  bool _isPermanentHttpStatus(int status) =>
      status == 400 ||
      status == 401 ||
      status == 403 ||
      status == 404 ||
      status == 410;

  int? _parseContentRangeTotal(String? header) {
    if (header == null) return null;
    final slash = header.lastIndexOf('/');
    if (slash == -1 || slash + 1 >= header.length) return null;
    final raw = header.substring(slash + 1).trim();
    if (raw == '*') return null;
    return int.tryParse(raw);
  }

  Future<void> _waitWithCancel(Duration delay, CancelToken? cancelToken) async {
    if (cancelToken == null) {
      await Future<void>.delayed(delay);
      return;
    }
    if (cancelToken.isCancelled) return;
    await Future.any<void>([
      Future<void>.delayed(delay),
      cancelToken.whenCancel.then((_) {}),
    ]);
  }

  Future<Response> download({
    required String downloadLink,
    required String savePath,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) async {
    final partFile = File('$savePath.part');
    final directory = partFile.parent;
    if (!directory.existsSync()) {
      await directory.create(recursive: true);
    }

    const maxAttempts = 5;
    const retryDelaysSeconds = [1, 2, 4, 6];
    int received = 0;
    int exactTotal = -1;
    int estimatedTotal = -1;
    bool canResume = false;
    String? contentType;
    Response<ResponseBody>? lastResponse;
    RandomAccessFile? raf;

    try {
      for (int attempt = 0; attempt < maxAttempts; attempt++) {
        if (cancelToken?.isCancelled == true) {
          throw DioException.requestCancelled(
            requestOptions: RequestOptions(path: downloadLink),
            reason: 'Cancelled',
          );
        }

        final downloadDio = Dio(BaseOptions(
          connectTimeout: const Duration(seconds: 30),
          receiveTimeout: const Duration(minutes: 10),
          sendTimeout: const Duration(seconds: 30),
          followRedirects: true,
          maxRedirects: 10,
        ));

        try {
          final headersMap = <String, String>{
            "Accept": "*/*",
            "User-Agent":
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
          };
          if (received > 0 && canResume) {
            headersMap["Range"] = "bytes=$received-";
          }

          final response = await downloadDio.get<ResponseBody>(
            downloadLink,
            cancelToken: cancelToken,
            options: Options(
              headers: headersMap,
              responseType: ResponseType.stream,
            ),
          );
          lastResponse = response;

          final status = response.statusCode ?? 0;
          if (status != 200 && status != 206) {
            throw DioException(
              requestOptions: response.requestOptions,
              type: DioExceptionType.badResponse,
              response: response,
              message: "Download failed with status code: $status",
            );
          }

          final headers = response.headers;
          contentType = headers.value('content-type') ?? contentType;
          final acceptRanges =
              headers.value('accept-ranges')?.toLowerCase() ?? '';
          final contentRange = headers.value('content-range');
          final contentLengthRaw = headers.value('content-length');
          final estimatedLengthRaw = headers.value('estimated-content-length');
          final contentLength = contentLengthRaw != null
              ? (int.tryParse(contentLengthRaw) ?? -1)
              : -1;

          if (status == 206 || acceptRanges.contains('bytes')) {
            canResume = true;
          }

          final isResumedAppend = received > 0 && status == 206;
          if (received > 0 && status == 200) {
            // Server ignored Range header and restarted from byte 0.
            received = 0;
          }

          if (status == 206) {
            final rangeTotal = _parseContentRangeTotal(contentRange);
            if (rangeTotal != null && rangeTotal > 0) {
              exactTotal = rangeTotal;
            } else if (exactTotal <= 0 && contentLength > 0) {
              exactTotal = received + contentLength;
            }
          } else {
            exactTotal = contentLength;
          }

          if (exactTotal > 0) {
            estimatedTotal = exactTotal;
          } else if (estimatedLengthRaw != null) {
            estimatedTotal = int.tryParse(estimatedLengthRaw) ?? -1;
          }

          raf = partFile.openSync(
            mode: isResumedAppend ? FileMode.append : FileMode.write,
          );

          await for (final data in response.data!.stream) {
            raf.writeFromSync(data);
            received += data.length;
            if (onReceiveProgress != null && estimatedTotal > 0) {
              onReceiveProgress(received, estimatedTotal);
            }
          }

          await raf.close();
          raf = null;
          downloadDio.close();

          if (exactTotal > 0 && received < exactTotal) {
            if (canResume && attempt + 1 < maxAttempts) {
              final delay = Duration(
                seconds: retryDelaysSeconds[
                    attempt.clamp(0, retryDelaysSeconds.length - 1)],
              );
              await _waitWithCancel(delay, cancelToken);
              continue;
            }
          }
          break;
        } catch (e) {
          try {
            await raf?.close();
          } catch (_) {}
          raf = null;
          downloadDio.close(force: true);

          if (cancelToken?.isCancelled == true ||
              (e is DioException && e.type == DioExceptionType.cancel)) {
            rethrow;
          }

          if (e is DioException && e.type == DioExceptionType.badResponse) {
            final code = e.response?.statusCode ?? 0;
            if (code == 416 && exactTotal > 0 && received >= exactTotal) {
              break;
            }
            if (code == 416 && attempt + 1 < maxAttempts) {
              received = 0;
              canResume = false;
              final delay = Duration(
                seconds: retryDelaysSeconds[
                    attempt.clamp(0, retryDelaysSeconds.length - 1)],
              );
              await _waitWithCancel(delay, cancelToken);
              continue;
            }
            if (_isPermanentHttpStatus(code)) {
              rethrow;
            }
          }

          if (attempt + 1 >= maxAttempts) {
            rethrow;
          }

          final delay = Duration(
            seconds: retryDelaysSeconds[
                attempt.clamp(0, retryDelaysSeconds.length - 1)],
          );
          await _waitWithCancel(delay, cancelToken);
          if (cancelToken?.isCancelled == true) {
            throw DioException.requestCancelled(
              requestOptions: RequestOptions(path: downloadLink),
              reason: 'Cancelled',
            );
          }
        }
      }

      if (!partFile.existsSync()) {
        throw Exception("Download failed: File was not created");
      }

      final fileSize = partFile.lengthSync();
      if (fileSize == 0) {
        await partFile.delete();
        throw Exception("Download failed: File is empty");
      }
      final prefix = _readPrefixBytes(partFile, 32);
      MediaFileUtils.validate(
        bytes: prefix,
        contentType: contentType,
        received: fileSize,
        expected: exactTotal,
      );
      final destination = File(savePath);
      if (destination.existsSync()) await destination.delete();
      await partFile.rename(savePath);

      return lastResponse!;
    } catch (e) {
      try {
        await raf?.close();
        if (partFile.existsSync()) await partFile.delete();
      } catch (_) {}
      rethrow;
    }
  }

  Future<Response> downloadImage({
    required String downloadLink,
    required String savePath,
    CancelToken? cancelToken,
    Function(int received, int total)? onReceiveProgress,
  }) async {
    Dio imageDio = Dio();

    imageDio.options = BaseOptions(
      connectTimeout: const Duration(seconds: 20),
      receiveTimeout: const Duration(minutes: 5),
      sendTimeout: const Duration(seconds: 20),
      followRedirects: true,
      maxRedirects: 10,
    );

    RandomAccessFile? raf;

    try {
      Response<ResponseBody> response = await imageDio.get<ResponseBody>(
        downloadLink,
        cancelToken: cancelToken,
        options: Options(
          headers: {
            "Accept": "image/*,*/*",
            "User-Agent":
                "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36",
            "Cache-Control": "no-cache",
          },
          responseType: ResponseType.stream,
        ),
      );

      if (response.statusCode != 200 && response.statusCode != 206) {
        throw Exception(
            "Image download failed with status code: ${response.statusCode}");
      }

      final contentLength = response.headers.value('content-length');
      final total =
          contentLength != null ? int.tryParse(contentLength) ?? -1 : -1;

      final file = File('$savePath.part');

      final directory = file.parent;
      if (!directory.existsSync()) {
        await directory.create(recursive: true);
      }

      raf = file.openSync(mode: FileMode.write);
      int received = 0;

      await response.data!.stream.listen(
        (data) {
          raf!.writeFromSync(data);
          received += data.length;
          if (onReceiveProgress != null && total > 0) {
            onReceiveProgress(received, total);
          }
        },
        onError: (error) {
          throw Exception("Stream error during image download: $error");
        },
        cancelOnError: true,
      ).asFuture();

      await raf.close();
      raf = null;

      if (!file.existsSync()) {
        throw Exception("Image download failed: File was not created");
      }

      final fileSize = file.lengthSync();
      if (fileSize == 0) {
        await file.delete();
        throw Exception("Image download failed: File is empty");
      }

      final bytes = _readPrefixBytes(file, 32);
      final extension = MediaFileUtils.validate(
        bytes: bytes,
        contentType: response.headers.value('content-type'),
        received: fileSize,
        expected: total,
      );
      if (!const ['.jpg', '.png', '.webp', '.gif'].contains(extension)) {
        await file.delete();
        throw Exception("Downloaded file is not a valid image format");
      }
      final destination = File(savePath);
      if (destination.existsSync()) await destination.delete();
      await file.rename(savePath);

      return response;
    } catch (e) {
      try {
        await raf?.close();
        final file = File('$savePath.part');
        if (file.existsSync()) await file.delete();
      } catch (_) {}
      rethrow;
    }
  }

  static List<int> _readPrefixBytes(File file, int count) {
    final handle = file.openSync(mode: FileMode.read);
    try {
      return handle.readSync(count);
    } finally {
      handle.closeSync();
    }
  }
}
