import 'dart:convert';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:flutter/material.dart';

import 'package:intercity_admin/core/services/panel_native_push.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final push = PanelNativePush.instance;
  await push.initialize();
  final token = await push.token();
  if (token == null) throw StateError('The emulator did not obtain a token');
  await File('${Directory.systemTemp.path}/panel-fcm-probe.json').writeAsString(
    jsonEncode({'token': token, 'appId': Firebase.app().options.appId}),
    flush: true,
  );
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
}
