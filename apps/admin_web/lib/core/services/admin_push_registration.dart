import 'dart:convert';

import '../api/admin_api_client.dart';
import 'identity_push.dart';
import 'panel_native_push.dart';

class AdminPushRegistration {
  static Future<void> requestPermissionOnSignIn() async {
    try {
      await IdentityPush.permission();
    } catch (_) {
      // A browser without push support must still allow sign-in.
    }
  }

  static Future<void> restore({bool requestNativePermission = false}) async {
    if (PanelNativePush.instance.supported) {
      try {
        final api = AdminApiClient.instance;
        if (api is AdminApiClient && await api.hasSavedSession()) {
          await PanelNativePush.instance.register(
            (token) async {
              await api
                  .post('/admin/attention/native-push', data: {'token': token});
            },
            requestPermission: requestNativePermission,
          );
        }
      } catch (_) {
        // Push registration does not block access to the panel.
      }
      return;
    }
    try {
      final client = AdminApiClient.instance;
      if (client is! AdminApiClient ||
          !IdentityPush.granted ||
          !await client.hasSavedSession()) {
        return;
      }
      final response = await client.get('/admin/attention/push-key');
      final key = response.data['publicKey'] as String;
      final subscription = jsonDecode(await IdentityPush.subscribe(key));
      await client.post('/admin/attention/push-subscribe', data: subscription);
    } catch (_) {
      // Keep the admin panel usable and retry on the next visit or sign-in.
    }
  }

  static Future<void> dropNativeSubscription() async {
    if (!PanelNativePush.instance.supported) return;
    try {
      await PanelNativePush.instance.unregister((token) async {
        await AdminApiClient.instance.post('/admin/attention/native-push',
            data: {'token': token, 'enabled': false});
      });
    } catch (_) {
      // Sign-out still clears the local session.
    }
  }
}
