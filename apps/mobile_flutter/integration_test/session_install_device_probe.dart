// Entrypoint for hosted native lifecycle verification only. The standard
// Flutter integration-test runner uninstalls the tested app after each run;
// this standalone debug probe lets the host explicitly preserve/delete it.
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';

const _access = 'isolated-device-test-access-not-a-real-jwt';
const _refresh = 'isolated-device-test-refresh-not-a-real-jwt';
const _channel = MethodChannel('intercity/session_install');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  String state = 'FAIL';
  String marker = '';
  try {
    await ApiClient.init();
    final currentMarker = await _channel.invokeMethod<String>('marker');
    if (currentMarker == null || currentMarker.isEmpty) {
      throw StateError('Native install marker unavailable');
    }
    marker = currentMarker;

    // No production or external HTTP request. These values are synthetic,
    // stored/read through exactly the same native auth persistence.
    final api = ApiClient(baseUrl: 'https://session.qa.invalid/api');
    final store = SecureApiTokenStore();
    final access = await api.getAccessToken();
    final refresh = await store.read(AppConstants.refreshTokenKey);
    if (access == null && refresh == null) {
      await api.setTokens(_access, _refresh);
      if (await api.getAccessToken() != _access ||
          await store.read(AppConstants.refreshTokenKey) != _refresh) {
        throw StateError('Native session storage did not persist the fixture');
      }
      state = 'EMPTY_AND_SEEDED';
    } else if (access == _access && refresh == _refresh) {
      state = 'RETAINED';
    } else {
      throw StateError('Unexpected or incomplete credential pair');
    }
  } catch (error) {
    // Do not print credentials. The host treats FAIL/absence as a failure,
    // and compares the observed state against the expected lifecycle step.
    debugPrint('INTERCITY_SESSION_QA_ERROR: ${error.runtimeType}: $error');
  }
  runApp(Directionality(
    textDirection: TextDirection.ltr,
    child: Center(child: Text('Session QA: $state')),
  ));
  debugPrint('INTERCITY_SESSION_QA_RESULT:$state:$marker');
}
