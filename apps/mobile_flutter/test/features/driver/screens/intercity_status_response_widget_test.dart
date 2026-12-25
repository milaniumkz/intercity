import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/services/sse_service.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';
import '../../../support/memory_tile_provider.dart';

enum _Reply { confirmed, lostCommitted, cancelled, wrongTrip, wrongDriver, failedReadback }

class _TripApi extends ApiClient {
  final _Reply reply;
  _TripApi(this.reply) : super(baseUrl: 'http://127.0.0.1:9/api');
  String state = 'DRIVER_ARRIVED';
  int writes = 0;
  int activeReads = 0;
  bool holdNextActiveRead = false;
  Completer<Response<dynamic>>? delayedActiveRead;
  Map<String, dynamic>? delayedSnapshot;
  bool holdAllActiveReads = false;
  final heldActiveReads = <Completer<Response<dynamic>>>[];
  bool staleActiveAfterCancellation = false;
  final paths = <String>[];

  Map<String, dynamic> get trip => {
        'id': 'intercity',
        'status': state,
        'sourceType': 'INTERCITY_REQUEST',
        'requestType': 'INTERCITY',
        'fromCity': 'A',
        'toCity': 'B',
        'price': 700,
        'currency': 'KZT',
        'paymentMethod': 'CASH',
      };

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    paths.add(path);
    dynamic data = <String, dynamic>{};
    if (path == '/driver/profile') {
      data = {
        'id': 'profile',
        'userId': 'driver-user',
        'status': 'ACTIVE',
        'acceptIntercity': true,
        'online': {'isOnline': true}
      };
    }
    if (path == '/wallet') data = {'money': 12500};
    if (['/orders/my', '/driver/orders/nearby', '/ridesharing/trips/my',
         '/driver/intercity/matching'].contains(path)) {
      data = [];
    }
    if (path == '/driver/intercity/active') {
      activeReads++;
      if (holdAllActiveReads) {
        final pending = Completer<Response<dynamic>>();
        heldActiveReads.add(pending);
        return pending.future;
      }
      if (holdNextActiveRead) {
        holdNextActiveRead = false;
        delayedSnapshot = trip;
        delayedActiveRead = Completer<Response<dynamic>>();
        return delayedActiveRead!.future;
      }
      if (writes > 0 && reply == _Reply.failedReadback) {
        throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.connectionError);
      }
      data = state == 'CANCELLED'
          ? (staleActiveAfterCancellation ? [{...trip, 'status': 'DRIVER_ARRIVED'}] : [])
          : [trip];
    }
    return Response(requestOptions: RequestOptions(path: path), data: data);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data, Options? options}) async {
    paths.add(path);
    // Every status request is captured; all other requests are local fixtures.
    if (path != '/intercity/requests/intercity/status') {
      return Response(requestOptions: RequestOptions(path: path), data: {});
    }
    writes++;
    expect(data['status'], 'IN_PROGRESS');
    if (reply == _Reply.lostCommitted || reply == _Reply.failedReadback) {
      if (reply == _Reply.lostCommitted) state = 'IN_PROGRESS';
      throw DioException(
          requestOptions: RequestOptions(path: path),
          type: DioExceptionType.receiveTimeout);
    }
    if (reply == _Reply.cancelled) state = 'CANCELLED';
    if (reply == _Reply.confirmed) state = 'IN_PROGRESS';
    return Response(
      requestOptions: RequestOptions(path: path),
      data: {
        'id': reply == _Reply.wrongTrip ? 'other-trip' : 'intercity',
        'selectedDriverId':
            reply == _Reply.wrongDriver ? 'other-driver' : 'driver-user',
        'status': reply == _Reply.cancelled ? 'CANCELLED' : 'IN_PROGRESS',
      },
    );
  }
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  Future<void> openTrip(WidgetTester tester, _TripApi api) async {
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api,
            offerNotificationTaps: const Stream.empty(),
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async => SseConnection(
                stream: const Stream.empty(), close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    final riders = find.text('Мои пассажиры (1)');
    expect(riders, findsOneWidget);
    await tester.tap(riders);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пассажир'));
    await tester.pump();
  }

  for (final reply in _Reply.values) {
    testWidgets('InterCity primary action honors server readback: $reply',
        (tester) async {
      final api = _TripApi(reply);
      await openTrip(tester, api);
      final action = find.byKey(const ValueKey('driver-primary-ride-action'));
      expect(action, findsOneWidget);
      expect(find.textContaining('Начать поездку'), findsOneWidget);
      final initialReads = api.activeReads;
      await tester.tap(action);
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(api.writes, 1);
      expect(api.paths, isNot(contains('/orders/intercity')));
      expect(api.paths, isNot(contains('/orders/intercity/status')));
      if (reply == _Reply.lostCommitted || reply == _Reply.confirmed) {
        expect(api.activeReads, greaterThan(initialReads));
        expect(api.state, 'IN_PROGRESS');
        expect(find.textContaining('Завершить поездку'), findsOneWidget);
      } else if (reply == _Reply.cancelled) {
        expect(api.state, 'CANCELLED');
        expect(find.textContaining('Завершить поездку'), findsNothing);
        expect(action, findsNothing);
      } else {
        expect(api.activeReads, greaterThan(initialReads));
        expect(api.state, 'DRIVER_ARRIVED');
        expect(find.textContaining('Начать поездку'), findsOneWidget);
        expect(find.textContaining('Завершить поездку'), findsNothing);
      }
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pump();
    });
  }
  testWidgets('old active-trip poll cannot overwrite confirmed transition',
      (tester) async {
    final api = _TripApi(_Reply.confirmed);
    await openTrip(tester, api);
    final action = find.byKey(const ValueKey('driver-primary-ride-action'));
    expect(find.textContaining('Начать поездку'), findsOneWidget);
    api.holdNextActiveRead = true;
    await tester.pump(const Duration(seconds: 3));
    await tester.pump();
    expect(api.delayedActiveRead, isNotNull);
    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.writes, 1);
    expect(api.state, 'IN_PROGRESS');
    expect(find.textContaining('Завершить поездку'), findsOneWidget);
    api.delayedActiveRead!.complete(Response(
        requestOptions: RequestOptions(path: '/driver/intercity/active'),
        data: [api.delayedSnapshot!]));
    await tester.pump();
    expect(find.textContaining('Завершить поездку'), findsOneWidget);
    expect(find.textContaining('Начать поездку'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('slow internet: first useful read applies while next poll waits; late lower state is ignored',
      (tester) async {
    final api = _TripApi(_Reply.confirmed);
    await openTrip(tester, api);
    expect(find.textContaining('Начать поездку'), findsOneWidget);
    api.holdAllActiveReads = true;
    final refresh = find.byTooltip('Обновить');
    expect(refresh, findsOneWidget);
    await tester.tap(refresh);
    await tester.pump();
    await tester.tap(refresh);
    await tester.pump();
    expect(api.heldActiveReads.length, 2);
    api.state = 'IN_PROGRESS';
    api.heldActiveReads.first.complete(Response(
        requestOptions: RequestOptions(path: '/driver/intercity/active'),
        data: [api.trip]));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.textContaining('Завершить поездку'), findsOneWidget);
    // A later-issued request may execute before another server-side transition,
    // so its older snapshot can still arrive after the useful read.
    for (final pending in api.heldActiveReads.skip(1)) {
      pending.complete(Response(
          requestOptions: RequestOptions(path: '/driver/intercity/active'),
          data: [{...api.trip, 'status': 'DRIVER_ARRIVED'}]));
    }
    api.holdAllActiveReads = false;
    await tester.pump();
    expect(find.textContaining('Завершить поездку'), findsOneWidget);
    expect(find.textContaining('Начать поездку'), findsNothing);
    expect(api.writes, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

  testWidgets('confirmed cancelled trip cannot reopen from a stale active-list response',
      (tester) async {
    final api = _TripApi(_Reply.cancelled);
    await openTrip(tester, api);
    final action = find.byKey(const ValueKey('driver-primary-ride-action'));
    api.staleActiveAfterCancellation = true;
    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 700));
    expect(api.writes, 1);
    expect(api.state, 'CANCELLED');
    expect(action, findsNothing);
    expect(find.textContaining('Начать поездку'), findsNothing);
    expect(find.textContaining('Завершить поездку'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });

}
