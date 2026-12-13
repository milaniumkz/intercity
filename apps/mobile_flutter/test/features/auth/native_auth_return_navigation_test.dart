import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';
import 'package:intercity_mobile/core/services/auth_return.dart';
import 'package:intercity_mobile/features/auth/screens/forgot_password_screen.dart';
import 'package:intercity_mobile/features/auth/screens/linked_accounts_page.dart';
import 'package:intercity_mobile/main.dart';

const _token = 'synthetic-intercity-access-token';
const _storage = FlutterSecureStorage();
const _referralChannel = MethodChannel('intercity/referral_links');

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
  messenger.setMockMethodCallHandler(_referralChannel, (call) async => null);
  messenger.setMockMethodCallHandler(AuthReturn.channel, (call) async {
    expect(call.method, 'getInitialReturn');
    return initial;
  });
  addTearDown(
      () => messenger.setMockMethodCallHandler(AuthReturn.channel, null));
  addTearDown(() => messenger.setMockMethodCallHandler(_referralChannel, null));
  await tester.pumpWidget(const ProviderScope(child: IntercityApp()));
  await tester.pumpAndSettle();
  expect(tester.binding.hasScheduledFrame, isFalse);
  return tester.widget<MaterialApp>(find.byType(MaterialApp)).routerConfig!
      as GoRouter;
}

String _path(GoRouter router) =>
    router.routerDelegate.currentConfiguration.uri.path;

Future<void> _fromPlatform(
  WidgetTester tester,
  Object? mode, {
  String method = 'onReturn',
}) async {
  // Deliver the exact native message. Do not pump a synthetic frame here:
  // it would mask a callback that failed to schedule one on an idle app.
  // ignore: deprecated_member_use
  await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
    AuthReturn.channel.name,
    const StandardMethodCodec().encodeMethodCall(MethodCall(method, mode)),
    (_) {},
  );
  await tester.idle();
}

Future<void> _close(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox.shrink());
  await tester.pump(const Duration(seconds: 30));
  debugDefaultTargetPlatformOverride = null;
}

void main() {
  for (final platform in [TargetPlatform.iOS, TargetPlatform.android]) {
    testWidgets('idle ${platform.name} recovery return requests its own frame',
        (tester) async {
      final router = await _open(tester, platform: platform);
      try {
        expect(_path(router), '/login');
        await _fromPlatform(tester, 'recover');
        expect(tester.binding.hasScheduledFrame, isTrue);
        await tester.pumpAndSettle();
        expect(_path(router), '/forgot-password');
        expect(find.byType(ForgotPasswordScreen), findsOneWidget);
      } finally {
        await _close(tester);
      }
    });
  }

  testWidgets('idle signed-in iOS link return requests a frame and keeps token',
      (tester) async {
    final router = await _open(tester, platform: TargetPlatform.iOS);
    try {
      await _storage.write(key: AppConstants.accessTokenKey, value: _token);
      await tester.idle();
      expect(tester.binding.hasScheduledFrame, isFalse);
      await _fromPlatform(tester, 'link');
      expect(tester.binding.hasScheduledFrame, isTrue);
      await tester.pumpAndSettle();
      expect(_path(router), '/linked-accounts');
      expect(find.byType(LinkedAccountsPage), findsOneWidget);
      expect(await _storage.read(key: AppConstants.accessTokenKey), _token);
    } finally {
      await _close(tester);
    }
  });

  testWidgets('cold recovery hint at launch still routes correctly',
      (tester) async {
    final router =
        await _open(tester, platform: TargetPlatform.iOS, initial: 'recover');
    try {
      expect(_path(router), '/forgot-password');
      expect(find.byType(ForgotPasswordScreen), findsOneWidget);
    } finally {
      await _close(tester);
    }
  });

  testWidgets('invalid hints and unknown actions do not navigate or pump',
      (tester) async {
    final router = await _open(tester, platform: TargetPlatform.iOS);
    try {
      await _fromPlatform(tester, 'recover', method: 'other');
      await _fromPlatform(tester, {'flow': 'recover'});
      await _fromPlatform(tester, '/linked-accounts');
      expect(tester.binding.hasScheduledFrame, isFalse);
      expect(_path(router), '/login');
    } finally {
      await _close(tester);
    }
  });
}
