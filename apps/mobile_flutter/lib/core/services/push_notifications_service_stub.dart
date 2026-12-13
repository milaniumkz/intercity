import 'dart:async';
import 'driver_offer_launch.dart';

class PushNotificationsService {
  PushNotificationsService._();

  static final PushNotificationsService instance = PushNotificationsService._();

  Stream<Map<String, dynamic>> get onNotificationPayload =>
      const Stream<Map<String, dynamic>>.empty();

  Future<DriverOfferLaunch?> takeInitialDriverOffer() async => null;

  Future<void> init() async {}

  Future<void> enableDriverNotifications() async {}

  Future<void> syncTokenIfAuthorized() async {}

  Future<void> cancelDriverOfferNotification(String orderId) async {}

  Future<void> showDriverOfferNotification({
    required String orderId,
    required String fromAddress,
    required String toAddress,
    int? secondsLeft,
    int? notificationId,
  }) async {}

  Future<void> showOrderStatusNotification({
    required String orderId,
    required String title,
    required String body,
    int? notificationId,
    Map<String, dynamic>? data,
  }) async {}
}
