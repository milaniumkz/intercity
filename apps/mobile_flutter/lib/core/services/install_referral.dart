import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../constants/app_constants.dart';
import '../utils/referral_code.dart';
import 'app_preferences.dart';
import 'secure_store.dart';

/// Read only explicit InterCity referral parameters, never organic UTM values.
String? referralFromInstall(String raw) {
  try {
    final query = Uri.splitQueryString(raw);
    final value = query['ref'] ?? query['referral'] ?? query['referralCode'];
    if (value == null || !RegExp(r'^[A-Za-z0-9]{1,64}$').hasMatch(value)) {
      return null;
    }
    return normalizeReferralCode(value);
  } on FormatException {
    return null;
  } on ArgumentError {
    return null;
  }
}

class InstallReferral {
  static const channel = MethodChannel('intercity/install_referrer');
  static const _consumedKey = 'install_referral_consumed';

  static Future<void> restore() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    try {
      final storage =
          createSecureStore(namespace: AppConstants.secureStoreNamespace);
      if (await storage.read(_consumedKey) == '1') return;
      // An existing account must never acquire a new inviter after an update.
      if ((await storage.read(AppConstants.accessTokenKey) ?? '').isNotEmpty) {
        await storage.write(_consumedKey, '1');
        return;
      }
      final raw = await channel.invokeMethod<String>('read')
          .timeout(const Duration(seconds: 5));
      final code = referralFromInstall(raw ?? '');
      if (code != null &&
          (await AppPreferences.getPendingReferralCode() ?? '').isEmpty) {
        await AppPreferences.setPendingReferralCode(code);
      }
      await storage.write(_consumedKey, '1');
    } catch (_) {
      // Retry transient Play/storage failures before registration, without
      // preventing normal startup or erasing an existing invitation.
    }
  }
}
