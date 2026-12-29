import 'chat_message_notices.dart';
import 'dart:async';
import 'dart:io';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

import '../api/api_client.dart';
import 'driver_offer_launch.dart';
import 'push_notification_payloads.dart';
import 'push_token_registration.dart';
import 'trip_status_sound.dart';

@pragma('vm:entry-point')
Future<void> firebaseMessagingBackgroundHandler(RemoteMessage message) async {
  try {
    await _initializeFirebaseForSupportedNativePlatform();
  } catch (_) {
    // Firebase may already be initialized or config may be absent.
  }
}

@pragma('vm:entry-point')
void onDidReceiveBackgroundNotificationResponse(NotificationResponse response) {
  // Intentionally empty: this callback just enables notification actions/taps
  // for terminated/background states on Android.
}

class PushNotificationsService {
  static const _tripStatusForegroundDetails = NotificationDetails(
    iOS: DarwinNotificationDetails(presentSound: false),
    android: AndroidNotificationDetails(
      'intercity_trip_status_foreground',
      'Статусы поездки в приложении',
      importance: Importance.high,
      priority: Priority.high,
      playSound: false,
    ),
  );

  final Set<String> _shownTripNotices = {};
  bool _firstTripNotice(String id, String title) {
    if (!_shownTripNotices.add('$id:$title')) return false;
    if (_shownTripNotices.length > 200) {
      _shownTripNotices.remove(_shownTripNotices.first);
    }
    return true;
  }

  PushNotificationsService._();

  static final PushNotificationsService instance = PushNotificationsService._();

  final FlutterLocalNotificationsPlugin _localNotifications =
      FlutterLocalNotificationsPlugin();
  final StreamController<Map<String, dynamic>> _payloadStreamController =
      StreamController<Map<String, dynamic>>.broadcast();

  bool _initialized = false;
  bool _firebaseReady = false;
  late final _registration = PushTokenRegistration(
    session: ApiClient.sharedSessionSignals,
    canRegister: _canRegisterPush,
    send: (token, platform, generation) => ApiClient().registerPushToken(
        token: token, platform: platform, generation: generation),
  );
  Future<void>? _firebaseInitialization;
  late final _initialDriverOffers = InitialDriverOfferReader(
    readLocal: _readLocalLaunchPayload,
    readRemote: _readRemoteLaunchPayload,
  );

  Future<void> _ensureFirebase() =>
      _firebaseInitialization ??= _initializeFirebaseForSupportedNativePlatform();

  Future<DriverOfferLaunch?> takeInitialDriverOffer() {
    if (!Platform.isAndroid && !Platform.isIOS) return Future.value(null);
    return _initialDriverOffers.take();
  }

  Future<Map<String, dynamic>?> _readLocalLaunchPayload() async {
    final launch = await _localNotifications.getNotificationAppLaunchDetails();
    final response = launch?.notificationResponse;
    if (launch?.didNotificationLaunchApp != true ||
        response?.notificationResponseType !=
            NotificationResponseType.selectedNotification) {
      return null;
    }
    return decodePushPayload(response?.payload);
  }

  Future<Map<String, dynamic>?> _readRemoteLaunchPayload() async {
    await _ensureFirebase();
    final message = await FirebaseMessaging.instance.getInitialMessage();
    return message == null ? null : Map<String, dynamic>.from(message.data);
  }

  Stream<Map<String, dynamic>> get onNotificationPayload =>
      _payloadStreamController.stream;

  Future<void> init() async {
    if (_initialized) return;
    _initialized = true;
    await _initLocalNotifications();

    try {
      await _ensureFirebase();
      _firebaseReady = true;
    } catch (_) {
      // Missing google-services.json / plist or Firebase setup not finished.
      _firebaseReady = false;
      return;
    }

    FirebaseMessaging.onBackgroundMessage(firebaseMessagingBackgroundHandler);

    final messaging = FirebaseMessaging.instance;
    FirebaseMessaging.onMessage.listen(_onForegroundMessage);
    FirebaseMessaging.onMessageOpenedApp.listen((message) {
      _payloadStreamController.add(Map<String, dynamic>.from(message.data));
    });
    FirebaseMessaging.instance.onTokenRefresh.listen((token) async {
      final generation = ApiClient.sharedSessionSignals.generation;
      await _sendTokenToBackend(token, generation);
    });
    await messaging.requestPermission(alert: true, badge: true, sound: true);
    await messaging.setAutoInitEnabled(true);
    await syncTokenIfAuthorized();
  }

