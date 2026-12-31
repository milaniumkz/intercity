import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/api/auth_session_signals.dart';
import 'package:intercity_mobile/core/services/sse_service.dart';
import 'package:intercity_mobile/features/passenger/screens/order_searching_page.dart';
import 'package:intercity_mobile/features/passenger/screens/intercity_request_page.dart';
import 'package:intercity_mobile/main.dart';

class _Tokens implements ApiTokenStore {
  @override
  Future<String?> read(String key) async => null;
  @override
  Future<void> write(String key, String value) async {}
  @override
  Future<void> delete(String key) async {}
}

class _Api extends ApiClient {
  _Api({this.active, this.detailStatus = 404, this.activeWait, this.detailWait})
      : super(
          dio: Dio(),
          refreshDio: Dio(),
          tokenStore: _Tokens(),
          authSessionSignals: AuthSessionSignals(),
          baseUrl: 'https://test.invalid/api',
        );
  dynamic active;
  int detailStatus;
  Completer<dynamic>? activeWait;
  Completer<void>? detailWait;
  int activeChecks = 0;
  int cityReads = 0;
  int intercityReads = 0;
  int postCalls = 0;

  Response<dynamic> _response(String path, dynamic data) =>
      Response(requestOptions: RequestOptions(path: path), data: data);

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/orders/stale') {
      cityReads++;
      if (detailWait != null) await detailWait!.future;
      if (detailStatus != 200) {
        final req = RequestOptions(path: path);
        throw DioException(
            requestOptions: req,
            response: Response(requestOptions: req, statusCode: detailStatus),
            type: DioExceptionType.badResponse);
      }
      return _response(path, {
        'id': 'stale',
        'status': 'SEARCHING_DRIVER',
        'price': 1500,
        'offers': [],
      });
    }
    if (path == '/orders/active') {
      activeChecks++;
      return _response(
          path, activeWait != null ? await activeWait!.future : active);
    }
    if (path == '/intercity/requests/stale') {
      intercityReads++;
      return _response(path, {
        'id': 'stale',
        'status': 'OPEN',
        'requestType': 'INTERCITY',
        'offers': [],
      });
    }
    return _response(path, <dynamic>[]);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data, Options? options}) async {
    postCalls++;
    throw StateError('No writes permitted during recovery');
  }
}

const matching = {'id': 'stale', 'type': 'INTERCITY', 'status': 'OPEN'};

GoRouter _fakeRouter(_Api api,
        {String entry = '/order/searching/stale',
        OrderRealtimeConnector? connect}) =>
    GoRouter(initialLocation: entry, routes: [
      GoRoute(
          path: '/order/searching/:id',
          builder: (_, state) => OrderSearchingPage(
                key: ValueKey(state.uri.toString()),
                orderId: state.pathParameters['id']!,
                apiClient: api,
                pollingInterval: const Duration(seconds: 1),
                enableLiveMap: false,
                realtimeConnector: connect ??
                    (String _, {Map<String, dynamic>? queryParameters}) async =>
                        null,
              )),
      GoRoute(
          path: '/market/request/:id',
          builder: (_, state) => const Scaffold(body: Text('Intercity trip'))),
      GoRoute(
          path: '/order/auction',
          builder: (_, __) => const Scaffold(body: Text('Orders'))),
    ]);

Future<void> mount(WidgetTester tester, GoRouter router) async {
  tester.view.physicalSize = const Size(600, 1000);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(router.dispose);
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
}

