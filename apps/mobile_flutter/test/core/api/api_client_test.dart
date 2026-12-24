import 'dart:convert';
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';
import 'package:intercity_shared/intercity_shared.dart';

void main() {
  group('Sign-in transport recovery', () {
    const primaryBase = 'https://api.intercity.89-207-255-27.sslip.io/api';
    const alternateHost = 'api.intercity.89-207-255-27.nip.io';

    test(
        'production DNS failover preserves login and the next account endpoint',
        () async {
      var primaryCalls = 0;
      final primary = _buildMockDio((options) async {
        primaryCalls++;
        throw DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            error: const SocketException('DNS unavailable'));
      });
      final client = ApiClient(
          dio: primary,
          loginFallbackDio: _buildMockDio((options) async {
            expect(options.uri.host, alternateHost);
            expect(options.uri.scheme, 'https');
            if (options.uri.path == '/api/auth/login') {
              expect(options.data, {'phone': 'test', 'password': 'test'});
              return _jsonBody({'accessToken': 'access'});
            }
            return _jsonBody({'id': 'user'});
          }),
          tokenStore: _MemoryTokenStore(),
          baseUrl: primaryBase);
      await client
          .post('/auth/login', data: {'phone': 'test', 'password': 'test'});
      expect((await client.get('/me')).data['id'], 'user');
      expect(primaryCalls, 1);
    });

    test('a later network change can recover back to the system transport',
        () async {
      var primaryCalls = 0;
      var fallbackCalls = 0;
      var orders = 0;
      final client = ApiClient(
        dio: _buildMockDio((options) async {
          primaryCalls++;
          if (primaryCalls == 1) {
            throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError);
          }
          expect(options.uri.host, Uri.parse(primaryBase).host);
          if (options.method == 'POST') orders++;
          return _jsonBody({'ok': true});
        }),
        loginFallbackDio: _buildMockDio((options) async {
          fallbackCalls++;
          if (fallbackCalls > 1) {
            throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError);
          }
          expect(options.uri.host, alternateHost);
          return _jsonBody({'ok': true});
        }),
        tokenStore: _MemoryTokenStore(),
        baseUrl: primaryBase,
      );
      await client.get('/wallet');
      await client.get('/wallet');
      await client.post('/orders', data: {'address': 'mock'});
      expect(primaryCalls, 3);
      expect(fallbackCalls, 2);
      expect(orders, 1);
    });

    test('a recovered transport handles the next order only once', () async {
      var primaryCalls = 0;
      var orders = 0;
      final client = ApiClient(
          dio: _buildMockDio((options) async {
            primaryCalls++;
            throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError);
          }),
          loginFallbackDio: _buildMockDio((options) async {
            if (options.method == 'POST') {
              orders++;
              expect(options.path, '/orders');
              expect(options.data, {'address': 'mock'});
            }
            return _jsonBody({'ok': true});
          }),
          tokenStore: _MemoryTokenStore(),
          baseUrl: primaryBase);
      await client.get('/wallet');
      expect(
          (await client.post('/orders', data: {'address': 'mock'})).data['ok'],
          isTrue);
      expect(primaryCalls, 1);
      expect(orders, 1);
    });

    test(
        'alternate account read refreshes at the reachable host and retains its transport',
        () async {
      var reads = 0;
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale'
        ..values[AppConstants.refreshTokenKey] = 'saved';
      final client = ApiClient(
          dio: _buildMockDio((options) async => throw DioException(
              requestOptions: options, type: DioExceptionType.connectionError)),
          loginFallbackDio: _buildMockDio((options) async {
            reads++;
            expect(options.uri.host, alternateHost);
            return options.headers['Authorization'] == 'Bearer fresh'
                ? _jsonBody({'id': 'user'})
                : _jsonBody({}, statusCode: 401);
          }),
          refreshDio: _buildMockDio((options) async {
            expect(options.uri.host, alternateHost);
            return _jsonBody(
                {'accessToken': 'fresh', 'refreshToken': 'rotated'});
          }),
          tokenStore: store,
          baseUrl: primaryBase);
      expect((await client.get('/me')).data['id'], 'user');
      expect(reads, 2);
      expect(store.values[AppConstants.refreshTokenKey], 'rotated');
    });

    test('registration probes DNS before its single non-replayed POST',
        () async {
      var writes = 0;
      final client = ApiClient(
          dio: _buildMockDio((options) async {
            expect(options.method, 'GET');
            expect(options.path, '/app/runtime-settings');
            throw DioException(
                requestOptions: options,
                type: DioExceptionType.connectionError);
          }),
          loginFallbackDio: _buildMockDio((options) async {
            expect(options.uri.host, alternateHost);
            if (options.method == 'GET') return _jsonBody({});
            writes++;
            expect(options.uri.path, '/api/auth/register');
            throw DioException(
                requestOptions: options, type: DioExceptionType.receiveTimeout);
          }),
          tokenStore: _MemoryTokenStore(),
          baseUrl: primaryBase);
      await expectLater(client.post('/auth/register', data: {}),
          throwsA(isA<DioException>()));
      expect(writes, 1);
    });

    for (final path in ['/orders/my', '/driver/profile', '/wallet', '/route']) {
      test('read $path survives network loss with query and timeout intact',
          () async {
        var retries = 0;
        final client = ApiClient(
            dio: _buildMockDio((options) async => throw DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: http.ClientException('network changed'))),
            loginFallbackDio: _buildMockDio((options) async {
              retries++;
              expect(options.queryParameters['page'], 2);
              expect(options.headers['X-Test'], 'kept');
              if (path == '/route') {
                expect(options.receiveTimeout, const Duration(seconds: 70));
              }
              return _jsonBody({'ok': true});
            }),
            tokenStore: _MemoryTokenStore(),
            baseUrl: 'https://api.example.com/api');
        expect(
            (await client.get(path,
                    queryParameters: {'page': 2},
                    options: Options(headers: {'X-Test': 'kept'})))
                .data['ok'],
            isTrue);
        expect(retries, 1);
      });
    }

    for (final path in ['/orders', '/wallet/topup', '/payments/create']) {
      test('network change never replays mutation $path', () async {
        var writes = 0;
        var retries = 0;
        final client = ApiClient(
            dio: _buildMockDio((options) async {
              writes++;
              throw DioException(
                  requestOptions: options,
                  type: DioExceptionType.unknown,
                  error: const SocketException('network changed'));
            }),
            loginFallbackDio: _buildMockDio((_) async {
              retries++;
              return _jsonBody({});
            }),
            tokenStore: _MemoryTokenStore(),
            baseUrl: primaryBase);
        await expectLater(
            client.post(path, data: {}), throwsA(isA<DioException>()));
        expect(writes, 1);
        expect(retries, 0);
      });
    }

    test(
        'account bootstrap uses authenticated fallback after native network loss',
        () async {
      var alternateCalls = 0;
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'saved-access';
      final client = ApiClient(
          dio: _buildMockDio((options) async => throw DioException(
              requestOptions: options,
              type: DioExceptionType.unknown,
              error: http.ClientException('Connection lost'))),
          loginFallbackDio: _buildMockDio((options) async {
            alternateCalls++;
            expect(options.path, '/me');
            expect(options.headers['Authorization'], 'Bearer saved-access');
            expect(options.persistentConnection, isFalse);
            return _jsonBody({'id': 'saved-user'});
          }),
          tokenStore: store,
          baseUrl: 'https://api.example.com/api');
      expect((await client.get('/me')).data['id'], 'saved-user');
      expect(alternateCalls, 1);
      expect(store.values[AppConstants.accessTokenKey], 'saved-access');
    });

    for (final cause in <Object>[
      http.ClientException('The network connection was lost'),
      http.ClientException('Сетевое подключение потеряно'),
      const SocketException('Failed host lookup'),
      const HttpException('Connection closed before full header was received'),
      TimeoutException('Connection stalled'),
    ]) {
      test('recovers wrapped ${cause.runtimeType} without matching error text',
          () async {
        var attempts = 0;
        final client = ApiClient(
            dio: _buildMockDio((options) async => throw DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: cause)),
            loginFallbackDio: _buildMockDio((options) async {
              attempts++;
              expect(options.persistentConnection, isFalse);
              expect(options.uri.scheme, 'https');
              return _jsonBody(
                  {'accessToken': 'access', 'refreshToken': 'refresh'});
            }),
            tokenStore: _MemoryTokenStore(),
            baseUrl: 'https://api.example.com/api');
        final result = await client
            .post('/auth/login', data: {'phone': 'test', 'password': 'test'});
        expect(result.data['accessToken'], 'access');
        expect(attempts, 1);
      });
    }

    for (final cause in <Object>[
      http.RequestAbortedException(),
      const FormatException('invalid response'),
      StateError('application error'),
      const HandshakeException('untrusted certificate'),
    ]) {
      test('does not replay non-network ${cause.runtimeType}', () async {
        var attempts = 0;
        final client = ApiClient(
            dio: _buildMockDio((options) async => throw DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: cause)),
            loginFallbackDio: _buildMockDio((_) async {
              attempts++;
              return _jsonBody({});
            }),
            tokenStore: _MemoryTokenStore(),
            baseUrl: 'https://api.example.com/api');
        await expectLater(
            client.post('/auth/login', data: {}), throwsA(isA<DioException>()));
        expect(attempts, 0);
      });
    }

    test(
        'both networks down is bounded and next login recovers after reconnect',
        () async {
      var online = false;
      var primaryCalls = 0;
      var fallbackCalls = 0;
      final client = ApiClient(
          dio: _buildMockDio((options) async {
            primaryCalls++;
            if (online) return _jsonBody({'accessToken': 'restored'});
            throw DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: http.ClientException('offline'));
          }),
          loginFallbackDio: _buildMockDio((options) async {
            fallbackCalls++;
            throw DioException(
                requestOptions: options,
                type: DioExceptionType.unknown,
                error: const SocketException('offline'));
          }),
          tokenStore: _MemoryTokenStore(),
          baseUrl: 'https://api.example.com/api');
      await expectLater(
          client.post('/auth/login', data: {}),
          throwsA(isA<DioException>().having(
              (e) => e.type, 'type', DioExceptionType.connectionError)));
      expect(primaryCalls, 1);
      expect(fallbackCalls, 1);
      online = true;
      expect((await client.post('/auth/login', data: {})).data['accessToken'],
          'restored');
      expect(primaryCalls, 2);
      expect(fallbackCalls, 1);
    });

    test('retries a native timeout once with the same login and HTTPS URL',
        () async {
      var attempts = 0;
      final fallback = _buildMockDio((options) async {
        attempts++;
        expect(
            options.uri.toString(), 'https://api.example.com/api/auth/login');
        expect(options.data, {'phone': '+77001000002', 'password': 'test'});
        return _jsonBody({'accessToken': 'access', 'refreshToken': 'refresh'});
      });
      final primary = _buildMockDio((options) async {
        expect(options.connectTimeout, const Duration(seconds: 8));
        throw DioException.receiveTimeout(
            timeout: const Duration(seconds: 8), requestOptions: options);
      });
      final client = ApiClient(
          dio: primary,
          loginFallbackDio: fallback,
          tokenStore: _MemoryTokenStore(),
          baseUrl: 'https://api.example.com/api');
      final response = await client.post('/auth/login',
          data: {'phone': '+77001000002', 'password': 'test'});
      expect(response.data['accessToken'], 'access');
      expect(attempts, 1);
    });

    test('iOS registration uses one TLS connection and never replays a failure',
        () async {
      var registrationCalls = 0;
      final client = ApiClient(
        dio: _buildMockDio(
            (_) async => fail('Registration must not use URLSession')),
        loginFallbackDio: _buildMockDio((options) async {
          registrationCalls++;
          expect(options.uri.toString(),
              'https://api.example.com/api/auth/register');
          throw DioException.receiveTimeout(
              timeout: const Duration(seconds: 15), requestOptions: options);
        }),
        tokenStore: _MemoryTokenStore(),
        baseUrl: 'https://api.example.com/api',
      );
      await expectLater(client.post('/auth/register', data: {}),
          throwsA(isA<DioException>()));
      expect(registrationCalls, 1);
    });

    for (final scenario in ['password', 'certificate', 'cancel', 'payment']) {
      test('does not retry $scenario', () async {
        var attempts = 0;
        final fallback = _buildMockDio((_) async {
          attempts++;
          return _jsonBody({});
        });
        final primary = _buildMockDio((options) async {
          if (scenario == 'password') return _jsonBody({}, statusCode: 401);
          throw DioException(
              requestOptions: options,
              type: scenario == 'certificate'
                  ? DioExceptionType.badCertificate
                  : scenario == 'cancel'
                      ? DioExceptionType.cancel
                      : DioExceptionType.receiveTimeout);
        });
        final client = ApiClient(
            dio: primary,
            loginFallbackDio: fallback,
            tokenStore: _MemoryTokenStore(),
            baseUrl: 'https://api.example.com/api');
        await expectLater(
            client.post(
                scenario == 'payment' ? '/payments/create' : '/auth/login',
                data: {}),
            throwsA(isA<DioException>()));
        expect(attempts, 0);
      });
    }
  });

  group('ApiClient refresh flow', () {
    for (final scenario in ['timeout', 'server', 'certificate', 'cancel']) {
      test(
          'keeps refresh credentials after $scenario and recovers on next attempt',
          () async {
        final store = _MemoryTokenStore()
          ..values[AppConstants.accessTokenKey] = 'stale-access'
          ..values[AppConstants.refreshTokenKey] = 'saved-refresh';
        var online = false;
        var refreshes = 0;
        final client = ApiClient(
            dio: _buildMockDio((options) async =>
                options.headers['Authorization'] == 'Bearer new-access'
                    ? _jsonBody({'id': 'account'})
                    : _jsonBody({}, statusCode: 401)),
            refreshDio: _buildMockDio((options) async {
              refreshes++;
              expect(options.data['refreshToken'], 'saved-refresh');
              if (online) {
                return _jsonBody({
                  'accessToken': 'new-access',
                  'refreshToken': 'new-refresh'
                });
              }
              if (scenario == 'server') return _jsonBody({}, statusCode: 503);
              throw DioException(
                  requestOptions: options,
                  type: scenario == 'certificate'
                      ? DioExceptionType.badCertificate
                      : scenario == 'cancel'
                          ? DioExceptionType.cancel
                          : DioExceptionType.receiveTimeout);
            }),
            tokenStore: store,
            baseUrl: 'https://api.example.com/api');
        await expectLater(
            client.get('/me'),
            throwsA(isA<DioException>().having((e) => e.error, 'cause',
                isNot(isA<AuthSessionExpiredException>()))));
        expect(store.values[AppConstants.accessTokenKey], 'stale-access');
        expect(store.values[AppConstants.refreshTokenKey], 'saved-refresh');
        expect(refreshes, 1);
        online = true;
        expect((await client.get('/me')).data['id'], 'account');
        expect(refreshes, 2);
        expect(store.values[AppConstants.refreshTokenKey], 'new-refresh');
      });
    }

    test('rotation retry proof survives a new client after a lost response', () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'old-refresh';
      String? nonce;
      var calls = 0;
      Dio transport() => _buildMockDio((options) async =>
          options.headers['Authorization'] == 'Bearer new-access'
              ? _jsonBody({'id': 'account'})
              : _jsonBody({}, statusCode: 401));
      final refresh = _buildMockDio((options) async {
        calls++;
        final incoming = options.data['retryToken'] as String;
        expect(incoming, matches(RegExp(r'^[0-9a-f]{64}
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
      var sends = 0;
      FormData? first;
      final api = _buildMockDio((options) async {
        sends++;
        final body = options.data as FormData;
        expect(body.fields.single.value, 'camera-secret');
        expect(body.files.single.value.length, 12000);
        if (sends == 1) {
          first = body;
          return _jsonBody({'message': 'Unauthorized'}, statusCode: 401);
        }
        expect(identical(first, body), isFalse);
        expect(options.headers['Authorization'], 'Bearer new-access');
        return _jsonBody({'status': 'PROCESSING'});
      });
      final refresh = _buildMockDio((_) async => _jsonBody(
          {'accessToken': 'new-access', 'refreshToken': 'new-refresh'}));
      final client = ApiClient(
          dio: api,
          refreshDio: refresh,
          tokenStore: store,
          baseUrl: 'https://api.example.com/api');
      final response = await client.post('/auth/identity/enroll/session/video',
          data: FormData.fromMap({
            'challengeToken': 'camera-secret',
            'video': MultipartFile.fromBytes(Uint8List(12000),
                filename: 'camera.mp4')
          }));
      expect(response.data['status'], 'PROCESSING');
      expect(sends, 2);
    });

    test('wrong current password preserves the authenticated session',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'valid-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
      var refreshCalls = 0;
      final apiDio = _buildMockDio((options) async {
        expect(options.headers['Authorization'], 'Bearer valid-access');
        if (options.path == '/auth/change-password') {
          return _jsonBody({'message': 'Неверный текущий пароль'},
              statusCode: 401);
        }
        return _jsonBody({'id': 'user'});
      });
      final refresh = _buildMockDio((_) async {
        refreshCalls++;
        return _jsonBody({}, statusCode: 401);
      });
      final client = ApiClient(
          dio: apiDio,
          refreshDio: refresh,
          tokenStore: store,
          baseUrl: 'https://api.example.com/api');
      await expectLater(client.post('/auth/change-password', data: {}),
          throwsA(isA<DioException>()));
      expect(refreshCalls, 0);
      expect(store.values[AppConstants.accessTokenKey], 'valid-access');
      expect((await client.get('/me')).data['id'], 'user');
    });

    test('reuses one refresh request for concurrent unauthorized calls',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
      var refreshCalls = 0;

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/me') {
          final authHeader = options.headers['Authorization']?.toString();
          if (authHeader == 'Bearer fresh-access') {
            return _jsonBody(<String, dynamic>{'id': 'user-1'});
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

      final client = ApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      final responses = await Future.wait<dynamic>([
        client.get('/me'),
        client.get('/me'),
      ]);

      expect(refreshCalls, 1);
      expect(responses, hasLength(2));
      expect(responses.first.data, <String, dynamic>{'id': 'user-1'});
      expect(store.values[AppConstants.accessTokenKey], 'fresh-access');
      expect(store.values[AppConstants.refreshTokenKey], 'fresh-refresh');
    });

    test('clears tokens and throws managed auth error when refresh fails',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'expired-refresh';

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/me') {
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

      final client = ApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<DioException>().having(
            (error) => error.error,
            'error',
            isA<AuthSessionExpiredException>(),
          ),
        ),
      );
      expect(store.values[AppConstants.accessTokenKey], isNull);
      expect(store.values[AppConstants.refreshTokenKey], isNull);
    });

    test('does not try to refresh the refresh endpoint itself', () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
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

      final client = ApiClient(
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

  group('ApiClient base URL resolution', () {
    test('prefers compile-time production URL over stored override', () {
      final resolved = ApiClient.resolveInitialBaseUrlForTesting(
        storedBaseUrl: 'https://stale-dev.example.com/api',
        buildTimeBaseUrl:
            'https://intercity-backend-4pfoxrpnkq-uc.a.run.app/api',
      );

      expect(
        resolved,
        'https://intercity-backend-4pfoxrpnkq-uc.a.run.app/api',
      );
    });

    test('uses stored override only when compile-time URL is placeholder', () {
      final resolved = ApiClient.resolveInitialBaseUrlForTesting(
        storedBaseUrl: 'https://staging.example.com/api',
        buildTimeBaseUrl: IntercityApiConfig.safePlaceholderBaseUrl,
      );

      expect(resolved, 'https://staging.example.com/api');
    });
  });
}

class _MemoryTokenStore implements ApiTokenStore {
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
)));
        if (calls == 1) {
          nonce = incoming;
          throw DioException(requestOptions: options,
              type: DioExceptionType.receiveTimeout);
        }
        expect(incoming, nonce);
        return _jsonBody({'accessToken':'new-access','refreshToken':'new-refresh'});
      });
      ApiClient client() => ApiClient(dio: transport(), refreshDio: refresh,
          tokenStore: store, baseUrl:'https://api.example.com/api');
      await expectLater(client().get('/me'), throwsA(isA<DioException>()));
      expect((await client().get('/me')).data['id'], 'account');
      expect(calls, 2);
      expect(store.values[AppConstants.refreshTokenKey], 'new-refresh');
    });

    test('an invalid refresh response and forbidden gateway preserve the session',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'old-refresh';
      var calls=0;
      final client = ApiClient(
          dio: _buildMockDio((options) async =>
              options.headers['Authorization'] == 'Bearer fresh'
                  ? _jsonBody({'id':'account'})
                  : _jsonBody({},statusCode:401)),
          refreshDio: _buildMockDio((options) async {
            calls++;
            if(calls==1) return _jsonBody({},statusCode:403);
            if(calls==2) return _jsonBody({'unexpected':'response'});
            return _jsonBody({'accessToken':'fresh','refreshToken':'rotated'});
          }),
          tokenStore:store, baseUrl:'https://api.example.com/api');
      for(var i=0;i<2;i++) {
        await expectLater(client.get('/me'), throwsA(isA<DioException>()
            .having((e)=>e.error,'cause',isNot(isA<AuthSessionExpiredException>()))));
        expect(store.values[AppConstants.refreshTokenKey], 'old-refresh');
      }
      expect((await client.get('/me')).data['id'], 'account');
    });

    test('manual logout during rotation cannot resurrect saved tokens', () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'old-refresh';
      final started=Completer<void>();
      final respond=Completer<void>();
      String? retryToken;
      final refresh = _buildMockDio((options) async {
        if(options.path=='/auth/logout') {
          expect(options.data['refreshToken'],'old-refresh');
          expect(options.data['retryToken'],retryToken);
          return _jsonBody({'success':true});
        }
        retryToken=options.data['retryToken'] as String;
        started.complete();
        await respond.future;
        return _jsonBody({'accessToken':'stale-successor','refreshToken':'rotated'});
      });
      final client=ApiClient(dio:_buildMockDio((_) async=>_jsonBody({},statusCode:401)),
          refreshDio:refresh, tokenStore:store, baseUrl:'https://api.example.com/api');
      final request=expectLater(client.get('/me'),throwsA(isA<DioException>()));
      await started.future;
      await client.logout();
      respond.complete();
      await request;
      expect(await client.getAccessToken(),isNull);
      expect(store.values[AppConstants.refreshTokenKey],isNull);
    });

    test('identity video multipart is rebuilt after access token refresh',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
      var sends = 0;
      FormData? first;
      final api = _buildMockDio((options) async {
        sends++;
        final body = options.data as FormData;
        expect(body.fields.single.value, 'camera-secret');
        expect(body.files.single.value.length, 12000);
        if (sends == 1) {
          first = body;
          return _jsonBody({'message': 'Unauthorized'}, statusCode: 401);
        }
        expect(identical(first, body), isFalse);
        expect(options.headers['Authorization'], 'Bearer new-access');
        return _jsonBody({'status': 'PROCESSING'});
      });
      final refresh = _buildMockDio((_) async => _jsonBody(
          {'accessToken': 'new-access', 'refreshToken': 'new-refresh'}));
      final client = ApiClient(
          dio: api,
          refreshDio: refresh,
          tokenStore: store,
          baseUrl: 'https://api.example.com/api');
      final response = await client.post('/auth/identity/enroll/session/video',
          data: FormData.fromMap({
            'challengeToken': 'camera-secret',
            'video': MultipartFile.fromBytes(Uint8List(12000),
                filename: 'camera.mp4')
          }));
      expect(response.data['status'], 'PROCESSING');
      expect(sends, 2);
    });

    test('wrong current password preserves the authenticated session',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'valid-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
      var refreshCalls = 0;
      final apiDio = _buildMockDio((options) async {
        expect(options.headers['Authorization'], 'Bearer valid-access');
        if (options.path == '/auth/change-password') {
          return _jsonBody({'message': 'Неверный текущий пароль'},
              statusCode: 401);
        }
        return _jsonBody({'id': 'user'});
      });
      final refresh = _buildMockDio((_) async {
        refreshCalls++;
        return _jsonBody({}, statusCode: 401);
      });
      final client = ApiClient(
          dio: apiDio,
          refreshDio: refresh,
          tokenStore: store,
          baseUrl: 'https://api.example.com/api');
      await expectLater(client.post('/auth/change-password', data: {}),
          throwsA(isA<DioException>()));
      expect(refreshCalls, 0);
      expect(store.values[AppConstants.accessTokenKey], 'valid-access');
      expect((await client.get('/me')).data['id'], 'user');
    });

    test('reuses one refresh request for concurrent unauthorized calls',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
      var refreshCalls = 0;

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/me') {
          final authHeader = options.headers['Authorization']?.toString();
          if (authHeader == 'Bearer fresh-access') {
            return _jsonBody(<String, dynamic>{'id': 'user-1'});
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

      final client = ApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      final responses = await Future.wait<dynamic>([
        client.get('/me'),
        client.get('/me'),
      ]);

      expect(refreshCalls, 1);
      expect(responses, hasLength(2));
      expect(responses.first.data, <String, dynamic>{'id': 'user-1'});
      expect(store.values[AppConstants.accessTokenKey], 'fresh-access');
      expect(store.values[AppConstants.refreshTokenKey], 'fresh-refresh');
    });

    test('clears tokens and throws managed auth error when refresh fails',
        () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'expired-refresh';

      final apiDio = _buildMockDio((options) async {
        if (options.path == '/me') {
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

      final client = ApiClient(
        dio: apiDio,
        refreshDio: refreshDio,
        tokenStore: store,
        baseUrl: 'https://api.intercity.invalid/api',
      );

      await expectLater(
        client.get('/me'),
        throwsA(
          isA<DioException>().having(
            (error) => error.error,
            'error',
            isA<AuthSessionExpiredException>(),
          ),
        ),
      );
      expect(store.values[AppConstants.accessTokenKey], isNull);
      expect(store.values[AppConstants.refreshTokenKey], isNull);
    });

    test('does not try to refresh the refresh endpoint itself', () async {
      final store = _MemoryTokenStore()
        ..values[AppConstants.accessTokenKey] = 'stale-access'
        ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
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

      final client = ApiClient(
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

  group('ApiClient base URL resolution', () {
    test('prefers compile-time production URL over stored override', () {
      final resolved = ApiClient.resolveInitialBaseUrlForTesting(
        storedBaseUrl: 'https://stale-dev.example.com/api',
        buildTimeBaseUrl:
            'https://intercity-backend-4pfoxrpnkq-uc.a.run.app/api',
      );

      expect(
        resolved,
        'https://intercity-backend-4pfoxrpnkq-uc.a.run.app/api',
      );
    });

    test('uses stored override only when compile-time URL is placeholder', () {
      final resolved = ApiClient.resolveInitialBaseUrlForTesting(
        storedBaseUrl: 'https://staging.example.com/api',
        buildTimeBaseUrl: IntercityApiConfig.safePlaceholderBaseUrl,
      );

      expect(resolved, 'https://staging.example.com/api');
    });
  });
}

class _MemoryTokenStore implements ApiTokenStore {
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
