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
}
