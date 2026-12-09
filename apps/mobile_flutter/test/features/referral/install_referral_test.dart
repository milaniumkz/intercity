import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';
import 'package:intercity_mobile/core/services/app_preferences.dart';
import 'package:intercity_mobile/core/services/install_referral.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, null);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
  });
  test('only explicit valid referral parameters are accepted', () {
    expect(referralFromInstall('ref=invite42&utm_source=share'), 'INVITE42');
    expect(referralFromInstall('referralCode=abc123'), 'ABC123');
    for (final raw in [
      'utm_source=google-play',
      'ref=',
      'ref=ABC%2F123',
      'ref=%'
    ]) {
      expect(referralFromInstall(raw), isNull);
    }
  });
  test('installation referral survives until registration and is read once',
      () async {
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, (_) async {
      calls++;
      return 'ref=invite42';
    });
    await InstallReferral.restore();
    expect(await AppPreferences.getPendingReferralCode(), 'INVITE42');
    await AppPreferences.clearPendingReferralCode();
    await InstallReferral.restore();
    expect(calls, 1);
    expect(await AppPreferences.getPendingReferralCode(), isNull);
  });
  test('temporary Play failure retries without losing saved invitation',
      () async {
    var calls = 0;
    await AppPreferences.setPendingReferralCode('CURRENT');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, (_) async {
      if (++calls == 1) throw PlatformException(code: 'UNAVAILABLE');
      return 'ref=OLD';
    });
    await InstallReferral.restore();
    await InstallReferral.restore();
    expect(calls, 2);
    expect(await AppPreferences.getPendingReferralCode(), 'CURRENT');
  });
  test('existing account never acquires installation invitation', () async {
    FlutterSecureStorage.setMockInitialValues(
        {AppConstants.accessTokenKey: 'existing'});
    var calls = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, (_) async {
      calls++;
      return 'ref=OTHER';
    });
    await InstallReferral.restore();
    expect(calls, 0);
    expect(await AppPreferences.getPendingReferralCode(), isNull);
  });
  test('clipboard parser accepts only owned invitation URLs', () {
    expect(referralFromClipboard('${AppConstants.publicWebUrl}/ref/invite42'),
        'INVITE42');
    expect(referralFromClipboard('${AppConstants.publicWebUrl}/#/ref/invite42'),
        'INVITE42');
    for (final raw in [
      'a private password',
      'https://example.com/#/ref/INVITE42',
      '${AppConstants.publicWebUrl}.evil.example/#/ref/INVITE42',
      '${AppConstants.publicWebUrl}/#/ref/INVITE42/download',
      'http://intercity.89-207-255-27.sslip.io/#/ref/INVITE42'
    ]) {
      expect(referralFromClipboard(raw), isNull);
    }
  });
  test('store opens only after invitation copy succeeds', () async {
    final events = <String>[];
    var fail = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      expect(call.method, 'Clipboard.setData');
      if (fail) throw PlatformException(code: 'DENIED');
      expect((call.arguments as Map)['text'],
          '${AppConstants.publicWebUrl}/ref/INVITE42');
      events.add('saved');
      return null;
    });
    await InstallReferral.copyThenOpenStore('invite42', () async {
      events.add('store');
    });
    expect(events, ['saved', 'store']);
    events.clear();
    fail = true;
    await expectLater(
        InstallReferral.copyThenOpenStore('INVITE42', () async {
          events.add('store');
        }),
        throwsA(isA<PlatformException>()));
    expect(events, isEmpty);
  });
  test('iOS restores owned link once and preserves invitation until signup',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var reads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, (call) async {
      expect(call.method, 'hasURLCandidate');
      return true;
    });
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      expect(call.method, 'Clipboard.getData');
      reads++;
      return {'text': '${AppConstants.publicWebUrl}/#/ref/INVITE42'};
    });
    await InstallReferral.restore();
    expect(await AppPreferences.getPendingReferralCode(), 'INVITE42');
    await AppPreferences.clearPendingReferralCode();
    await InstallReferral.restore();
    expect(reads, 1);
    expect(await AppPreferences.getPendingReferralCode(), isNull);
  });
  test(
      'iOS denied paste is retryable from explicit action without blocking signup',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var deny = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, (_) async => true);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async {
      if (deny) throw PlatformException(code: 'DENIED');
      return {'text': '${AppConstants.publicWebUrl}/#/ref/INVITE42'};
    });
    await InstallReferral.restore();
    expect(await AppPreferences.getPendingReferralCode(), isNull);
    deny = false;
    expect(await InstallReferral.pasteInvitation(), 'INVITE42');
    expect(await AppPreferences.getPendingReferralCode(), 'INVITE42');
  });
  test('iOS does not read non-URL clipboard contents', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    var reads = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(InstallReferral.channel, (_) async => false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (_) async {
      reads++;
      return null;
    });
    await InstallReferral.restore();
    expect(reads, 0);
  });
}
