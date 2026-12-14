import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/services/sse_service_io.dart';

class _StreamAdapter implements HttpClientAdapter {
  _StreamAdapter(this.source, {this.status = 200});
  final Stream<Uint8List> source;
  final int status;
  bool closed = false;
  @override
  void close({bool force = false}) {
    closed = true;
  }

  @override
  Future<ResponseBody> fetch(RequestOptions options,
      Stream<Uint8List>? requestStream, Future<void>? cancelFuture) async {
    expect(options.headers['Authorization'], 'Bearer test-token');
    return ResponseBody(source, status, headers: {
      'content-type': ['text/event-stream']
    });
  }
}

void main() {
  test('silent broken connection times out and releases the transport',
      () async {
    final source = StreamController<Uint8List>();
    final adapter = _StreamAdapter(source.stream);
    final connection = await SseService.connect('/realtime/me/stream',
        client: Dio()..httpClientAdapter = adapter,
        tokenReader: () async => 'test-token',
        idleTimeout: const Duration(milliseconds: 40));
    expect(connection, isNotNull);
    await expectLater(
        connection!.stream.toList().timeout(const Duration(seconds: 3)),
        throwsA(anyOf(isA<TimeoutException>(), isA<DioException>())));
    await connection.close();
    expect(adapter.closed, isTrue);
    await source.close();
  });

  test('heartbeats keep a slow connection alive and fragmented UTF8 is decoded',
      () async {
    final source = StreamController<Uint8List>();
    final adapter = _StreamAdapter(source.stream);
    final connection = (await SseService.connect('/realtime/me/stream',
        client: Dio()..httpClientAdapter = adapter,
        tokenReader: () async => 'test-token',
        idleTimeout: const Duration(milliseconds: 100)))!;
    final events = <Map<String, dynamic>>[];
    final done = Completer<void>();
    connection.stream
        .listen(events.add, onError: done.completeError, onDone: done.complete);
    var count = 0;
    final timer = Timer.periodic(const Duration(milliseconds: 30), (timer) {
      source.add(
          Uint8List.fromList(utf8.encode('event: heartbeat\ndata: {}\n\n')));
      if (++count == 5) {
        timer.cancel();
        final bytes =
            utf8.encode('event: order-event\ndata: {"text":"Поездка"}\n\n');
        for (final byte in bytes) {
          source.add(Uint8List.fromList([byte]));
        }
        unawaited(source.close());
      }
    });
    addTearDown(timer.cancel);
    await done.future.timeout(const Duration(seconds: 3));
    expect(events.where((e) => e['event'] == 'heartbeat'), hasLength(5));
    expect(events.last['data'], {'text': 'Поездка'});
    await connection.close();
    expect(adapter.closed, isTrue);
  });

  test('initial failed connection returns promptly and closes its client',
      () async {
    final adapter = _StreamAdapter(const Stream.empty(), status: 503);
    expect(
        await SseService.connect('/realtime/me/stream',
            client: Dio()..httpClientAdapter = adapter,
            tokenReader: () async => 'test-token'),
        isNull);
    expect(adapter.closed, isTrue);
  });
}
