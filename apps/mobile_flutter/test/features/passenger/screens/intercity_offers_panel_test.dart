import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/features/passenger/screens/intercity_request_page.dart';

void main() {
  for (final accept in [false, true]) {
    testWidgets(
        'top intercity offer shows driver and sends ${accept ? 'accept' : 'reject'} immediately',
        (tester) async {
      tester.view.physicalSize = const Size(392, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final api = OfferApi();
      await tester.pumpWidget(MaterialApp(
          home: IntercityRequestPage(
              requestId: 'trip', apiClient: api, enableLiveMap: false)));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      final panel =
          find.byKey(const ValueKey('passenger-top-intercity-offers'));
      expect(panel, findsOneWidget);
      expect(tester.getTopLeft(panel).dy, lessThan(150));
      expect(find.descendant(of: panel, matching: find.text('Олег')),
          findsOneWidget);
      expect(find.descendant(of: panel, matching: find.text('Toyota Camry')),
          findsOneWidget);
      await tester.tap(find.descendant(
          of: panel, matching: find.text(accept ? 'Принять' : 'Отклонить')));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(api.actions,
          ['/intercity/offers/offer/${accept ? 'accept' : 'reject'}']);
      expect(find.byKey(const ValueKey('passenger-top-intercity-offers')),
          findsNothing);
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('an open intercity request lists drivers and sends an invitation',
      (tester) async {
    tester.view.physicalSize = const Size(360, 640);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = OfferApi()..pending = false;
    await tester.pumpWidget(MaterialApp(
        home: IntercityRequestPage(
            requestId: 'trip', apiClient: api, enableLiveMap: false)));
    await tester.pump();
    final drivers = find.byKey(const ValueKey('passenger-matching-drivers'));
    expect(drivers.hitTestable(), findsOneWidget);
    await tester.tap(drivers);
    await tester.pump(const Duration(milliseconds: 300));
    await tester.pump();
    expect(find.text('Водитель по маршруту'), findsOneWidget);
    await tester.tap(find.text('Предложить заказ'));
    await tester.pump();
    expect(api.actions, ['/intercity/requests/trip/invite-driver']);
    expect(find.text('Отправлено'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('delivery offers appear at the top without a countdown',
      (tester) async {
    tester.view.physicalSize = const Size(392, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = OfferApi(expired: true, requestType: 'DELIVERY_CITY');
    await tester.pumpWidget(MaterialApp(
        home: IntercityRequestPage(
            requestId: 'trip', apiClient: api, enableLiveMap: false)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));

    final panel = find.byKey(const ValueKey('passenger-top-intercity-offers'));
    expect(panel, findsOneWidget);
    expect(tester.getTopLeft(panel).dy, lessThan(150));
    expect(find.textContaining('Ответьте за'), findsNothing);
    await tester
        .tap(find.descendant(of: panel, matching: find.text('Принять')));
    await tester.pumpAndSettle();
    expect(api.actions, ['/intercity/offers/offer/accept']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('direct counteroffer is actionable after the standard timeout',
      (tester) async {
    final api = OfferApi(expired: true, direct: true);
    await tester.pumpWidget(MaterialApp(
        home: IntercityRequestPage(
            requestId: 'trip', apiClient: api, enableLiveMap: false)));
    await tester.pump(const Duration(milliseconds: 500));
    final panel = find.byKey(const ValueKey('passenger-top-intercity-offers'));
    expect(panel, findsOneWidget);
    expect(find.textContaining('Ответьте за'), findsNothing);
    await tester
        .tap(find.descendant(of: panel, matching: find.text('Принять')));
    await tester.pump(const Duration(milliseconds: 500));
    expect(api.actions, ['/intercity/offers/offer/accept']);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('expired intercity offers are not actionable', (tester) async {
    final api = OfferApi(expired: true);
    await tester.pumpWidget(MaterialApp(
        home: IntercityRequestPage(
            requestId: 'trip', apiClient: api, enableLiveMap: false)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const ValueKey('passenger-top-intercity-offers')),
        findsNothing);
    await tester.pumpWidget(const SizedBox());
  });
}

class OfferApi extends ApiClient {
  OfferApi(
      {this.expired = false,
      this.direct = false,
      this.requestType = 'INTERCITY'});
  final bool direct;
  final bool expired;
  final String requestType;
  final actions = <String>[];
  String status = 'OPEN';
  bool pending = true;
  bool invited = false;
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    if (path.endsWith('/drivers')) {
      return Response(requestOptions: RequestOptions(path: path), data: [
        {
          'driverId': 'route-driver',
          'name': 'Водитель по маршруту',
          'departureAt': '2026-10-16T05:00:00Z',
          'seatsAvailable': 2,
          'status': invited ? 'INVITED' : null,
        },
      ]);
    }
    return Response(requestOptions: RequestOptions(path: path), data: {
      'id': 'trip',
      'requestType': requestType,
      'status': status,
      'fromCity': 'Усть-Каменогорск',
      'toCity': 'Семей',
      'fromManualAddress': 'Назарбаева 8/1',
      'toManualAddress': 'Абая 10',
      'date': '2026-10-16T05:00:00Z',
      'price': 7000,
      'currency': 'KZT',
      'seats': 2,
      'paymentMethod': 'CASH',
      'offers': pending
          ? [
              {
                'id': 'offer',
                'status': 'PENDING',
                'isDirect': direct,
                'price': 7500,
                'seats': 2,
                'updatedAt': DateTime.now()
                    .subtract(Duration(seconds: expired ? 31 : 2))
                    .toIso8601String(),
                'driver': {
                  'name': 'Олег',
                  'driverProfile': {
                    'carModel': 'Toyota Camry',
                    'carNumber': '123 ABC',
                    'rating': {'ratingAvg': 4.9, 'ratingCount': 15}
                  }
                }
              }
            ]
          : []
    });
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data, Options? options}) async {
    actions.add(path);
    if (path.endsWith('/invite-driver')) {
      expect(data, {'driverId': 'route-driver'});
      invited = true;
    }
    pending = false;
    if (path.endsWith('/accept')) status = 'DRIVER_ASSIGNED';
    return Response(requestOptions: RequestOptions(path: path), data: {});
  }
}
