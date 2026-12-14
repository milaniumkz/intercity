import 'dart:convert';
import 'dart:io';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';

class _NoTokens implements ApiTokenStore {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}

void main() {
  test(
      'slow fragmented HTTP response survives longer than one receive interval',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    final payload = {'value': 'Поездка: проверка медленного соединения'};
    server.listen((request) async {
      requests++;
      await request.drain<void>();
      request.response.headers.contentType = ContentType.json;
      request.response.bufferOutput = false;
      final bytes = utf8.encode(jsonEncode(payload));
      for (var i = 0; i < bytes.length; i += 12) {
        request.response.add(
            bytes.sublist(i, i + 12 > bytes.length ? bytes.length : i + 12));
        await request.response.flush();
        await Future<void>.delayed(const Duration(milliseconds: 250));
      }
      await request.response.close();
    });
    final primary = Dio(), alternate = Dio();
    addTearDown(() {
      primary.close(force: true);
      alternate.close(force: true);
    });
    final api = ApiClient(
        dio: primary,
        loginFallbackDio: alternate,
        tokenStore: _NoTokens(),
        baseUrl: 'http://127.0.0.1:${server.port}/api');
    final response = await api.get('/wallet',
        options: Options(receiveTimeout: const Duration(seconds: 1)));
    expect(response.data, payload);
    expect(requests, 1);
  });

  test('actual TCP truncation during login recovers once on a fresh connection',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    var requests = 0;
    server.listen((request) async {
      await request.drain<void>();
      if (++requests == 1) {
        final socket = await request.response.detachSocket(writeHeaders: false);
        socket.write(
            'HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: 500\r\n\r\n{"access');
        await socket.flush();
        socket.destroy();
      } else {
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(
            {'accessToken': 'mock-access', 'refreshToken': 'mock-refresh'}));
        await request.response.close();
      }
    });
    final primary = Dio(), alternate = Dio();
    addTearDown(() {
      primary.close(force: true);
      alternate.close(force: true);
    });
    final api = ApiClient(
        dio: primary,
        loginFallbackDio: alternate,
        tokenStore: _NoTokens(),
        baseUrl: 'http://127.0.0.1:${server.port}/api');
    final response = await api
        .post('/auth/login', data: {'phone': 'mock', 'password': 'mock'});
    expect(response.data['accessToken'], 'mock-access');
    expect(requests, 2);
  });
}
