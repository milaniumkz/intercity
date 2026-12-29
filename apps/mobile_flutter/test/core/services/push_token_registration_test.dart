import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/api/auth_session_signals.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';
import 'package:intercity_mobile/core/services/push_token_registration.dart';

DioException denied([int status = 401]) {
  final request = RequestOptions(path: '/auth/push-token');
  return DioException(
      requestOptions: request,
      type: DioExceptionType.badResponse,
      response: Response(requestOptions: request, statusCode: status));
}

Future<void> settle() async {
  // Drain broadcast events and the async permission/send path.
  for (var i = 0; i < 5; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  test(
      'real ApiClient confirmed refresh retries pending push with fresh auth only',
      () async {
    final session = AuthSessionSignals();
    final store = _MemoryStore()
      ..values[AppConstants.accessTokenKey] = 'expired-access'
      ..values[AppConstants.refreshTokenKey] = 'valid-refresh';
    final pushAuth = <String>[];
    final outcomes = <bool>[];
    var backgroundRefreshes = 0, foregroundRefreshes = 0;
    final pushClient = ApiClient(
      dio: mockDio((request) async {
        expect(request.path, '/auth/push-token');
        expect(request.data,
            {'token': 'synthetic-device-token', 'platform': 'ANDROID'});
        pushAuth.add(request.headers['Authorization'].toString());
        return pushAuth.last == 'Bearer fresh-access'
            ? body({'ok': true})
            : body({}, status: 401);
      }),
      refreshDio: mockDio((_) async {
        backgroundRefreshes++;
        return body({}, status: 401);
      }),
      tokenStore: store,
      authSessionSignals: session,
      baseUrl: 'https://push-test.invalid/api',
    );
    final foreground = ApiClient(
      dio: mockDio((request) async =>
          request.headers['Authorization'] == 'Bearer fresh-access'
              ? body({'id': 'synthetic-user'})
              : body({}, status: 401)),
      refreshDio: mockDio((request) async {
        foregroundRefreshes++;
        expect(request.path, '/auth/refresh');
        expect(request.data, {'refreshToken': 'valid-refresh'});
        return body(
            {'accessToken': 'fresh-access', 'refreshToken': 'next-refresh'});
      }),
      tokenStore: store,
      authSessionSignals: session,
      baseUrl: 'https://push-test.invalid/api',
    );
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () async => true,
      send: (token, platform, generation) => pushClient.registerPushToken(
          token: token, platform: platform, generation: generation),
      onResult: (ok, _) => outcomes.add(ok),
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });

    expect(
        await coordinator.register(
            'synthetic-device-token', 'ANDROID', session.generation),
        isFalse);
    expect(pushAuth, ['Bearer expired-access']);
    // A duplicate startup/permission callback before confirmed refresh
    // cannot create another 401 or refresh request.
    expect(
        await coordinator.register(
            'synthetic-device-token', 'ANDROID', session.generation),
        isFalse);
    expect(pushAuth, ['Bearer expired-access']);
    expect(backgroundRefreshes, 0);
    expect(store.values[AppConstants.refreshTokenKey], 'valid-refresh');
    expect((await foreground.get('/me')).data, {'id': 'synthetic-user'});
    await settle();
    expect(pushAuth, ['Bearer expired-access', 'Bearer fresh-access']);
    expect(outcomes, [false, true]);
    expect(backgroundRefreshes, 0);
    expect(foregroundRefreshes, 1);
    expect(store.values[AppConstants.refreshTokenKey], 'next-refresh');
  });

  test(
      'failed foreground auth refresh does not retry push or reuse new account',
      () async {
    final session = AuthSessionSignals();
    final store = _MemoryStore()
      ..values[AppConstants.accessTokenKey] = 'old-access'
      ..values[AppConstants.refreshTokenKey] = 'old-refresh';
    var calls = 0;
    final api = ApiClient(
      dio: mockDio((request) async => body({}, status: 401)),
      refreshDio: mockDio((_) async => body({}, status: 401)),
      tokenStore: store,
      authSessionSignals: session,
      baseUrl: 'https://push-test.invalid/api',
    );
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () async => true,
      send: (_, __, ___) async {
        calls++;
        throw denied();
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });
    final old = session.generation;
    expect(await coordinator.register('old-device-token', 'IOS', old), false);
    await expectLater(api.get('/me'), throwsA(isA<DioException>()));
    expect(session.generation, isNot(old));
    await api.setTokens('new-account', 'new-refresh');
    session.confirmRefresh(session.generation);
    await settle();
    expect(calls, 1);
    expect(await coordinator.register('old-device-token', 'IOS', old), false);
    expect(calls, 1);
  });

  test(
      'refresh arriving before the 401 response is not lost; recovery is bounded',
      () async {
    final session = AuthSessionSignals();
    final response = Completer<void>();
    var calls = 0;
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () async => true,
      send: (_, __, ___) async {
        calls++;
        if (calls == 1) await response.future;
        throw denied();
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });
    final generation = session.generation;
    final first = coordinator.register('device', 'WEB', generation);
    await settle();
    expect(calls, 1);
    session.confirmRefresh(generation);
    await settle();
    expect(calls, 1);
    response.complete();
    expect(await first, false);
    await settle();
    expect(calls, 2);
    session.confirmRefresh(generation);
    await settle();
    expect(calls, 2);
  });

  test('parallel same-token sends coalesce and newer token is sent last',
      () async {
    final session = AuthSessionSignals();
    final gate = Completer<void>();
    final sent = <String>[];
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () async => true,
      send: (token, _, __) async {
        sent.add(token);
        if (token == 'one') await gate.future;
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });
    final first = coordinator.register('one', 'ANDROID', session.generation);
    final duplicate =
        coordinator.register('one', 'ANDROID', session.generation);
    final superseded =
        coordinator.register('two', 'ANDROID', session.generation);
    final last = coordinator.register('three', 'ANDROID', session.generation);
    expect(await superseded, false);
    await settle();
    expect(sent, ['one']);
    gate.complete();
    expect(await first, true);
    expect(await duplicate, true);
    expect(await last, true);
    expect(sent, ['one', 'three']);
  });

  test('permissions are checked again on recovery, without prompting',
      () async {
    final session = AuthSessionSignals();
    bool allowed = true;
    var sends = 0, checks = 0;
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () async {
        checks++;
        return allowed;
      },
      send: (_, __, ___) async {
        sends++;
        throw denied();
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });
    expect(
        await coordinator.register('device', 'IOS', session.generation), false);
    allowed = false;
    session.confirmRefresh(session.generation);
    await settle();
    expect(checks, 2);
    expect(sends, 1);
  });

  for (final status in [403, 429, 500]) {
    test('HTTP $status is not replayed on auth refresh', () async {
      final session = AuthSessionSignals();
      var sends = 0;
      final coordinator = PushTokenRegistration(
        session: session,
        canRegister: () async => true,
        send: (_, __, ___) async {
          sends++;
          throw denied(status);
        },
      );
      addTearDown(() async {
        await coordinator.dispose();
        await session.dispose();
      });
      expect(await coordinator.register('device', 'WEB', session.generation),
          false);
      session.confirmRefresh(session.generation);
      await settle();
      expect(sends, 1);
    });
  }

  test('ambiguous network timeout is not replayed by refresh', () async {
    final session = AuthSessionSignals();
    var sends = 0;
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () async => true,
      send: (_, __, ___) async {
        sends++;
        throw DioException(
          requestOptions: RequestOptions(path: '/auth/push-token'),
          type: DioExceptionType.receiveTimeout,
        );
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });
    expect(
        await coordinator.register('device', 'IOS', session.generation), false);
    session.confirmRefresh(session.generation);
    await settle();
    expect(sends, 1);
  });

  test('no auth token and a replaced session never send a registration',
      () async {
    final session = AuthSessionSignals();
    final store = _MemoryStore();
    var calls = 0;
    final api = ApiClient(
      dio: mockDio((_) async {
        calls++;
        return body({'ok': true});
      }),
      refreshDio: mockDio((_) async {
        calls++;
        return body({});
      }),
      tokenStore: store,
      authSessionSignals: session,
      baseUrl: 'https://push-test.invalid/api',
    );
    final generation = session.generation;
    await expectLater(
        api.registerPushToken(
            token: 'device', platform: 'WEB', generation: generation),
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.cancel)));
    await api.setTokens('new-account', 'new-refresh');
    await expectLater(
        api.registerPushToken(
            token: 'device', platform: 'WEB', generation: generation),
        throwsA(isA<DioException>()
            .having((e) => e.type, 'type', DioExceptionType.cancel)));
    expect(calls, 0);
    await session.dispose();
  });

  test('session replacement while permission check is in flight prevents send',
      () async {
    final session = AuthSessionSignals();
    final hold = Completer<bool>();
    var sends = 0;
    final coordinator = PushTokenRegistration(
      session: session,
      canRegister: () => hold.future,
      send: (_, __, ___) async {
        sends++;
      },
    );
    addTearDown(() async {
      await coordinator.dispose();
      await session.dispose();
    });
    final pending = coordinator.register('device', 'IOS', session.generation);
    await settle();
    final replacement = session.beginReplacement();
    session.finishReplacement(replacement);
    hold.complete(true);
    expect(await pending, false);
    expect(sends, 0);
  });
}

class _MemoryStore implements ApiTokenStore {
  final values = <String, String>{};
  @override
  Future<String?> read(String key) async => values[key];
  @override
  Future<void> write(String key, String value) async {
    values[key] = value;
  }

  @override
  Future<void> delete(String key) async {
    values.remove(key);
  }
}

Dio mockDio(Future<ResponseBody> Function(RequestOptions) callback) =>
    Dio()..httpClientAdapter = _MockAdapter(callback);

ResponseBody body(Object value, {int status = 200}) =>
    ResponseBody.fromString(jsonEncode(value), status, headers: {
      Headers.contentTypeHeader: [Headers.jsonContentType]
    });

class _MockAdapter implements HttpClientAdapter {
  _MockAdapter(this.callback);
  final Future<ResponseBody> Function(RequestOptions) callback;
  @override
  void close({bool force = false}) {}
  @override
  Future<ResponseBody> fetch(RequestOptions options,
          Stream<Uint8List>? requestStream, Future<void>? cancelFuture) =>
      callback(options);
}
