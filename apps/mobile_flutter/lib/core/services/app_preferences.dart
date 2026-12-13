import 'dart:convert';
import '../constants/app_constants.dart';
import 'secure_store.dart';

class AppPreferences {
  static final SecureStore _storage =
      createSecureStore(namespace: AppConstants.secureStoreNamespace);

  static Future<bool> claimPaymentFallbackNotice(String key) async {
    const storageKey = 'payment_fallback_notices';
    final stored = await _storage.read(storageKey);
    final seen = stored == null
        ? <String>[]
        : (jsonDecode(stored) as List).cast<String>();
    if (seen.contains(key)) return false;
    seen.add(key);
    if (seen.length > 40) seen.removeAt(0);
    await _storage.write(storageKey, jsonEncode(seen));
    return true;
  }

  static Future<bool> claimIntercityOfferAlert(
      String driverId, String orderId) async {
    final key = 'driver_intercity_alerts:$driverId';
    final stored = await _storage.read(key);
    final seen = stored == null
        ? <String>[]
        : (jsonDecode(stored) as List).cast<String>();
    if (seen.contains(orderId)) return false;
    seen.add(orderId);
    if (seen.length > 200) seen.removeAt(0);
    await _storage.write(key, jsonEncode(seen));
    return true;
  }

  static Future<bool> claimDailyBonusNotice(
      String driverId, String day, String currency) async {
    final key = 'driver_daily_bonus_notice:$driverId:$currency';
    if (await _storage.read(key) == day) return false;
    await _storage.write(key, day);
    return true;
  }

  static const _appModeUserKey = 'app_mode_user_id';

  static Future<void> setAppModeUser(String userId) async {
    if (userId.isEmpty) return;
    if (await _storage.read(_appModeUserKey) == null) {
      final legacyMode = await _storage.read(AppConstants.lastAppModeKey);
      if (legacyMode != null) {
        await _storage.write(
            '${AppConstants.lastAppModeKey}:$userId', legacyMode);
        await _storage.delete(AppConstants.lastAppModeKey);
      }
    }
    await _storage.write(_appModeUserKey, userId);
  }

  static Future<void> setLastAppMode(String mode) async {
    final userId = await _storage.read(_appModeUserKey);
    final key = userId == null
        ? AppConstants.lastAppModeKey
        : '${AppConstants.lastAppModeKey}:$userId';
    await _storage.write(key, mode);
  }

  static Future<String?> getLastAppMode() async {
    final userId = await _storage.read(_appModeUserKey);
    final key = userId == null
        ? AppConstants.lastAppModeKey
        : '${AppConstants.lastAppModeKey}:$userId';
    return _storage.read(key);
  }

  static Future<void> clearLastAppMode() async {
    final userId = await _storage.read(_appModeUserKey);
    final key = userId == null
        ? AppConstants.lastAppModeKey
        : '${AppConstants.lastAppModeKey}:$userId';
    await _storage.delete(key);
  }

  static Future<void> clearDeletedAccountState() async {
    await clearLastAppMode();
    await _storage.delete(_appModeUserKey);
    await _storage.delete('payment_fallback_notices');
  }

  static Future<void> setThemeMode(String mode) {
    return _storage.write(AppConstants.themeKey, mode);
  }

  static Future<String?> getThemeMode() {
    return _storage.read(AppConstants.themeKey);
  }

  static Future<void> setLanguage(String language) {
    return _storage.write(AppConstants.languageKey, language);
  }

  static Future<String?> getLanguage() {
    return _storage.read(AppConstants.languageKey);
  }

  static Future<void> setLanguageExplicitSelection(bool selected) {
    return _storage.write(
      AppConstants.languageExplicitSelectionKey,
      selected ? '1' : '0',
    );
  }

  static Future<bool> getLanguageExplicitSelection() async {
    return (await _storage.read(AppConstants.languageExplicitSelectionKey)) ==
        '1';
  }

  static Future<void> setOrderCity(Map<String, dynamic> city) =>
      _storage.write('order_city_selection', jsonEncode(city));

  static Future<Map<String, dynamic>?> getOrderCity() async {
    final value = await _storage.read('order_city_selection');
    if (value == null) return null;
    try {
      return Map<String, dynamic>.from(jsonDecode(value) as Map);
    } catch (_) {
      return null;
    }
  }

  static Future<void> clearOrderCity() =>
      _storage.delete('order_city_selection');

  static Future<void> setCurrentCityId(String cityId) {
    return _storage.write(AppConstants.currentCityIdKey, cityId);
  }

  static Future<String?> getCurrentCityId() {
    return _storage.read(AppConstants.currentCityIdKey);
  }

  static Future<void> clearCurrentCityId() {
    return _storage.delete(AppConstants.currentCityIdKey);
  }

  static Future<void> setCurrentCityName(String cityName) {
    return _storage.write(AppConstants.currentCityNameKey, cityName);
  }

  static Future<String?> getCurrentCityName() {
    return _storage.read(AppConstants.currentCityNameKey);
  }

  static Future<void> clearCurrentCityName() {
    return _storage.delete(AppConstants.currentCityNameKey);
  }

  static Future<void> setOrderDraft(String draftJson) {
    return _storage.write(AppConstants.orderDraftKey, draftJson);
  }

  static Future<String?> getOrderDraft() {
    return _storage.read(AppConstants.orderDraftKey);
  }

  static Future<void> clearOrderDraft() {
    return _storage.delete(AppConstants.orderDraftKey);
  }

  static Future<void> setPendingReferralCode(String code) {
    return _storage.write(AppConstants.pendingReferralCodeKey, code);
  }

  static Future<String?> getPendingReferralCode() {
    return _storage.read(AppConstants.pendingReferralCodeKey);
  }

  static Future<void> clearPendingReferralCode() {
    return _storage.delete(AppConstants.pendingReferralCodeKey);
  }
}
