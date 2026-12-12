import 'dart:async';
import 'package:intercity_mobile/core/services/sse_service.dart';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';
import '../../../support/memory_tile_provider.dart';

class _HomeApi extends ApiClient {
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    dynamic data = <String, dynamic>{};
    if (path == '/driver/profile') {
      data = {
        'id': 'driver',
        'status': 'ACTIVE',
        'acceptIntercity': false,
        'online': {'isOnline': true},
        'todayCompletedOrders': 8,
        'performance': {
          'activity': {'score': 88, 'level': 'green'},
          'rating': {'average': 5, 'count': 10},
          'priority': {'total': 28}
        },
      };
    }
    if (path == '/wallet') data = {'money': 12500};
    if (path == '/orders/my' ||
        path == '/driver/intercity/active' ||
        path == '/driver/orders/nearby') {
      data = [];
    }
    return Response(requestOptions: RequestOptions(path: path), data: data);
  }
}

void main() {
  testWidgets(
      'intercity routes open in sheets and deletion refreshes the count',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(420, 840);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _RouteSheetApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
      apiClient: api,
      mapTileProvider: MemoryTileProvider(),
      realtimeConnector: (_) async =>
          SseConnection(stream: const Stream.empty(), close: () async {}),
    )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Межгород'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Опубликовать маршрут'));
    await tester.pumpAndSettle();
    expect(find.byType(BottomSheet), findsOneWidget);
    expect(find.text('Свободных мест'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Мои маршруты (1)'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Удалить маршрут'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(api.deleted, isTrue);
    expect(find.text('Активных маршрутов пока нет'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть'));
    await tester.pumpAndSettle();
    expect(find.text('Мои маршруты (0)'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('new future delivery is announced once in the open driver app',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final events = StreamController<Map<String, dynamic>>.broadcast();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: _DeliveryFeedApi(),
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async =>
                SseConnection(stream: events.stream, close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(
        find.textContaining('Новая заявка на доставку. Дата:'), findsOneWidget);
    await tester.pumpAndSettle();
    events.add({
      'event': 'driver-event',
      'data': {'type': 'intercity.requests.changed'}
    });
    await tester.pump();
    await tester.pumpAndSettle();
    ScaffoldMessenger.of(tester.element(find.byType(DriverHomePage)))
        .hideCurrentSnackBar();
    await tester.pumpAndSettle();
    expect(
        find.textContaining('Новая заявка на доставку. Дата:'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  testWidgets('status button finishes while road calculation is still pending',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _SlowStatusApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api,
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async => SseConnection(
                stream: const Stream.empty(), close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    final action = find.byKey(const ValueKey('driver-primary-ride-action'));
    expect(action, findsOneWidget);
    await tester.tap(action);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.status, 'DRIVER_ARRIVED');
    expect(tester.widget<FilledButton>(action).onPressed, isNotNull);
    expect(
        find.descendant(
            of: action, matching: find.byType(CircularProgressIndicator)),
        findsNothing);
    expect(find.textContaining('Начать поездку'), findsOneWidget);
    for (final pending in api.routes) {
      pending.complete(
          Response(requestOptions: RequestOptions(path: '/route'), data: {
        'geometry': {
          'coordinates': [
            [76.85, 43.22],
            [82.6, 49.95]
          ]
        },
        'steps': []
      }));
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  testWidgets(
      'intercity booking can return home and reopen without cancellation',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: _IntercityApi(),
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async => SseConnection(
                stream: const Stream.empty(), close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    final riders = find.text('Мои пассажиры (1)');
    expect(riders, findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing);
    await tester.tap(riders);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Пассажир'));
    await tester.pump();
    expect(find.text('Активный заказ'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.arrow_back));
    await tester.pumpAndSettle();
    expect(riders, findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  });
  testWidgets(
      'accepted intercity restores even while both optional feeds never respond',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: _UnavailableFeedsApi(),
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async => null)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    expect(find.text('Мои пассажиры (1)'), findsOneWidget);
    expect(find.byType(FlutterMap), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'direct invitation stays at the top of the intercity feed and accepts a price offer',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final api = _MatchingRouteApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api,
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async => null)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    final invitation = find.byKey(const ValueKey('driver-feed-order-planned'));
    final nearby = find.byKey(const ValueKey('driver-feed-order-closer'));
    expect(tester.getTopLeft(invitation).dy,
        lessThan(tester.getTopLeft(nearby).dy));
    expect(find.textContaining('Предложено вам'), findsOneWidget);
    await tester.tap(invitation);
    await tester.pumpAndSettle();
    expect(find.text('Усть-Каменогорск, Назарбаева 8/1'), findsOneWidget);
    expect(find.text('Семей, Абая 10'), findsOneWidget);
    await tester.ensureVisible(find.text('Предложить цену'));
    await tester.tap(find.text('Предложить цену'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '7500');
    await tester.tap(find.text('Отправить предложение'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.sentPrice, 7500);
    expect(api.sentSeats, 2);
    expect(find.textContaining('Моё предложение: 7500'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
      'intercity leaving reaches a driver in the feed without opening the trip',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final api = _IntercityApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api,
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async =>
                SseConnection(stream: events.stream, close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(events.hasListener, isTrue);
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    expect(find.text('Мои пассажиры (1)'), findsOneWidget);
    api.leaving = '2026-10-12T08:00:00Z';
    events.add({
      'event': 'driver-event',
      'data': {
        'type': 'driver.passenger.leaving',
        'payload': {
          'tripId': 'intercity',
          'isIntercity': true,
          'passengerLeavingAt': api.leaving
        }
      }
    });
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Пассажир выходит к машине'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  testWidgets(
      'passenger leaving reaches driver immediately and polling does not repeat it',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final api = _ArrivedApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api,
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async =>
                SseConnection(stream: events.stream, close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(events.hasListener, isTrue);
    expect(find.text('Пассажир выходит к машине'), findsNothing);
    api.leaving = '2026-10-12T08:00:00Z';
    final event = {
      'event': 'driver-event',
      'data': {
        'type': 'driver.passenger.leaving',
        'payload': {'tripId': 'arrived', 'passengerLeavingAt': api.leaving}
      }
    };
    events.add(event);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Пассажир выходит к машине'), findsOneWidget);
    await tester
        .pumpAndSettle(); // Finish entrance before advancing its display timer.
    events.add(event);
    await tester.pump(const Duration(seconds: 9));
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Пассажир выходит к машине'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });
  testWidgets(
      'passenger rejection closes price wait immediately despite a stale poll',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    final events = StreamController<Map<String, dynamic>>.broadcast();
    final api = _WaitingApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api,
            mapTileProvider: MemoryTileProvider(),
            realtimeConnector: (_) async =>
                SseConnection(stream: events.stream, close: () async {}))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ждём подтверждения пассажира'), findsOneWidget);
    expect(events.hasListener, isTrue);
    expect(api.feedLoads, greaterThan(0));
    api.showNewOrder = true;
    events.add({
      'event': 'order-event',
      'data': {
        'type': 'order.offer.rejected',
        'entityId': 'auction',
        'payload': {
          'orderId': 'auction',
          'offerId': 'price-offer',
          'driverId': 'driver'
        }
      }
    });
    await tester.pump();
    await tester.pump();
    expect(find.text('Ждём подтверждения пассажира'), findsNothing);
    expect(
        find.byKey(const ValueKey('driver-feed-order-next')), findsOneWidget);
    api.pending.complete(Response(
        requestOptions: RequestOptions(path: '/orders/auction'),
        data: {
          'id': 'auction',
          'status': 'SEARCHING_DRIVER',
          'offers': [
            {'id': 'price-offer', 'status': 'PENDING'}
          ]
        }));
    await tester.pump();
    await tester.pump();
    expect(find.text('Ждём подтверждения пассажира'), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await events.close();
  });

  testWidgets(
      'city feed shows open orders in distance order and accepts a price',
      (tester) async {
    FlutterSecureStorage.setMockInitialValues({});
    tester.view.physicalSize = const Size(360, 740);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = _AuctionBoardApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api, mapTileProvider: MemoryTileProvider())));
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));

    final rows = [
      'still-open',
      'near-1',
      'near-2',
      'near-3',
      'near-4',
    ].map((id) => find.byKey(ValueKey('driver-feed-order-$id'))).toList();
    for (final row in rows) {
      expect(row.hitTestable(), findsOneWidget);
    }
    for (var index = 1; index < rows.length; index++) {
      expect(tester.getTopLeft(rows[index]).dy,
          greaterThan(tester.getTopLeft(rows[index - 1]).dy));
    }
    expect(find.text('Сатпаева → Абая'), findsOneWidget);
    await tester.tap(find.text('Сатпаева → Абая'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Принять цену пассажира'), findsOneWidget);
    await tester.tap(find.text('Принять цену пассажира'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(api.price, 700);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  for (final size in [const Size(360, 740), const Size(320, 568)]) {
    testWidgets(
        'compact driver feed and anchored metrics remain usable at $size',
        (tester) async {
      FlutterSecureStorage.setMockInitialValues({});
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
          home: DriverHomePage(
              apiClient: _HomeApi(), mapTileProvider: MemoryTileProvider())));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
      expect(find.byType(FlutterMap), findsNothing);
      expect(find.byKey(const ValueKey('driver-online-toggle')).hitTestable(),
          findsOneWidget);
      expect(find.text('Город'), findsOneWidget);
      expect(find.text('Межгород'), findsOneWidget);
      expect(find.text('Доставка'), findsOneWidget);
      expect(find.text('Кошелёк'), findsOneWidget);
      expect(find.text('Профиль'), findsOneWidget);
      await tester
          .tap(find.byKey(const ValueKey('driver-metrics-popover-button')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      final panel = find.byKey(const ValueKey('driver-metrics-popover'));
      expect(panel, findsOneWidget);
      final rect = tester.getRect(panel);
      expect(
          rect.top,
          greaterThan(tester
              .getRect(find.byKey(const ValueKey('driver-online-toggle')))
              .bottom));
      expect(rect.bottom, lessThan(size.height - 20));
      for (final title in [
        'Баланс',
        'Сегодня',
        'Активность',
        'Рейтинг',
        'Приоритет'
      ]) {
        expect(find.byKey(ValueKey('driver-metric-$title')).hitTestable(),
            findsOneWidget);
      }
      await tester.tap(find.byTooltip('Закрыть'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(panel, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
    });
  }
}

class _AuctionBoardApi extends _HomeApi {
  num? price;

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/driver/orders/auction') {
      return Response(requestOptions: RequestOptions(path: path), data: [
        {
          'id': 'still-open',
          'requestType': 'CITY_AUCTION',
          'fromAddress': 'Сатпаева',
          'toAddress': 'Абая',
          'price': 700,
          'currency': 'KZT',
          'distanceKm': 0.2,
        },
        for (final km in [6, 4, 2, 1, 3])
          {
            'id': 'near-$km',
            'requestType': 'CITY_AUCTION',
            'fromAddress': 'Подача $km',
            'toAddress': 'Назначение',
            'price': 700,
            'distanceKm': km,
          },
      ]);
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options}) async {
    expect(path, '/orders/still-open/offers');
    price = data['price'] as num;
    return Response(requestOptions: RequestOptions(path: path), data: {
      'id': 'offer',
      'expiresAt':
          DateTime.now().add(const Duration(minutes: 1)).toIso8601String(),
    });
  }
}

class _WaitingApi extends _HomeApi {
  int feedLoads = 0;
  bool showNewOrder = false;
  final pending = Completer<Response<dynamic>>();
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/orders/auction') return pending.future;
    if (path == '/driver/orders/auction') {
      feedLoads++;
      return Response(requestOptions: RequestOptions(path: path), data: [
        if (showNewOrder)
          {
            'id': 'next',
            'requestType': 'CITY_AUCTION',
            'fromAddress': 'Точка подачи',
            'toAddress': 'Назначение',
            'price': 950,
          },
      ]);
    }
    final response = await super
        .get(path, queryParameters: queryParameters, options: options);
    if (path == '/driver/profile') {
      response.data['pendingAuctionOffer'] = {
        'id': 'price-offer',
        'orderId': 'auction',
        'expiresAt':
            DateTime.now().add(const Duration(seconds: 30)).toIso8601String()
      };
    }
    return response;
  }
}

class _ArrivedApi extends _HomeApi {
  String? leaving;
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    final order = {
      'id': 'arrived',
      'status': 'DRIVER_ARRIVED',
      'passengerLeavingAt': leaving,
      'fromLat': 49.95,
      'fromLng': 82.6,
      'toLat': 49.96,
      'toLng': 82.61,
      'fromAddress': 'A',
      'toAddress': 'B',
      'price': 700,
      'currency': 'KZT',
      'passenger': {'name': 'Passenger', 'phone': '+70000000000'}
    };
    if (path == '/driver/orders/active') {
      return Response(requestOptions: RequestOptions(path: path), data: order);
    }
    if (path == '/orders/arrived') {
      return Response(requestOptions: RequestOptions(path: path), data: order);
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }
}

class _IntercityApi extends _HomeApi {
  String? leaving;
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/driver/profile') {
      final res = await super.get(path);
      (res.data as Map)['acceptIntercity'] = true;
      return res;
    }
    if (path == '/ridesharing/trips/my') {
      return Response(requestOptions: RequestOptions(path: path), data: []);
    }
    if (path == '/driver/intercity/active') {
      return Response(requestOptions: RequestOptions(path: path), data: [
        {
          'id': 'intercity',
          'status': 'DRIVER_ARRIVED',
          'requestType': 'INTERCITY',
          'passengerLeavingAt': leaving,
          'fromCity': 'A',
          'toCity': 'B',
          'price': 700,
          'currency': 'KZT'
        }
      ]);
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }
}

class _MatchingRouteApi extends _HomeApi {
  num? sentPrice;
  dynamic sentSeats;
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/driver/profile') {
      final result = await super.get(path);
      (result.data as Map)['acceptIntercity'] = true;
      return result;
    }
    if (path == '/ridesharing/trips/my') {
      return Response(requestOptions: RequestOptions(path: path), data: []);
    }
    if (path == '/driver/intercity/matching') {
      return Response(requestOptions: RequestOptions(path: path), data: [
        {
          'id': 'planned',
          'requestType': 'INTERCITY',
          'invited': true,
          'distanceKm': 12,
          'fromCity': 'Усть-Каменогорск',
          'toCity': 'Семей',
          'fromManualAddress': 'Назарбаева 8/1',
          'toAddressLabel': 'Абая 10',
          'date': '2026-10-15T05:00:00Z',
          'seats': 2,
          'price': 7000,
          'currency': 'KZT',
          if (sentPrice != null)
            'myOffer': {'price': sentPrice, 'status': 'PENDING'},
        },
        {
          'id': 'closer',
          'requestType': 'INTERCITY',
          'distanceKm': 1,
          'fromCity': 'А',
          'toCity': 'Б',
        },
      ]);
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data, Options? options}) async {
    if (path == '/intercity/requests/planned/offers') {
      sentPrice = data['price'];
      sentSeats = data['seats'];
    }
    return Response(requestOptions: RequestOptions(path: path), data: {});
  }
}

class _UnavailableFeedsApi extends _IntercityApi {
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) {
    if (path == '/ridesharing/trips/my' ||
        path == '/driver/intercity/matching') {
      return Completer<Response<dynamic>>().future;
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }
}

class _SlowStatusApi extends _HomeApi {
  String status = 'DRIVER_EN_ROUTE';
  final routes = <Completer<Response<dynamic>>>[];
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/driver/profile') {
      final result = await super.get(path);
      result.data['online'] = {
        'isOnline': true,
        'lastLat': 49.96,
        'lastLng': 82.61
      };
      return result;
    }
    if (path == '/route') {
      final pending = Completer<Response<dynamic>>();
      routes.add(pending);
      return pending.future;
    }
    if (path == '/driver/orders/active' || path == '/orders/status-order') {
      return Response(requestOptions: RequestOptions(path: path), data: {
        'id': 'status-order',
        'status': status,
        'fromLat': 49.95,
        'fromLng': 82.6,
        'toLat': 49.96,
        'toLng': 82.61,
        'fromAddress': 'A',
        'toAddress': 'B',
        'price': 1000,
        'paymentMethod': 'CASH',
        'passenger': {'name': 'Passenger'}
      });
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options}) async {
    if (path == '/orders/status-order/status') status = data['status'];
    return Response(requestOptions: RequestOptions(path: path), data: {});
  }
}

class _DeliveryFeedApi extends _HomeApi {
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path == '/driver/intercity/matching') {
      return Response(requestOptions: RequestOptions(path: path), data: [
        {
          'id': 'future-delivery',
          'requestType': 'DELIVERY_CITY',
          'date': DateTime.now().add(const Duration(days: 2)).toIso8601String(),
          'fromCity': 'Усть-Каменогорск',
          'toCity': 'Усть-Каменогорск',
          'fromManualAddress': 'Шакарима 143',
          'toManualAddress': 'Сатпаева 1',
          'price': 1000,
          'currency': 'KZT',
          'seats': 1
        }
      ]);
    }
    return super.get(path, queryParameters: queryParameters, options: options);
  }
}

class _RouteSheetApi extends _HomeApi {
  bool deleted = false;

  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path != '/driver/intercity/routes') {
      return super
          .get(path, queryParameters: queryParameters, options: options);
    }
    return Response(requestOptions: RequestOptions(path: path), data: [
      if (!deleted)
        {
          'id': 'route1',
          'fromCity': 'Алматы',
          'toCity': 'Астана',
          'seatsAvailable': 2,
          'departureAt': '2099-01-01T10:00:00Z',
        },
    ]);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data,
      Map<String, dynamic>? queryParameters,
      Options? options}) async {
    expect(path, '/driver/intercity/routes/route1/delete');
    deleted = true;
    return Response(requestOptions: RequestOptions(path: path), data: {});
  }
}
