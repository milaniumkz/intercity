import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';

import '../api/api_client.dart';
import 'realtime_auth.dart';

class SseConnection {
  SseConnection({required this.stream, required this.close});

  final Stream<Map<String, dynamic>> stream;
  final Future<void> Function() close;
}

class SseService {
  static Future<SseConnection?> connect(
    String path, {
    Map<String, dynamic>? queryParameters,
    Dio? client,
    Future<String?> Function()? tokenReader,
    Duration idleTimeout = const Duration(seconds: 60),
  }) async {
    final token = await (tokenReader ?? realtimeAccessToken)();
    if (token == null || token.isEmpty) return null;

    final dio = client ?? Dio();
    dio.options = BaseOptions(
      baseUrl: ApiClient.currentBaseUrl,
      connectTimeout: const Duration(seconds: 20),
      // The server emits a heartbeat every 15 seconds. A lost mobile socket
      // must become reconnectable rather than waiting for a 12-hour timeout.
      receiveTimeout: idleTimeout,
      responseType: ResponseType.stream,
      headers: {
        'Authorization': 'Bearer $token',
        'Accept': 'text/event-stream',
        'Cache-Control': 'no-cache',
      },
    );

    final cancelToken = CancelToken();
    final controller = StreamController<Map<String, dynamic>>.broadcast();
    StreamSubscription<String>? linesSub;
    Future<void>? closing;
    Future<void> close() => closing ??= (() async {
          cancelToken.cancel('SSE closed by client');
          await linesSub?.cancel();
          dio.close(force: true);
          if (!controller.isClosed) await controller.close();
        })();

    try {
      final res = await dio.get<ResponseBody>(
        path,
        queryParameters: queryParameters,
        cancelToken: cancelToken,
      );
      final body = res.data;
      if (body == null) {
        await close();
        return null;
      }

      String? eventName;
      final dataLines = <String>[];

      void flush() {
        if (dataLines.isEmpty) {
          eventName = null;
          return;
        }
        final rawData = dataLines.join('\n');
        Object? parsed;
        try {
          parsed = jsonDecode(rawData);
        } catch (_) {
          parsed = rawData;
        }
        final payload = <String, dynamic>{
          'event': eventName ?? 'message',
        };
        if (parsed is Map) {
          payload['data'] = Map<String, dynamic>.from(parsed);
        } else {
          payload['data'] = parsed;
        }
        if (!controller.isClosed) {
          controller.add(payload);
        }
        eventName = null;
        dataLines.clear();
      }

      linesSub = body.stream
          .timeout(idleTimeout)
          .map<List<int>>((chunk) => chunk)
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
        (line) {
          if (line.startsWith('event:')) {
            eventName = line.substring(6).trim();
            return;
          }
          if (line.startsWith('data:')) {
            dataLines.add(line.substring(5).trimLeft());
            return;
          }
          if (line.trim().isEmpty) {
            flush();
          }
        },
        onDone: () async {
          flush();
          await close();
        },
        onError: (error, stackTrace) async {
          if (!controller.isClosed) controller.addError(error, stackTrace);
          await close();
        },
        cancelOnError: true,
      );
    } catch (_) {
      await close();
      return null;
    }

    return SseConnection(
      stream: controller.stream,
      close: close,
    );
  }
}