String path(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.toString();

void main() {
  testWidgets('actual app URL with stale city ID reaches intercity page',
      (tester) async {
    final api = _Api(active: matching);
    final router = createRouter(
      initialLocation: '/order/searching/stale',
      disableAuthRedirect: true,
      orderApiClient: api,
      orderRealtimeConnector:
          (String _, {Map<String, dynamic>? queryParameters}) async => null,
    );
    await mount(tester, router);
    await tester.pump(const Duration(seconds: 10));
    expect(path(router), '/market/request/stale');
    expect(find.byType(IntercityRequestPage), findsOneWidget);
    expect(api.cityReads, 1);
    expect(api.activeChecks, 1);
    expect(api.intercityReads, greaterThan(0));
    expect(api.postCalls, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final item in <String, dynamic>{
    'other active trip': {
      'id': 'another',
      'type': 'INTERCITY',
      'status': 'OPEN'
    },
    'same ID city': {
      'id': 'stale',
      'type': 'CITY',
      'status': 'SEARCHING_DRIVER'
    },
    'different account/no active trip': null,
    'unknown type': {'id': 'stale', 'type': 'UNKNOWN'},
    'cancelled': {'id': 'stale', 'type': 'INTERCITY', 'status': 'CANCELLED'},
  }.entries) {
    testWidgets('404 stops polling and disallows ${item.key}', (tester) async {
      final api = _Api(active: item.value);
      final router = _fakeRouter(api);
      await mount(tester, router);
      expect(find.text('Поездка недоступна'), findsOneWidget);
      await tester.pump(const Duration(seconds: 21));
      expect(api.cityReads, 1);
      expect(api.activeChecks, 1);
      expect(path(router), '/order/searching/stale');
      expect(api.postCalls, 0);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('manual retry performs only one new check, then back works',
      (tester) async {
    final api = _Api(active: null);
    final router = _fakeRouter(api);
    await mount(tester, router);
    await tester.tap(find.text('Повторить проверку'));
    await tester.pump();
    expect(api.cityReads, 2);
    expect(api.activeChecks, 2);
    await tester.pump(const Duration(seconds: 12));
    expect(api.cityReads, 2);
    await tester.tap(find.text('К заказам'));
    await tester.pumpAndSettle();
    expect(path(router), '/order/auction');
    expect(api.postCalls, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('logout or account switch while checking never redirects',
      (tester) async {
    final wait = Completer<dynamic>();
    final api = _Api(activeWait: wait);
    final router = _fakeRouter(api);
    await mount(tester, router);
    expect(api.activeChecks, 1);
    final gen = api.sessionSignals.beginReplacement();
    api.sessionSignals.finishReplacement(gen);
    wait.complete(matching);
    await tester.pump();
    await tester.pump(const Duration(seconds: 8));
    expect(path(router), '/order/searching/stale');
    expect(find.text('Поездка недоступна'), findsOneWidget);
    expect(api.cityReads, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('late live stream cannot re-enable 404 polling', (tester) async {
    final detail = Completer<void>();
    final api = _Api(active: null, detailWait: detail);
    final connection = Completer<SseConnection?>();
    var connectionAttempts = 0;
    final router = _fakeRouter(api,
        connect: (String _, {Map<String, dynamic>? queryParameters}) {
      connectionAttempts++;
      return connection.future;
    });
    await mount(tester, router);
    expect(connectionAttempts, 1);
    detail.complete();
    await tester.pump();
    expect(find.text('Поездка недоступна'), findsOneWidget);
    var closed = 0;
    final stream = StreamController<Map<String, dynamic>>.broadcast();
    connection.complete(SseConnection(
      stream: stream.stream,
      close: () async {
        closed++;
      },
    ));
    await tester.pump();
    expect(closed, 1);
    await stream.close();
    await tester.pump(const Duration(seconds: 12));
    expect(api.cityReads, 1);
    expect(api.activeChecks, 1);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('network/server error is not treated as missing city order',
      (tester) async {
    final api = _Api(active: matching, detailStatus: 500);
    final router = _fakeRouter(api);
    await mount(tester, router);
    await tester.pump(const Duration(seconds: 3));
    expect(api.cityReads, greaterThan(1));
    expect(api.activeChecks, 0);
    expect(path(router), '/order/searching/stale');
    await tester.pumpWidget(const SizedBox());
  });
}
