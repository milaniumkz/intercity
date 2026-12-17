import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_admin/core/api/admin_api_client.dart';
import 'package:intercity_shared/intercity_shared.dart';

void main() {
  test(
      'Android selects the reachable InterCity host before sending the password',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    const primary = 'api.intercity.89-207-255-27.sslip.io';
    const alternate = 'api.intercity.89-207-255-27.nip.io';
    final probes = <String>[];
    final requests = <Uri>[];
    final client = AdminApiClient(
      baseUrl: 'https://$primary/api',
      tokenStore: _MemoryAdminTokenStore(),
      probeDio: _buildMockDio((options) async {
        expect(options.headers.containsKey('Authorization'), isFalse);
        expect(options.method, 'GET');
        probes.add(options.uri.host);
        if (options.uri.host == primary) {
          throw DioException(
              requestOptions: options, type: DioExceptionType.connectionError);
        }
        return _jsonBody({'passengerMinPriceKzt': 500});
      }),
      dio: _buildMockDio((options) async {
        requests.add(options.uri);
        if (options.method == 'POST') {
          expect(options.data, {'phone': 'fixture', 'password': 'fixture'});
          return _jsonBody({
            'accessToken': 'access-token',
            'refreshToken': 'refresh-token',
            'user': {'role': 'ADMIN'},
          });
        }
        expect(options.headers['Authorization'], 'Bearer access-token');
        return _jsonBody({'ok': true});
      }),
    );
    await client.login('fixture', 'fixture');
    await client.get('/admin/dashboard');
    expect(probes, [primary, alternate]);
    expect(requests, [
      Uri.parse('https://$alternate/api/auth/admin/login'),
      Uri.parse('https://$alternate/api/admin/dashboard'),
    ]);
  });

  group('AdminApiClient refresh flow', () {
    test('missing refresh token clears stale session and notifies the app',
        () async {
      final store = _MemoryAdminTokenStore()
        ..values['admin_access_token'] = 'stale-access';
      final before = AdminApiClient.sessionExpired.value;
      var refreshCalls = 0;
      final client = AdminApiClient(
        dio: _buildMockDio((_) async => _jsonBody({}, statusCode: 401)),
        refreshDio: _buildMockDio((_) async {
          refreshCalls++;
          return _jsonBody({});
        }),
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );
      await expectLater(
          client.get('/admin/dashboard'), throwsA(isA<DioException>()));
      expect(store.values, isEmpty);
      expect(refreshCalls, 0);
      expect(AdminApiClient.sessionExpired.value, greaterThan(before));
    });

    test('reuses one refresh request for concurrent unauthorized calls',
        () async {
      final store = _MemoryAdminTokenStore()
        ..values['admin_access_token'] = 'stale-access'
        ..values['admin_refresh_token'] = 'valid-refresh';
      var refreshCalls = 0;

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/admin/secure') {
          final authHeader = options.headers['Authorization']?.toString();
          if (authHeader == 'Bearer fresh-access') {
            return _jsonBody(<String, dynamic>{'ok': true});
          }
          return _jsonBody(
            const <String, dynamic>{'message': 'Unauthorized'},
            statusCode: 401,
          );
        }
        return _jsonBody(
          const <String, dynamic>{'message': 'Not found'},
          statusCode: 404,
        );
      });

      final refreshDio = _buildMockDio((options) async {
        if (options.path == '/auth/refresh') {
          refreshCalls++;
          return _jsonBody(<String, dynamic>{
            'accessToken': 'fresh-access',
            'refreshToken': 'fresh-refresh',
          });
        }
        return _jsonBody(
          const <String, dynamic>{'message': 'Not found'},
          statusCode: 404,
        );
      });

      final client = AdminApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      final responses = await Future.wait<dynamic>([
        client.get('/admin/secure'),
        client.get('/admin/secure'),
      ]);

      expect(refreshCalls, 1);
      expect(responses, hasLength(2));
      expect(responses.first.data, <String, dynamic>{'ok': true});
      expect(store.values['admin_access_token'], 'fresh-access');
      expect(store.values['admin_refresh_token'], 'fresh-refresh');
    });

    test('clears tokens and throws managed auth error when refresh fails',
        () async {
      final store = _MemoryAdminTokenStore()
        ..values['admin_access_token'] = 'stale-access'
        ..values['admin_refresh_token'] = 'expired-refresh';

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/admin/secure') {
          return _jsonBody(
            const <String, dynamic>{'message': 'Unauthorized'},
            statusCode: 401,
          );
        }
        return _jsonBody(
          const <String, dynamic>{'message': 'Not found'},
          statusCode: 404,
        );
      });

      final refreshDio = _buildMockDio((options) async {
        if (options.path == '/auth/refresh') {
          return _jsonBody(
            const <String, dynamic>{'message': 'refresh expired'},
            statusCode: 401,
          );
        }
        return _jsonBody(
          const <String, dynamic>{'message': 'Not found'},
          statusCode: 404,
        );
      });

      final client = AdminApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      await expectLater(
        client.get('/admin/secure'),
        throwsA(
          isA<DioException>().having(
            (error) => error.error,
            'error',
            isA<AuthSessionExpiredException>(),
          ),
        ),
      );
      expect(store.values['admin_access_token'], isNull);
      expect(store.values['admin_refresh_token'], isNull);
    });

    test('does not refresh the refresh endpoint itself', () async {
      final store = _MemoryAdminTokenStore()
        ..values['admin_access_token'] = 'stale-access'
        ..values['admin_refresh_token'] = 'valid-refresh';
      var refreshCalls = 0;
      var refreshEndpointCalls = 0;

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/auth/refresh') {
          refreshEndpointCalls++;
          return _jsonBody(
            const <String, dynamic>{'message': 'Unauthorized'},
            statusCode: 401,
          );
        }
        return _jsonBody(
          const <String, dynamic>{'message': 'Not found'},
          statusCode: 404,
        );
      });

      final refreshDio = _buildMockDio((options) async {
        refreshCalls++;
        return _jsonBody(
          const <String, dynamic>{'message': 'Not found'},
          statusCode: 404,
        );
      });

      final client = AdminApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      await expectLater(
        client.post(
          '/auth/refresh',
          data: <String, dynamic>{'refreshToken': 'valid-refresh'},
        ),
        throwsA(isA<DioException>()),
      );
      expect(refreshEndpointCalls, 1);
      expect(refreshCalls, 0);
    });
  });
}

class _MemoryAdminTokenStore implements AdminTokenStore {
  final Map<String, String> values = <String, String>{};

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }
}

Dio _buildMockDio(
  Future<ResponseBody> Function(RequestOptions options) handler,
) {
  final dio = Dio(BaseOptions(baseUrl: 'https://api.intercity.invalid/api'));
  dio.httpClientAdapter = _MockAdapter(handler);
  return dio;
}

ResponseBody _jsonBody(
  dynamic data, {
  int statusCode = 200,
}) {
  return ResponseBody.fromString(
    jsonEncode(data),
    statusCode,
    headers: <String, List<String>>{
      Headers.contentTypeHeader: <String>[Headers.jsonContentType],
    },
  );
}

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this._handler);

  final Future<ResponseBody> Function(RequestOptions options) _handler;

  @override
  void close({bool force = false}) {}

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) {
    return _handler(options);
  }
}
