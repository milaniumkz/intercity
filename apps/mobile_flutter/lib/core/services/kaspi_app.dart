import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

Future<bool> openKaspiHomepage() async {
  try {
    return await launchUrl(
      Uri.https('kaspi.kz'),
      mode: LaunchMode.externalApplication,
      webOnlyWindowName: '_self',
    );
  } on PlatformException {
    return false;
  }
}
