import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:path_provider/path_provider.dart';

import 'package:intercity_admin/core/services/panel_native_push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final push = PanelNativePush.instance;
  runApp(MaterialApp(
    home: Scaffold(
      body: Center(
        child: ValueListenableBuilder<String?>(
          valueListenable: push.opened,
          builder: (_, route, __) => Text(route ?? 'FCM probe ready'),
        ),
      ),
    ),
  ));
  try {
    await push.initialize().timeout(const Duration(seconds: 45));
    final token = await FirebaseMessaging.instance
        .getToken()
        .timeout(const Duration(seconds: 55));
    if (token == null) throw StateError('FCM returned no token');
    final support = await getApplicationSupportDirectory();
    await File('${support.path}/panel-fcm-probe.json').writeAsString(
      jsonEncode({'token': token, 'appId': Firebase.app().options.appId}),
      flush: true,
    );
    debugPrint('PANEL_FCM_PROBE_READY');
  } on FirebaseException catch (error) {
    debugPrint('PANEL_FCM_PROBE_FAILURE firebase:${error.code}');
  } catch (error) {
    debugPrint('PANEL_FCM_PROBE_FAILURE ${error.runtimeType}');
  }
}
