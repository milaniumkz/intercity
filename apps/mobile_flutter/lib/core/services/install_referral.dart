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

/// Only links belonging to this app can become invitations. Other clipboard
/// contents are neither retained nor sent to the API.
String? referralFromClipboard(String raw) {
  if (raw.length > 2048) return null;
  final uri = Uri.tryParse(raw.trim());
  if (uri == null ||
      uri.scheme != 'https' ||
      uri.host != Uri.parse(AppConstants.publicWebUrl).host ||
      uri.hasPort ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  final path =
      uri.fragment.isEmpty ? uri.path : Uri.tryParse(uri.fragment)?.path;
  final code =
      RegExp(r'^/ref/([A-Za-z0-9]{1,64})/?$').firstMatch(path ?? '')?.group(1);
  return code?.toUpperCase();
}

class InstallReferral {
  static const channel = MethodChannel('intercity/install_referrer');
  static const _consumedKey = 'install_referral_consumed';
  static const _iosCheckedKey = 'ios_install_invitation_checked';
  static Future<void>? _running;

  static Future<void> copyThenOpenStore(
      String code, Future<void> Function() openStore) async {
    if (!RegExp(r'^[A-Za-z0-9]{1,64}$').hasMatch(code)) {
      throw ArgumentError('Invalid invitation code');
    }
    final base = AppConstants.publicWebUrl.replaceAll(RegExp(r'/+$'), '');
    await Clipboard.setData(
        ClipboardData(text: '$base/#/ref/${code.toUpperCase()}'));
    await openStore();
  }

  static Future<void> restore() =>
      _running ??= _restore().whenComplete(() => _running = null);

  static Future<void> _restore() async {
    if (kIsWeb ||
        ![TargetPlatform.android, TargetPlatform.iOS]
            .contains(defaultTargetPlatform)) {
      return;
    }
    try {
      final storage =
          createSecureStore(namespace: AppConstants.secureStoreNamespace);
      final ios = defaultTargetPlatform == TargetPlatform.iOS;
      final checkedKey = ios ? _iosCheckedKey : _consumedKey;
      if (await storage.read(checkedKey) == '1') return;
      // An existing account must never acquire a new inviter after an update.
      if ((await storage.read(AppConstants.accessTokenKey) ?? '').isNotEmpty) {
        await storage.write(checkedKey, '1');
        return;
      }
      if (ios) {
        // Pattern detection does not read clipboard contents or prompt. The
        // subsequent paste is protected by the user's native iOS permission.
        final candidate = await channel
            .invokeMethod<bool>('hasURLCandidate')
            .timeout(const Duration(seconds: 5));
        await storage.write(checkedKey, '1');
        if (candidate == true &&
            (await AppPreferences.getPendingReferralCode() ?? '').isEmpty) {
          await pasteInvitation();
        }
        return;
      }
      final raw = await channel
          .invokeMethod<String>('read')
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

  /// Also exposed as an explicit retry button if paste permission was denied
  /// or another item replaced the invitation during installation.
  static Future<String?> pasteInvitation() async {
    if (kIsWeb) return null;
    try {
      final storage =
          createSecureStore(namespace: AppConstants.secureStoreNamespace);
      if ((await storage.read(AppConstants.accessTokenKey) ?? '').isNotEmpty) {
        return null;
      }
      final data = await Clipboard.getData(Clipboard.kTextPlain);
      final code = referralFromClipboard(data?.text ?? '');
      if (code != null) await AppPreferences.setPendingReferralCode(code);
      return code;
    } catch (_) {
      return null;
    }
  }
}
