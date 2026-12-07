import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/services/auth_return.dart';
import 'package:intercity_mobile/features/auth/screens/linked_accounts_page.dart';
import 'package:intercity_mobile/features/auth/screens/provider_sign_in.dart';

class _ProviderApi extends ApiClient {
  int verifies = 0;
  String url = 'https://accounts.google.com/o/oauth2/v2/auth?state=fixture';
  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options}) async {
    if (path.endsWith('/start')) {
      return Response(requestOptions: RequestOptions(path: path), data: {
        'url': url,
        'nonce': 'fixture-nonce',
        'ticket': 'fixture-ticket',
        'expiresAt': '2030-01-01T00:00:00Z'
      });
    }
    verifies++;
    expect((data as Map)['ticket'], 'fixture-ticket');
    expect(data['nonce'], 'fixture-nonce');
    if (verifies == 1) {
      throw DioException.connectionError(
          requestOptions: RequestOptions(path: path),
          reason: 'offline fixture');
    }
    return Response(
        requestOptions: RequestOptions(path: path),
        data: verifies == 2 ? {'pending': true} : {'grant': 'fixture-grant'});
  }
}

class _LinksApi extends ApiClient {
  bool ready = false;
  bool linked = true;
  int unlinks = 0;
  @override
  Future<Response<dynamic>> get(String path,
          {Map<String, dynamic>? queryParameters, Options? options}) async =>
      Response(requestOptions: RequestOptions(path: path), data: {
        'providers': linked ? ['GOOGLE'] : [],
        'available': {'GOOGLE': ready, 'APPLE': ready}
      });
  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options}) async {
    expect(path, '/auth/recovery/link/unlink');
    unlinks++;
    if ((data as Map)['password'] != 'CorrectFixturePass22!') {
      throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.badResponse,
          response: Response(
              requestOptions: RequestOptions(path: path),
              statusCode: 400,
              data: {'message': 'Неверный текущий пароль'}));
    }
    linked = false;
    return Response(
        requestOptions: RequestOptions(path: path), data: {'unlinked': true});
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AuthReturn.channel, null);
  });
  test('iPhone uses its system authentication session and returns to the app',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var opened = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AuthReturn.channel, (call) async {
      expect(call.method, 'open');
      expect(Uri.parse(call.arguments['url'] as String).host,
          'accounts.google.com');
      opened++;
      return true;
    });
    final result = await providerSignIn(_ProviderApi(), 'GOOGLE',
        active: () => true, wait: (_) async {});
    expect(result['grant'], 'fixture-grant');
    expect(opened, 1);
    expect(providerSignInError(PlatformException(code: 'CANCELLED')),
        'Подтверждение отменено.');
  });
  testWidgets('cold and warm app returns accept navigation hints only',
      (tester) async {
    final destinations = <String>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(AuthReturn.channel, (call) async {
      expect(call.method, 'getInitialReturn');
      return 'recover';
    });
    final bridge = AuthReturn();
    await bridge.start(destinations.add);
    expect(destinations, ['recover']);
    void nativeReturn(String value) {
      // ignore: deprecated_member_use
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
          'intercity/auth_session',
          const StandardMethodCodec()
              .encodeMethodCall(MethodCall('onReturn', value)),
          (_) {});
    }

    nativeReturn('https://foreign.example/?grant=forged');
    await tester.pump();
    expect(destinations, ['recover']);
    nativeReturn('link');
    await tester.pump();
    expect(destinations, ['recover', 'link']);
    bridge.dispose();
  });
  test(
      'provider verification survives temporary loss of connection without opening another consent flow',
      () async {
    final api = _ProviderApi();
    var opened = 0;
    final result = await providerSignIn(api, 'GOOGLE',
        active: () => true,
        openProvider: (uri) async {
          opened++;
          expect(uri.host, 'accounts.google.com');
          return true;
        },
        wait: (_) async {});
    expect(result['grant'], 'fixture-grant');
    expect(opened, 1);
    expect(api.verifies, 3);
  });
  test('foreign provider URLs are rejected before browser navigation',
      () async {
    final api = _ProviderApi()
      ..url = 'https://accounts.google.com.evil.invalid/auth';
    var opened = 0;
    await expectLater(
        providerSignIn(api, 'GOOGLE',
            active: () => true,
            openProvider: (_) async {
              opened++;
              return true;
            },
            wait: (_) async {}),
        throwsStateError);
    expect(opened, 0);
    expect(api.verifies, 0);
  });
  test('leaving the screen stops polling', () async {
    final api = _ProviderApi();
    var active = true;
    await expectLater(
        providerSignIn(api, 'GOOGLE',
            active: () => active,
            openProvider: (_) async => true,
            wait: (_) async {
              active = false;
            }),
        throwsStateError);
    expect(api.verifies, 0);
  });
  testWidgets(
      'unconfigured providers stay disabled without presenting a broken sign-in',
      (tester) async {
    final api = _LinksApi()..linked = false;
    await tester
        .pumpWidget(MaterialApp(home: LinkedAccountsPage(apiClient: api)));
    await tester.pumpAndSettle();
    expect(find.text('Подключение готовится'), findsNWidgets(2));
    for (final button in tester.widgetList<TextButton>(
        find.widgetWithText(TextButton, 'Подключить'))) {
      expect(button.onPressed, isNull);
    }
  });
  testWidgets(
      'unlink requires correct InterCity password and reloads provider status',
      (tester) async {
    final api = _LinksApi()..ready = true;
    await tester
        .pumpWidget(MaterialApp(home: LinkedAccountsPage(apiClient: api)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отключить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'wrong');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(find.text('Неверный текущий пароль.'), findsOneWidget);
    expect(api.linked, isTrue);
    await tester.tap(find.text('Отключить'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), 'CorrectFixturePass22!');
    await tester.tap(find.text('Продолжить'));
    await tester.pumpAndSettle();
    expect(api.linked, isFalse);
    expect(api.unlinks, 2);
    expect(find.text('Отключить'), findsNothing);
  });
}