  Future<void> enableDriverNotifications() async {
    if (!_firebaseReady) return;
    await FirebaseMessaging.instance
        .requestPermission(alert: true, badge: true, sound: true);
    await syncTokenIfAuthorized();
  }

  Future<void> syncTokenIfAuthorized() async {
    if (!_firebaseReady) return;
    final generation = ApiClient.sharedSessionSignals.generation;
    try {
      final messaging = FirebaseMessaging.instance;
      final settings = await messaging.getNotificationSettings();
      if (settings.authorizationStatus != AuthorizationStatus.authorized &&
          settings.authorizationStatus != AuthorizationStatus.provisional) {
        return;
      }
      if (Platform.isIOS && await messaging.getAPNSToken() == null) return;
      final token = await messaging.getToken();
      if (token != null && token.isNotEmpty) {
        await _sendTokenToBackend(token, generation);
      }
    } catch (_) {
      // Optional: app should work even if FCM token sync fails
    }
  }

  Future<void> _initLocalNotifications() async {
    const androidSettings =
        AndroidInitializationSettings('@mipmap/ic_launcher');
    const initSettings = InitializationSettings(
        android: androidSettings,
        iOS: DarwinInitializationSettings(
          requestAlertPermission: false,
          requestBadgePermission: false,
          requestSoundPermission: false,
        ));
    await _localNotifications.initialize(
      initSettings,
      onDidReceiveNotificationResponse: _onDidReceiveNotificationResponse,
      onDidReceiveBackgroundNotificationResponse:
          onDidReceiveBackgroundNotificationResponse,
    );

    const androidChannel = AndroidNotificationChannel(
      'intercity_default_channel',
      'INTERCITY уведомления',
      description: 'Заказы, статусы, сообщения сервиса',
      importance: Importance.max,
    );

    const driverChannel = AndroidNotificationChannel(
      'intercity_driver_offers_v2',
      'Новые заказы водителя',
      description: 'Звуковой сигнал новых предложений заказа',
      importance: Importance.max,
      playSound: true,
      sound: RawResourceAndroidNotificationSound('intercity_order'),
      enableVibration: true,
      audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
    );
    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(const AndroidNotificationChannel(
          'intercity_trip_status_v1',
          'Статусы поездки',
          importance: Importance.high,
          sound: RawResourceAndroidNotificationSound('intercity_status'),
        ));

    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(driverChannel);

    await _localNotifications
        .resolvePlatformSpecificImplementation<
            AndroidFlutterLocalNotificationsPlugin>()
        ?.createNotificationChannel(androidChannel);
  }

  Future<void> _onForegroundMessage(RemoteMessage message) async {
    if (message.data['type'] == 'chat_message') {
      await ChatMessageNotices.shared
          .notify(Map<String, dynamic>.from(message.data));
      return;
    }
    final tripId = message.data['orderId']?.toString();
    final tripStatus =
        ['order_status', 'passenger_leaving'].contains(message.data['type']);
    final status = message.data['type'] == 'passenger_leaving'
        ? 'passenger_leaving'
        : message.data['status']?.toString();
    if (tripStatus && tripId != null && status != null) {
      unawaited(TripStatusSound.playOnce(tripId, status));
    }
    _payloadStreamController.add(Map<String, dynamic>.from(message.data));
    final notification = message.notification;
    if (notification == null) return;
    if (tripId != null &&
        tripStatus &&
        !_firstTripNotice(tripId, notification.title ?? 'INTERCITY')) {
      return;
    }
    await _localNotifications.show(
      notification.hashCode,
      notification.title ?? 'INTERCITY',
      notification.body ?? '',
      tripStatus
          ? _tripStatusForegroundDetails
          : const NotificationDetails(
              iOS: DarwinNotificationDetails(presentSound: true),
              android: AndroidNotificationDetails(
                'intercity_default_channel',
                'INTERCITY уведомления',
                channelDescription: 'Заказы, статусы, сообщения сервиса',
                importance: Importance.max,
                priority: Priority.high,
              ),
            ),
      payload: encodePushPayload(Map<String, dynamic>.from(message.data)),
    );
  }

