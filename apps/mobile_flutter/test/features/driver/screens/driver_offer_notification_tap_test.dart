import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';

class _DriverApi extends ApiClient {
  List<Map<String, dynamic>> nearby = [offer('tap-a')];
  Completer<List<Map<String, dynamic>>>? holdNext;
  bool failNext = false;

  static Map<String, dynamic> offer(String id, {int seconds = 90}) => {
    'id': id,
    'sourceType': 'INTERCITY_REQUEST',
    'requestType': 'INTERCITY',
    'status': 'OPEN',
    'currency': 'KZT',
    'price': 4000,
    'fromAddress': 'Точка посадки $id',
    'toAddress': 'Точка назначения $id',
    'offerExpiresInSec': seconds,
  };

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final requestOptions = RequestOptions(path: path);
    dynamic data = <String, dynamic>{};
    if (path == '/driver/profile') {
      data = {
        'id': 'notification-test-driver',
        'status': 'APPROVED',
        'acceptIntercity': true,
        'online': {'isOnline': true},
      };
    }
    if ([
      '/orders/my',
      '/driver/intercity/active',
      '/driver/intercity/matching',
      '/ridesharing/trips/my',
      '/driver/orders/auction',
    ].contains(path)) {
      data = [];
    }
    if (path == '/driver/orders/nearby') {
      final hold = holdNext;
      holdNext = null;
      if (failNext) {
        failNext = false;
        throw DioException(
          requestOptions: requestOptions,
          type: DioExceptionType.connectionError,
        );
      }
      data = hold == null ? nearby : await hold.future;
    }
    return Response(requestOptions: requestOptions, data: data);
  }
}

Future<void> _render(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 350));
  await tester.pump();
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  testWidgets(
    'explicit taps reopen only live eligible offers after automatic popup',
    (tester) async {
      tester.view.physicalSize = const Size(600, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = _DriverApi();
      final taps = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(taps.close);
      void tap(String id) => taps.add({'type': 'driver_offer', 'orderId': id});
      final dialog = find.byType(Dialog);
      Future<void> dismiss() async {
        Navigator.of(tester.element(dialog)).pop();
        await _render(tester);
        expect(dialog, findsNothing);
      }

      await tester.pumpWidget(
        MaterialApp(
          home: DriverHomePage(
            routeStage: 'active',
            apiClient: api,
            offerNotificationTaps: taps.stream,
            realtimeConnector: (_) async => null,
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 6));
      await _render(tester);
      expect(dialog, findsOneWidget);
      await dismiss();

      await tester.pump(const Duration(seconds: 6));
      await _render(tester);
      expect(
        dialog,
        findsNothing,
        reason: 'Automatic repeat remains suppressed',
      );

      tap('tap-a');
      await _render(tester);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(of: dialog, matching: find.textContaining('tap-a')),
        findsWidgets,
      );
      tap('tap-a');
      await _render(tester);
      expect(dialog, findsOneWidget);
      await dismiss();

      tap('not-this-order');
      await _render(tester);
      expect(dialog, findsNothing);

      final earlierRefresh = Completer<List<Map<String, dynamic>>>();
      api.holdNext = earlierRefresh;
      await tester.pump(const Duration(seconds: 6));
      await tester.pump();
      expect(api.holdNext, isNull, reason: 'A refresh is already in flight');
      tap('tap-a');
      await _render(tester);
      expect(dialog, findsNothing, reason: 'Do not open cached results');
      earlierRefresh.complete([_DriverApi.offer('tap-a')]);
      await _render(tester);
      expect(dialog, findsOneWidget);
      await dismiss();

      api.failNext = true;
      tap('tap-a');
      await _render(tester);
      expect(
        dialog,
        findsNothing,
        reason: 'Failed refresh cannot open a cache hit',
      );

      api.nearby = [_DriverApi.offer('tap-a', seconds: 0)];
      tap('tap-a');
      await _render(tester);
      expect(dialog, findsNothing, reason: 'Expired offers never reopen');

      api.nearby = [];
      tap('tap-a');
      await _render(tester);
      expect(
        dialog,
        findsNothing,
        reason: 'Cancelled or unavailable offers stay closed',
      );

      api.nearby = [_DriverApi.offer('tap-a')];
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tap('tap-a');
      await _render(tester);
      expect(dialog, findsNothing, reason: 'Never open behind the app');
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _render(tester);
      expect(dialog, findsOneWidget);
      await dismiss();

      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tap('tap-a');
      await _render(tester);
      api.nearby = [];
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await _render(tester);
      expect(
        dialog,
        findsNothing,
        reason: 'A cancelled offer stays closed after resume',
      );

      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    },
  );
}
