import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/services/driver_offer_launch.dart';
import 'package:intercity_mobile/core/utils/app_mode_manager.dart';
import 'package:intercity_mobile/features/auth/screens/startup_screen.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';

Map<String, dynamic> payload(String id) => {
      'type': 'driver_offer',
      'orderId': id,
      'route': '/untrusted-url-not-used',
    };

class _ColdStartDriverApi extends ApiClient {
  _ColdStartDriverApi({
    this.authenticated = true,
    this.role = 'DRIVER',
    this.approved = true,
    this.needsDocuments = false,
    this.seconds = 40,
  });

  final bool authenticated;
  final String role;
  final bool approved;
  final bool needsDocuments;
  final int seconds;
  final paths = <String>[];

  @override
  Future<String?> getAccessToken() async => authenticated ? 'qa-token' : null;

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    paths.add(path);
    final dynamic data = switch (path) {
      '/me' => {'id': 'synthetic-user', 'role': role},
      '/auth/me' => {'driverDocumentsRequired': needsDocuments},
      '/driver/profile' => {
          'id': 'test-driver',
          'status': approved ? 'APPROVED' : 'PENDING',
          'acceptIntercity': true,
          'carModel': 'Synthetic Car',
          'carNumber': 'QA-ONLY',
          'online': {'isOnline': true},
        },
      '/driver/orders/nearby' => seconds < 0
          ? []
          : [
              {
                'id': 'target-offer',
                'sourceType': 'INTERCITY_REQUEST',
                'requestType': 'INTERCITY',
                'status': 'OPEN',
                'currency': 'KZT',
                'price': 4000,
                'fromAddress': 'Подача target-offer',
                'toAddress': 'Назначение target-offer',
                'offerExpiresInSec': seconds,
              },
            ],
      '/driver/intercity/active' ||
      '/driver/intercity/matching' ||
      '/orders/my' ||
      '/ridesharing/trips/my' ||
      '/driver/orders/auction' =>
        [],
      _ => <String, dynamic>{},
    };
    return Response(
      requestOptions: RequestOptions(path: path),
      data: data,
    );
  }
}

Future<GoRouter> _launch(
  WidgetTester tester,
  _ColdStartDriverApi api, {
  required Future<String?> Function() readInitialOffer,
}) async {
  tester.view.physicalSize = const Size(600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: '/startup',
    routes: [
      GoRoute(
        path: '/startup',
        builder: (_, __) => StartupScreen(
          apiClient: api,
          initialDriverOfferOrderId: readInitialOffer,
        ),
      ),
      GoRoute(
        path: '/driver/home',
        builder: (_, state) => DriverHomePage(
          apiClient: api,
          realtimeConnector: (_) async => null,
          initialOffer: state.extra is DriverOfferLaunch
              ? state.extra as DriverOfferLaunch
              : null,
        ),
      ),
      GoRoute(
        path: '/order',
        builder: (_, __) => const Scaffold(body: Text('Passenger home')),
      ),
      GoRoute(
        path: '/login',
        builder: (_, __) => const Scaffold(body: Text('Login')),
      ),
    ],
  );
  addTearDown(router.dispose);
  await tester.pumpWidget(MaterialApp.router(routerConfig: router));
  await _renderStartup(tester);
  return router;
}

Future<void> _renderStartup(WidgetTester tester) async {
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 200));
  await tester.pump();
  await tester.pump(const Duration(seconds: 1));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

Future<void> _disposeApp(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 2));
}

void main() {
  setUp(() => FlutterSecureStorage.setMockInitialValues({}));

  test(
    'cold native sources deduplicate and do not trust a payload route',
    () async {
      var localReads = 0;
      var remoteReads = 0;
      final loader = InitialDriverOfferReader(
        readLocal: () async {
          localReads++;
          return payload('target-offer');
        },
        readRemote: () async {
          remoteReads++;
          return payload('target-offer');
        },
      );
      expect(await loader.take(), 'target-offer');
      expect(await loader.take(), isNull);
      expect([localReads, remoteReads], [1, 1]);
    },
  );

  test(
    'bad or unavailable local source does not hide valid initial FCM',
    () async {
      final invalid = InitialDriverOfferReader(
        readLocal: () async => payload('/unexpected?target=yes'),
        readRemote: () async => {
          'type': 'order_offer',
          'orderId': 'target-offer',
        },
      );
      expect(await invalid.take(), 'target-offer');
      final unsupported = InitialDriverOfferReader(
        readLocal: () async => throw StateError('provider unavailable'),
        readRemote: () async => payload('target-offer'),
      );
      expect(await unsupported.take(), 'target-offer');
    },
  );

  test(
    'hanging source is bounded; non-offer notifications are ignored',
    () async {
      final deferred = Completer<Map<String, dynamic>?>();
      final loader = InitialDriverOfferReader(
        readLocal: () async => {
          'type': 'chat_message',
          'orderId': 'target-offer',
        },
        readRemote: () => deferred.future,
        sourceTimeout: const Duration(milliseconds: 2),
      );
      expect(await loader.take(), isNull);
      deferred.complete(payload('target-offer'));
      expect(await loader.take(), isNull);
    },
  );

  testWidgets(
    'fresh app opens exact accepted launch intent, not dashboard only',
    (tester) async {
      // A notification can start the driver flow even if passenger was selected.
      await AppModeManager.rememberPassengerMode();
      final api = _ColdStartDriverApi();
      final router = await _launch(
        tester,
        api,
        readInitialOffer: () async => 'target-offer',
      );

      expect(
        router.routeInformationProvider.value.uri.toString(),
        '/driver/home',
      );
      expect(
        api.paths,
        containsAllInOrder(['/me', '/auth/me', '/driver/orders/nearby']),
      );
      final dialog = find.byType(Dialog);
      expect(dialog, findsOneWidget);
      expect(
        find.descendant(
          of: dialog,
          matching: find.textContaining('target-offer'),
        ),
        findsWidgets,
      );

      Navigator.of(tester.element(dialog)).pop();
      await _renderStartup(tester);
      expect(dialog, findsNothing);
      await _disposeApp(tester);
    },
  );

  for (final projection in [0, -1]) {
    testWidgets('fresh app does not open expired or cancelled ($projection)', (
      tester,
    ) async {
      final router = await _launch(
        tester,
        _ColdStartDriverApi(seconds: projection),
        readInitialOffer: () async => 'target-offer',
      );
      expect(router.routeInformationProvider.value.uri.path, '/driver/home');
      expect(find.byType(Dialog), findsNothing);
      await _disposeApp(tester);
    });
  }

  for (final mode in [
    'no login',
    'passenger',
    'not approved',
    'documents due',
  ]) {
    testWidgets('fresh launch does not open a driver offer: $mode', (
      tester,
    ) async {
      final api = _ColdStartDriverApi(
        authenticated: mode != 'no login',
        role: mode == 'passenger' ? 'PASSENGER' : 'DRIVER',
        approved: mode != 'not approved',
        needsDocuments: mode == 'documents due',
      );
      // Preserve intended normal fallback even if account can drive later.
      await AppModeManager.rememberPassengerMode();
      final router = await _launch(
        tester,
        api,
        readInitialOffer: () async => 'target-offer',
      );
      expect(
        router.routeInformationProvider.value.uri.path,
        mode == 'no login' ? '/login' : '/order',
      );
      expect(api.paths, isNot(contains('/driver/orders/nearby')));
      expect(find.byType(Dialog), findsNothing);
      await _disposeApp(tester);
    });
  }
}
