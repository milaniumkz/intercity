import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/utils/error_message_ru.dart';
import 'package:intercity_mobile/core/utils/localization_service.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';
import 'package:intercity_mobile/features/driver/screens/driver_trip_create_page.dart';
import 'package:intercity_mobile/features/driver/widgets/intercity_price_proposal_dialog.dart';

const balance =
    'Недостаточно средств на балансе для отклика на межгород. Пополните кошелёк.';
const pending = 'Дождитесь ответа на предыдущее предложение или отзовите его';

DioException rejection(String path, String message, {int status = 400}) {
  final options = RequestOptions(path: path);
  return DioException(
    requestOptions: options,
    type: DioExceptionType.badResponse,
    response: Response(
        requestOptions: options,
        statusCode: status,
        data: {'message': message}),
  );
}

class GuardApi extends ApiClient {
  String? nearbyGuard;
  String offerGuard = pending;
  bool pendingOffer = false;
  bool failProfile = false;
  final writes = <String>[];
  @override
  Future<Response<dynamic>> get(String path,
      {Map<String, dynamic>? queryParameters, Options? options}) async {
    dynamic payload = <dynamic>[];
    if (path == '/driver/profile') {
      if (failProfile) {
        throw DioException(
            requestOptions: RequestOptions(path: path),
            type: DioExceptionType.connectionError);
      }
      payload = {
        'id': 'synthetic-driver',
        'status': 'APPROVED',
        'acceptIntercity': true,
        'online': {'isOnline': true},
        if (pendingOffer) 'pendingMarketOffer': {'id': 'verified-offer'},
      };
    }
    if (path == '/driver/orders/nearby' && nearbyGuard != null) {
      throw rejection(path, nearbyGuard!);
    }
    if (path == '/driver/intercity/matching') {
      payload = [
        {
          'id': 'new-request',
          'requestType': 'INTERCITY',
          'status': 'OPEN',
          'fromCity': 'Павлодар',
          'toCity': 'Астана',
          'price': 4000,
          'seats': 1,
          'currency': 'KZT',
          'paymentMethod': 'CASH',
          'date':
              DateTime.now().add(const Duration(hours: 2)).toIso8601String(),
        }
      ];
    }
    return Response(requestOptions: RequestOptions(path: path), data: payload);
  }

  @override
  Future<Response<dynamic>> post(String path,
      {dynamic data, Options? options}) async {
    writes.add(path);
    if (path == '/intercity/requests/new-request/offers' ||
        path == '/intercity/requests/new-request/accept-passenger-price') {
      if (offerGuard == pending) pendingOffer = true;
      throw rejection(path, offerGuard);
    }
    if (path == '/intercity/offers/verified-offer/withdraw') {
      pendingOffer = false;
      return Response(requestOptions: RequestOptions(path: path), data: {});
    }
    throw StateError('Unexpected write: $path');
  }
}