  Future<void> cancelDriverOfferNotification(String orderId) async {
    try {
      await _localNotifications.cancel(orderId.hashCode);
    } catch (_) {}
  }

  Future<void> showDriverOfferNotification({
    required String orderId,
    required String fromAddress,
    required String toAddress,
    int? secondsLeft,
    int? notificationId,
  }) async {
    final sec = (secondsLeft ?? 30).clamp(1, 3600);
    final payload =
        encodePushPayload(buildDriverOfferPayload(orderId: orderId));
    await _localNotifications.show(
      notificationId ?? orderId.hashCode,
      'Новый заказ',
      buildDriverOfferNotificationBody(
        fromAddress: fromAddress,
        toAddress: toAddress,
        secondsLeft: sec,
      ),
      NotificationDetails(
        iOS: const DarwinNotificationDetails(
            presentSound: true,
            sound: 'intercity_order.wav',
            interruptionLevel: InterruptionLevel.timeSensitive),
        android: AndroidNotificationDetails(
          'intercity_driver_offers_v2',
          'Новые заказы водителя',
          channelDescription: 'Заказы, статусы, сообщения сервиса',
          importance: Importance.max,
          priority: Priority.high,
          category: AndroidNotificationCategory.call,
          fullScreenIntent: true,
          ongoing: true,
          autoCancel: false,
          timeoutAfter: sec * 1000,
          onlyAlertOnce: false,
          playSound: true,
          sound: const RawResourceAndroidNotificationSound('intercity_order'),
          enableVibration: true,
          audioAttributesUsage: AudioAttributesUsage.notificationRingtone,
          ticker: 'Новый заказ для водителя',
        ),
      ),
      payload: payload,
    );
  }

  Future<void> showOrderStatusNotification({
    required String orderId,
    required String title,
    required String body,
    int? notificationId,
    Map<String, dynamic>? data,
  }) async {
    if (!_firstTripNotice(orderId, title)) return;
    await _localNotifications.show(
      notificationId ?? Object.hash(orderId, title),
      title,
      body,
      data?['type'] == 'chat_message'
          ? const NotificationDetails(
              iOS: DarwinNotificationDetails(presentSound: false),
              android: AndroidNotificationDetails(
                'intercity_chat_foreground',
                'INTERCITY уведомления',
                channelDescription: 'Заказы, статусы, сообщения сервиса',
                importance: Importance.max,
                priority: Priority.high,
                playSound: false,
              ),
            )
          : _tripStatusForegroundDetails,
      payload: encodePushPayload({
        'type': 'order_status',
        'orderId': orderId,
        ...?data,
      }),
    );
  }

  void _onDidReceiveNotificationResponse(NotificationResponse response) {
    final parsed = decodePushPayload(response.payload);
    if (parsed != null) {
      _payloadStreamController.add(parsed);
    }
  }

  Future<bool> _canRegisterPush() async {
    if (!_firebaseReady) return false;
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.getNotificationSettings();
    if (settings.authorizationStatus != AuthorizationStatus.authorized &&
        settings.authorizationStatus != AuthorizationStatus.provisional) {
      return false;
    }
    return !Platform.isIOS || await messaging.getAPNSToken() != null;
  }

  Future<void> _sendTokenToBackend(String token, int generation) async {
    await _registration.register(token, _platformName(), generation);
  }

  String _platformName() {
    if (kIsWeb) return 'WEB';
    if (Platform.isAndroid) return 'ANDROID';
    if (Platform.isIOS) return 'IOS';
    return 'UNKNOWN';
  }
}

Future<void> _initializeFirebaseForSupportedNativePlatform() {
  return Firebase.initializeApp();
}
