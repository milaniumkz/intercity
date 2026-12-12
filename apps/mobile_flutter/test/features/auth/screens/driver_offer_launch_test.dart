import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/services/driver_offer_launch.dart';
import 'package:intercity_mobile/core/utils/app_mode_manager.dart';
import 'package:intercity_mobile/core/utils/driver_invitation_navigation.dart';
import 'package:intercity_mobile/features/auth/screens/startup_screen.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';
import 'package:intercity_mobile/features/driver/widgets/intercity_request_card.dart';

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
  final posts = <String>[];
  final invitations = <Map<String, dynamic>>[];
  Completer<List<Map<String, dynamic>>>? holdNextMatching;
  bool failNextMatching = false;

  @override
  Future<Response<dynamic>> post(
    String path, {
    dynamic data,
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    posts.add(path);
    return Response(requestOptions: RequestOptions(path: path));
  }

  @override
  Future<String?> getAccessToken() async => authenticated ? 'qa-token' : null;

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    paths.add(path);
    if (path == '/driver/intercity/matching') {
      final options = RequestOptions(path: path);
      final hold = holdNextMatching;
      holdNextMatching = null;
      if (failNextMatching) {
        failNextMatching = false;
        throw DioException(
          requestOptions: options,
          type: DioExceptionType.connectionError,
        );
      }
      return Response(
        requestOptions: options,
        data: hold == null ? List.of(invitations) : await hold.future,
      );
    }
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
  required Future<DriverOfferLaunch?> Function() readInitialOffer,
  Stream<Map<String, dynamic>>? taps,
  String startingPath = '/startup',
  DriverInvitationNavigation? invitationNavigation,
}) async {
  tester.view.physicalSize = const Size(600, 1100);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final router = GoRouter(
    initialLocation: startingPath,
    observers: [if (invitationNavigation != null) invitationNavigation],
    routes: [
      GoRoute(
        path: '/startup',
        builder: (_, __) => StartupScreen(
          apiClient: api,
          initialDriverOffer: readInitialOffer,
        ),
      ),
      GoRoute(
        path: '/driver/home',
        builder: (_, state) => DriverHomePage(
          key: ValueKey(state.uri.toString()),
          apiClient: api,
          realtimeConnector: (_) async => null,
          offerNotificationTaps: taps,
          deferInvitationTap: () =>
              invitationNavigation?.handlesCurrentPage == true,
          initialOffer: state.extra is DriverOfferLaunch
              ? state.extra as DriverOfferLaunch
              : null,
        ),
      ),
      for (final page in ['wallet', 'profile', 'earnings'])
        GoRoute(
          path: '/driver/$page',
          builder: (_, __) => Scaffold(body: Text('Driver $page')),
        ),
      GoRoute(
        path: '/driver/verification',
        builder: (_, __) => const Scaffold(body: Text('Driver verification')),
      ),
      GoRoute(
        path: '/driver/home/active',
        builder: (_, __) => const Scaffold(body: Text('Active trip stays')),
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

Map<String, dynamic> _invitation(
  String id, {
  bool invited = true,
  String status = 'OPEN',
  bool past = false,
}) =>
    {
      'id': id,
      'requestType': 'INTERCITY',
      'status': status,
      'invited': invited,
      'currency': 'KZT',
      'price': 4000,
      'fromCity': 'Подача $id',
      'toCity': 'Назначение $id',
      'date': DateTime.now()
          .add(Duration(hours: past ? -2 : 2))
          .toUtc()
          .toIso8601String(),
    };

Finder _card(String id) => find.byKey(ValueKey('driver-feed-order-$id'));

void _expectMarked(WidgetTester tester, String id, bool marked) {
  expect(_card(id), findsOneWidget);
  expect(tester.widget<ListTile>(_card(id)).selected, marked);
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
      expect((await loader.take())?.takeOrderId(), 'target-offer');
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
      expect((await invalid.take())?.takeOrderId(), 'target-offer');
      final unsupported = InitialDriverOfferReader(
        readLocal: () async => throw StateError('provider unavailable'),
        readRemote: () async => payload('target-offer'),
      );
      expect((await unsupported.take())?.takeOrderId(), 'target-offer');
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
        readInitialOffer: () async => DriverOfferLaunch('target-offer'),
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
        readInitialOffer: () async => DriverOfferLaunch('target-offer'),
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
        readInitialOffer: () async => DriverOfferLaunch('target-offer'),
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

  test('cold native lookup preserves the personal invitation kind', () async {
    final loader = InitialDriverOfferReader(
      readLocal: () async => null,
      readRemote: () async => {
        'type': 'intercity_invitation',
        'orderId': 'invite-late',
        'route': '/untrusted-route',
      },
    );
    final launch = await loader.take();
    expect(launch?.isInvitation, true);
    expect(launch?.takeOrderId(), 'invite-late');
    expect(launch?.takeOrderId(), isNull);
  });

  testWidgets('cold invitation highlights only its exact eligible card',
      (tester) async {
    await AppModeManager.rememberPassengerMode();
    final api = _ColdStartDriverApi(seconds: -1);
    api.invitations.addAll([
      _invitation('invite-a'),
      _invitation('invite-z'),
    ]);
    final reader = InitialDriverOfferReader(
      readLocal: () async => null,
      readRemote: () async => {
        'type': 'intercity_invitation',
        'orderId': 'invite-z',
      },
    );
    final router = await _launch(tester, api, readInitialOffer: reader.take);

    expect(
        router.routeInformationProvider.value.uri.toString(), '/driver/home');
    _expectMarked(tester, 'invite-z', true);
    _expectMarked(tester, 'invite-a', false);
    expect(
      tester.getTopLeft(_card('invite-z')).dy,
      lessThan(tester.getTopLeft(_card('invite-a')).dy),
    );
    expect(find.textContaining('Из уведомления'), findsOneWidget);
    expect(find.byType(IntercityRequestCard), findsNothing);
    await tester.tap(_card('invite-z'));
    await _renderStartup(tester);
    final details = find.byType(IntercityRequestCard);
    expect(details, findsOneWidget);
    expect(
        tester.widget<IntercityRequestCard>(details).request['id'], 'invite-z');
    expect(api.posts, isEmpty);
    await _disposeApp(tester);
  });

  testWidgets('warm invitation validates fresh response and latest tap only',
      (tester) async {
    final api = _ColdStartDriverApi(seconds: -1);
    api.invitations.addAll([
      _invitation('invite-a'),
      _invitation('invite-z'),
    ]);
    final taps = StreamController<Map<String, dynamic>>.broadcast();
    addTearDown(taps.close);
    void tap(String id) => taps.add({
          'type': 'intercity_invitation',
          'orderId': id,
          'route': '/injected-wrong-route',
        });
    await _launch(tester, api,
        readInitialOffer: () async => null, taps: taps.stream);

    tap('invite-z');
    await _renderStartup(tester);
    _expectMarked(tester, 'invite-z', true);
    _expectMarked(tester, 'invite-a', false);

    api.failNextMatching = true;
    tap('invite-z');
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    _expectMarked(tester, 'invite-z', false);
    _expectMarked(tester, 'invite-a', false);

    final older = Completer<List<Map<String, dynamic>>>();
    api.holdNextMatching = older;
    // Use a different ID while the failed tap remains pending; then tap a
    // second ID while the new response is still in flight.
    tap('invite-a');
    await tester.pump();
    expect(api.holdNextMatching, isNull);
    tap('invite-z');
    await _renderStartup(tester);
    _expectMarked(tester, 'invite-z', true);
    older.complete([_invitation('invite-a')]);
    await _renderStartup(tester);
    _expectMarked(tester, 'invite-z', true);
    _expectMarked(tester, 'invite-a', false);

    api.invitations
      ..clear()
      ..addAll([
        _invitation('invite-a'),
        _invitation('invite-z', invited: false),
        _invitation('cancelled', status: 'CANCELLED'),
        _invitation('expired', past: true),
      ]);
    for (final id in ['invite-z', 'cancelled', 'expired', 'wrong-id']) {
      tap(id);
      await _renderStartup(tester);
      expect(find.textContaining('Из уведомления'), findsNothing);
      _expectMarked(tester, 'invite-a', false);
    }
    api.invitations.add(_invitation('invite-resume'));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    tap('invite-resume');
    await _renderStartup(tester);
    expect(find.textContaining('Из уведомления'), findsNothing);
    api.invitations.removeWhere((row) => row['id'] == 'invite-resume');
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await _renderStartup(tester);
    expect(find.textContaining('Из уведомления'), findsNothing);

    expect(api.posts, isEmpty);
    await _disposeApp(tester);
  });

  for (final page in ['wallet', 'profile']) {
    testWidgets('global invitation tap reaches exact card from driver $page',
        (tester) async {
      final api = _ColdStartDriverApi(seconds: -1);
      api.invitations
          .addAll([_invitation('invite-a'), _invitation('invite-z')]);
      final navigation = DriverInvitationNavigation();
      final taps = StreamController<Map<String, dynamic>>.broadcast();
      addTearDown(taps.close);
      final router = await _launch(
        tester,
        api,
        readInitialOffer: () async => null,
        taps: taps.stream,
        startingPath: page == 'wallet' ? '/driver/wallet' : '/driver/home',
        invitationNavigation: navigation,
      );
      if (page == 'profile') {
        // A pushed subpage covers, but does not dispose, DriverHomePage.
        unawaited(router.push('/driver/profile'));
        await _renderStartup(tester);
      }
      expect(find.text('Driver $page'), findsOneWidget);
      expect(navigation.handlesCurrentPage, true);
      final matchingBefore = api.paths
          .where((path) => path == '/driver/intercity/matching')
          .length;

      final sub = taps.stream.listen(
        (tap) => unawaited(navigation.open(router, tap, apiClient: api)),
      );
      addTearDown(sub.cancel);
      taps.add({
        'type': 'intercity_invitation',
        'orderId': 'invite-z',
        'route': '/untrusted-order-path',
      });
      await _renderStartup(tester);
      expect(find.text('Driver $page'), findsNothing);
      _expectMarked(tester, 'invite-z', true);
      _expectMarked(tester, 'invite-a', false);
      expect(
        api.paths.where((path) => path == '/driver/intercity/matching').length -
            matchingBefore,
        1,
        reason: 'The covered home did not also fetch for the push event',
      );
      expect(api.posts, isEmpty);
      await _disposeApp(tester);
    });
  }

  testWidgets(
      'global invitation routing is limited to authorized utility pages',
      (tester) async {
    final navigation = DriverInvitationNavigation();
    final passenger = _ColdStartDriverApi(role: 'PASSENGER', seconds: -1);
    final driver = _ColdStartDriverApi(seconds: -1);
    final router = await _launch(
      tester,
      passenger,
      readInitialOffer: () async => null,
      startingPath: '/driver/wallet',
      invitationNavigation: navigation,
    );
    final valid = {'type': 'intercity_invitation', 'orderId': 'invite-z'};
    await navigation.open(router, valid, apiClient: passenger);
    expect(find.text('Driver wallet'), findsOneWidget);
    expect(passenger.paths, ['/me']);

    await navigation.open(
      router,
      {'type': 'intercity_invitation', 'orderId': '/driver/home?wrong=true'},
      apiClient: driver,
    );
    await navigation.open(router, payload('invite-z'), apiClient: driver);
    await _renderStartup(tester);
    expect(find.text('Driver wallet'), findsOneWidget);
    expect(driver.paths, isEmpty);

    final page = tester.element(find.text('Driver wallet'));
    unawaited(showDialog<void>(
      context: page,
      builder: (_) => const AlertDialog(title: Text('Wallet modal stays')),
    ));
    await _renderStartup(tester);
    await navigation.open(router, valid, apiClient: driver);
    expect(find.text('Wallet modal stays'), findsOneWidget);
    expect(driver.paths, isEmpty);
    Navigator.of(tester.element(find.byType(AlertDialog))).pop();
    await _renderStartup(tester);

    for (final route in ['/driver/verification', '/order']) {
      router.go(route);
      await _renderStartup(tester);
      await navigation.open(router, valid, apiClient: driver);
      expect(router.routeInformationProvider.value.uri.path, route);
      expect(driver.paths, isEmpty);
    }
    router.go('/driver/home/active');
    await _renderStartup(tester);
    unawaited(router.push('/driver/wallet'));
    await _renderStartup(tester);
    await navigation.open(router, valid, apiClient: driver);
    expect(find.text('Driver wallet'), findsOneWidget);
    expect(driver.paths, isEmpty);
    router.pop();
    await _renderStartup(tester);
    expect(find.text('Active trip stays'), findsOneWidget);

    await _disposeApp(tester);
  });
}
