import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

const _bankApps = MethodChannel('intercity/bank_apps');
final _kaspiTransfers = Uri.https('kaspi.kz', '/transfers');

Future<bool> openKaspiApp() async {
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      if (await _bankApps.invokeMethod<bool>('openKaspi') == true) return true;
    } on MissingPluginException {
      // Older Android runners can still use the bank's official link.
    } on PlatformException {
      // Continue to the official transfer link if the app cannot be started.
    }
  }

  try {
    return await launchUrl(
      _kaspiTransfers,
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: '_self',
    );
  } on PlatformException {
    return false;
  }
}
