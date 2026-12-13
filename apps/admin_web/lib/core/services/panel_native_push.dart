import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

typedef TokenOperation = Future<void> Function(String token);

class PanelNativePush {
  static final PanelNativePush instance = PanelNativePush._();

  PanelNativePush._();

  final opened = ValueNotifier<String?>(null);
  final foreground = ValueNotifier<RemoteMessage?>(null);
  FirebaseMessaging? _messaging;
  TokenOperation? _register;
  String? _token;
  int _registration = 0;
  Future<void>? _initializing;

  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  Future<void> initialize() => _initializing ??= _initialize();

  Future<void> _initialize() async {
    if (!supported) return;
    try {
      await Firebase.initializeApp();
      final messaging = FirebaseMessaging.instance;
      _messaging = messaging;
      FirebaseMessaging.onMessageOpenedApp.listen(_open);
      FirebaseMessaging.onMessage.listen((message) {
        foreground.value = message;
      });
      messaging.onTokenRefresh.listen((token) async {
        try {
          await _registerToken(token, _registration);
        } catch (_) {
          // A restored session or the next token update retries registration.
        }
      });
      final initial = await messaging.getInitialMessage();
      if (initial != null) _open(initial);
    } catch (_) {
      // A device without Google Play Services can still use the panel.
    }
  }

  void _open(RemoteMessage message) {
    final route = message.data['route'];
    if (route is String && route.startsWith('/')) opened.value = route;
  }

  Future<String?> token({bool requestPermission = false}) async {
    await initialize();
    final messaging = _messaging;
    if (messaging == null) return null;
    final settings = requestPermission
        ? await messaging.requestPermission()
        : await messaging.getNotificationSettings();
    if (settings.authorizationStatus != AuthorizationStatus.authorized &&
        settings.authorizationStatus != AuthorizationStatus.provisional) {
      return null;
    }
    return messaging.getToken();
  }

  Future<void> register(TokenOperation operation,
      {bool requestPermission = false}) async {
    final generation = ++_registration;
    _register = operation;
    final value = await token(requestPermission: requestPermission);
    if (value != null) await _registerToken(value, generation);
  }

  Future<void> _registerToken(String token, int generation) async {
    if (generation != _registration || _register == null) return;
    await _register!(token);
    if (generation == _registration) _token = token;
  }

  Future<void> unregister(TokenOperation operation) async {
    _registration++;
    _register = null;
    final value = _token ?? await _messaging?.getToken();
    _token = null;
    if (value != null) {
      try {
        await operation(value);
      } finally {
        await _messaging?.deleteToken();
      }
    }
  }
}
