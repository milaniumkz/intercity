import 'package:flutter/foundation.dart';
import 'package:intercity_shared/intercity_shared.dart';

final appUiSettings = ValueNotifier<Map<String, dynamic>>(const {});

bool updateAppUiSettings(dynamic value) {
  if (value is! Map) return false;
  final next = Map<String, dynamic>.from(value);
  if (mapEquals(appUiSettings.value, next)) return false;
  appUiSettings.value = next;
  return true;
}

String appUiText(String key) {
  final value = appUiSettings.value[key];
  return value is String && value.trim().isNotEmpty
      ? value.trim()
      : appUiTextDefaults[key]!;
}

double get appAddressMapZoom {
  final value = appUiSettings.value['addressMapZoom'];
  return value is num && value >= 12 && value <= 17
      ? value.toDouble()
      : defaultAddressMapZoom;
}

bool appBookingEnabled(String key) => appUiSettings.value[key] != false;
