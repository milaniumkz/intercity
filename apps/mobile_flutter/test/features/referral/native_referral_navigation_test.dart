import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';
import 'package:intercity_mobile/features/driver/screens/driver_home_page.dart';
import 'package:intercity_mobile/features/passenger/screens/order_searching_page.dart';
import 'package:intercity_mobile/features/referral/screens/referral_landing_page.dart';
import 'package:intercity_mobile/main.dart';

const _channel = MethodChannel('intercity/referral_links');
const _storage = FlutterSecureStorage();
const _token = 'fixture-intercity-access';

Future<void> _frames(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 60));
  }
}

Future<GoRouter> _open(
  WidgetTester tester, {
  required TargetPlatform platform,
  String? initial,
}) async {
  debugDefaultTargetPlatformOverride = platform;
  addTearDown(() => debugDefaultTargetPlatformOverride = null);
  tester.view.physicalSize = const Size(440, 900);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  FlutterSecureStorage.setMockInitialValues({});
  final messenger = tester.binding.defaultBinaryMessenger;
  messenger.setMockMethodCallHandler(_channel, (call) async {
    expect(call.method, 'initialReferral');
    return initial;
  });
  addTearDown(() => messenger.setMockMethodCallHandler(_channel, null));
  await tester.pumpWidget(const ProviderScope(child: IntercityApp()));
  await _frames(tester);
  return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
      as GoRouter;
}

void _warm(WidgetTester tester, Object? invitation) {
  // Deliver the platform's exact channel and method without launching a browser.
  // ignore: deprecated_member_use
  tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      _channel.name,
      const StandardMethodCodec()
          .encodeMethodCall(MethodCall('onReferral', invitation)),
      (_) {});
}

Uri _location(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri;

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  for (final target in [
    (
      platform: TargetPlatform.android,
      path: '/order/searching/qa-midride-fixture?resume=1',
      page: OrderSearchingPage
    ),
    (
      platform: TargetPlatform.iOS,
      path: '/driver/home/active?resume=1',
      page: DriverHomePage
    ),
  ]) {
    testWidgets(
        'signed-in native referral leaves open order screen and session alone: ${target.platform.name}',
        (tester) async {
      final router = await _open(tester, platform: target.platform);
      expect(_location(router).path, '/login');
      await _storage.write(key: AppConstants.accessTokenKey, value: _token);
      router.go(target.path);
      await _frames(tester);
      expect(_location(router).toString(), target.path);
      final state = tester.state(find.byType(target.page));
      final observed = <String>[];
      void observe() => observed.add(_location(router).toString());
      router.routerDelegate.addListener(observe);
      try {
        // Widget-test HTTP is unavailable, as on a disconnected device.
        _warm(tester, 'FRIEND2026');
        await _frames(tester);
        expect(_location(router).toString(), target.path);
        expect(observed, isEmpty);
        expect(tester.state(find.byType(target.page)), same(state));
        expect(await _storage.read(key: AppConstants.accessTokenKey), _token);
      } finally {
        router.routerDelegate.removeListener(observe);
        await _close(tester);
      }
    });
  }

  testWidgets('a guest cold link retains its exact code', (tester) async {
    final router =
        await _open(tester, platform: TargetPlatform.iOS, initial: 'FIRSTUP');
    try {
      expect(_location(router).path, '/ref/FIRSTUP');
      expect(
          tester
              .widget<ReferralLandingPage>(find.byType(ReferralLandingPage))
              .referralCode,
          'FIRSTUP');
    } finally {
      await _close(tester);
    }
  });

  testWidgets('a signed-out guest still receives a warm link', (tester) async {
    final router = await _open(tester, platform: TargetPlatform.android);
    try {
      expect(_location(router).path, '/login');
      _warm(tester, 'INVALID/REF');
      _warm(tester, {'ref': 'SHOULDNOTAPPLY'});
      await _frames(tester);
      expect(_location(router).path, '/login');
      _warm(tester, 'FRIEND2026');
      await _frames(tester);
      expect(_location(router).path, '/ref/FRIEND2026');
      expect(find.byType(ReferralLandingPage), findsOneWidget);
    } finally {
      await _close(tester);
    }
  });
}
