import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('intercity/session_install');
  late String marker;

  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    marker = 'installation-a';
    FlutterSecureStorage.setMockInitialValues({});
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (_) async => marker);
  });

  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
    debugDefaultTargetPlatformOverride = null;
  });

  test('same installation survives process restart, deleted app does not', () async {
    await ApiClient.init();
    await ApiClient().setTokens('access-a','refresh-a');
    await ApiClient.init();
    expect(await ApiClient().getAccessToken(),'access-a');

    // Keychain still holds the prior credentials, but the app container has
    // a new marker after simulated deletion/reinstallation.
    marker = 'installation-b';
    await ApiClient.init();
    expect(await ApiClient().getAccessToken(),isNull);
    expect(await SecureApiTokenStore().read(AppConstants.refreshTokenKey),isNull);
  });

  test('first update migrates a pre-marker existing account', () async {
    FlutterSecureStorage.setMockInitialValues({
      AppConstants.accessTokenKey:'legacy-access',
      AppConstants.refreshTokenKey:'legacy-refresh',
    });
    await ApiClient.init();
    expect(await ApiClient().getAccessToken(),'legacy-access');
    expect(await SecureApiTokenStore().read(AppConstants.refreshTokenKey),'legacy-refresh');
  });
}
