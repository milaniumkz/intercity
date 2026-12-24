import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:intercity_mobile/core/api/api_client.dart';
import 'package:intercity_mobile/core/constants/app_constants.dart';

const _mode = String.fromEnvironment('SESSION_INSTALL_QA_MODE');
const _access = 'isolated-device-test-access-not-a-real-jwt';
const _refresh = 'isolated-device-test-refresh-not-a-real-jwt';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('native app install session lifecycle: $_mode', (tester) async {
    await tester.runAsync(() async {
      await ApiClient.init();
      // No server requests are issued. Only the real native storage/marker.
      final api = ApiClient(baseUrl: 'https://session.qa.invalid/api');
      final store = SecureApiTokenStore();
      if (_mode == 'retain') {
        expect(await api.getAccessToken(), _access);
        expect(await store.read(AppConstants.refreshTokenKey), _refresh);
      } else if (_mode == 'seed' || _mode == 'clean-and-seed' || _mode == 'clean') {
        expect(await api.getAccessToken(), isNull);
        expect(await store.read(AppConstants.refreshTokenKey), isNull);
        if (_mode != 'clean') {
          await api.setTokens(_access, _refresh);
          expect(await api.getAccessToken(), _access);
          expect(await store.read(AppConstants.refreshTokenKey), _refresh);
        }
      } else {
        fail('SESSION_INSTALL_QA_MODE must be explicitly configured');
      }
    });
  });
}
