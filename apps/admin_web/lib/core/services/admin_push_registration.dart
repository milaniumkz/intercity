import 'dart:convert';

import '../api/admin_api_client.dart';
import 'identity_push.dart';

class AdminPushRegistration {
  static Future<void> requestPermissionOnSignIn() async {
    try {
      await IdentityPush.permission();
    } catch (_) {
      // A browser without push support must still allow sign-in.
    }
  }

  static Future<void> restore() async {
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
}