void main() {
  setUp(() async {
    FlutterSecureStorage.setMockInitialValues({});
    await LocalizationService.setLanguage(AppLanguage.russian);
  });
  test(
      'exact guards recognized; server outage/auth and arbitrary response are not',
      () async {
    expect(driverOrderGuard(rejection('/offers', balance)),
        DriverOrderGuard.balance);
    expect(driverOrderGuard(rejection('/offers', pending)),
        DriverOrderGuard.pendingOffer);
    expect(
        driverOrderGuard(rejection('/offers', balance, status: 401)), isNull);
    expect(
        driverOrderGuard(rejection('/offers', pending, status: 500)), isNull);
    expect(driverOrderGuard(rejection('/offers', 'unknown')), isNull);
    await LocalizationService.setLanguage(AppLanguage.kazakh);
    expect(errorMessageRu(rejection('/offers', balance)), contains('Әмиянды'));
    expect(driverOrderGuardActionLabel(DriverOrderGuard.pendingOffer),
        'Менің ұсынысыма өту');
    expect(
        errorMessageRu(rejection('/offers', pending)), contains('Жауап күтіп'));
  });

  testWidgets(
      'driver opens pending offer from rejected attempt, explicitly revokes only verified offer',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = GuardApi();
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api, realtimeConnector: (_) async => null)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    await tester
        .tap(find.byKey(const ValueKey('driver-feed-order-new-request')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Предложить цену'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Отправить предложение'));
    await tester.pumpAndSettle();
    expect(find.textContaining('У вас уже есть предложение'), findsOneWidget);
    expect(api.writes.where((p) => p.contains('/offers')),
        ['/intercity/requests/new-request/offers']);
    final onlineLabel = find.descendant(
        of: find.byKey(const ValueKey('driver-online-toggle')),
        matching: find.byType(Text));
    final labelBefore = tester.widget<Text>(onlineLabel).data;
    api.failProfile = true;
    await tester.tap(find.text('К моему предложению'));
    await tester.pumpAndSettle();
    expect(find.text('Повторить загрузку'), findsOneWidget);
    expect(tester.widget<Text>(onlineLabel).data, labelBefore);
    expect(api.writes.where((p) => p.endsWith('/withdraw')), isEmpty);
    api.failProfile = false;
    await tester.tap(find.text('Повторить загрузку'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('driver-pending-market-offer')),
        findsOneWidget);
    expect(api.writes.where((p) => p.endsWith('/withdraw')), isEmpty);
    await tester.tap(find.text('Отозвать'));
    await tester.pumpAndSettle();
    expect(api.writes.where((p) => p.endsWith('/withdraw')),
        ['/intercity/offers/verified-offer/withdraw']);
    expect(find.byKey(const ValueKey('driver-pending-market-offer')),
        findsNothing);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('two fast taps during one pending submission call API once',
      (tester) async {
    final held = Completer<void>();
    var calls = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => showDialog<void>(
                        context: context,
                        builder: (_) => IntercityPriceProposalDialog(
                                request: const {
                                  'requestType': 'INTERCITY',
                                  'fromCity': 'А',
                                  'toCity': 'Б',
                                  'price': 3000,
                                },
                                onSubmit: (_, __) {
                                  calls++;
                                  return held.future;
                                })),
                    child: const Text('Open offer'))))));
    await tester.tap(find.text('Open offer'));
    await tester.pumpAndSettle();
    final button = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, 'Отправить предложение'));
    button.onPressed!();
    button.onPressed!();
    expect(calls, 1);
    held.complete();
    await tester.pumpAndSettle();
    expect(find.byType(IntercityPriceProposalDialog), findsNothing);
  });

  testWidgets(
      'driver accepts passenger price with insufficient balance and opens wallet, no retry',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = GuardApi()..offerGuard = balance;
    final router = GoRouter(initialLocation: '/driver/home', routes: [
      GoRoute(
          path: '/driver/home',
          builder: (_, __) => DriverHomePage(
              apiClient: api, realtimeConnector: (_) async => null)),
      GoRoute(
          path: '/driver/wallet',
          builder: (_, __) =>
              const Scaffold(body: Text('Test wallet destination'))),
    ]);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    await tester.tap(find.text('Межгород'));
    await tester.pump();
    await tester
        .tap(find.byKey(const ValueKey('driver-feed-order-new-request')));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Принять 4000 тг'));
    await tester.pumpAndSettle();
    expect(
        find.textContaining('Недостаточно средств на балансе'), findsOneWidget);
    await tester.tap(find.text('Открыть кошелёк'));
    await tester.pumpAndSettle();
    expect(find.text('Test wallet destination'), findsOneWidget);
    expect(api.writes.where((p) => p.contains('/intercity/requests/')),
        ['/intercity/requests/new-request/accept-passenger-price']);
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
  });

  testWidgets(
      'nearby guard is visible during background poll, cleared only after success',
      (tester) async {
    tester.view.physicalSize = const Size(600, 1100);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = GuardApi()
      ..nearbyGuard = 'Driver temporarily blocked due to low activity';
    await tester.pumpWidget(MaterialApp(
        home: DriverHomePage(
            apiClient: api, realtimeConnector: (_) async => null)));
    await tester.pump();
    await tester.pump(const Duration(seconds: 6));
    await tester.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const ValueKey('driver-nearby-guard')), findsOneWidget);
    expect(find.textContaining('низкой активности'), findsOneWidget);
    expect(find.text('В этом разделе пока нет заказов'), findsNothing);
    api.nearbyGuard = null;
    await tester.pump(const Duration(seconds: 6));
    await tester.pump();
    expect(find.byKey(const ValueKey('driver-nearby-guard')), findsNothing);
    expect(find.text('В этом разделе пока нет заказов'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
  });

  testWidgets(
      'trip board preserves rejected price and action takes driver home without second offer',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = GuardApi();
    final router = GoRouter(initialLocation: '/driver/trips', routes: [
      GoRoute(
          path: '/driver/trips',
          builder: (_, __) => DriverTripCreatePage(apiClient: api)),
      GoRoute(
          path: '/driver/home',
          builder: (_, __) =>
              const Scaffold(body: Text('Test driver home destination'))),
    ]);
    await tester.pumpWidget(MaterialApp.router(routerConfig: router));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(find.text('Предложить цену').first, 250,
        scrollable: find.byType(Scrollable).first);
    await tester.tap(find.text('Предложить цену').first);
    await tester.pumpAndSettle();
    final price = find.byType(TextField).first;
    await tester.ensureVisible(price);
    await tester.enterText(price, '3900');
    await tester.ensureVisible(find.text('Отправить'));
    await tester.tap(find.text('Отправить'));
    await tester.pumpAndSettle();
    expect(find.text('3900'), findsOneWidget);
    await tester.ensureVisible(find.text('К моему предложению'));
    await tester.tap(find.text('К моему предложению'));
    await tester.pumpAndSettle();
    expect(find.text('Test driver home destination'), findsOneWidget);
    expect(api.writes.where((p) => p.contains('/offers')),
        ['/intercity/requests/new-request/offers']);
    await tester.pumpWidget(const SizedBox.shrink());
    router.dispose();
  });
}
