import 'package:url_launcher/url_launcher.dart';
import 'package:dio/dio.dart';
import '../../../core/api/api_client.dart';

Future<Map> providerSignIn(ApiClient api, String provider,
    {String? password,
    required bool Function() active,
    Future<bool> Function(Uri)? openProvider,
    Future<void> Function(Duration)? wait,
    DateTime Function()? clock}) async {
  final now = clock ?? DateTime.now;
  final mode = password == null ? 'provider' : 'link';
  final start = await api
      .post('/auth/recovery/$mode/start', data: {'provider': provider});
  final url = Uri.parse(start.data['url'] as String);
  if (url.scheme != 'https' ||
      url.userInfo.isNotEmpty ||
      (url.hasPort && url.port != 443) ||
      !{'accounts.google.com', 'appleid.apple.com'}.contains(url.host)) {
    throw StateError('Недопустимый адрес входа');
  }
  final opened = openProvider != null
      ? await openProvider(url)
      : await launchUrl(url,
          mode: LaunchMode.externalApplication, webOnlyWindowName: '_blank');
  if (!opened) {
    throw StateError('Не удалось открыть сервис входа');
  }
  final expiresAt =
      DateTime.tryParse(start.data['expiresAt']?.toString() ?? '') ??
          now().add(const Duration(minutes: 5));
  while (now().isBefore(expiresAt) && active()) {
    await (wait ?? Future<void>.delayed)(const Duration(seconds: 3));
    if (!now().isBefore(expiresAt)) break;
    if (!active()) break;
    Response<dynamic> reply;
    try {
      reply = await api.post('/auth/recovery/$mode/verify', data: {
        'provider': provider,
        'nonce': start.data['nonce'],
        'ticket': start.data['ticket'],
        if (password != null) 'password': password,
      });
    } on DioException catch (e) {
      if ([
            DioExceptionType.connectionError,
            DioExceptionType.connectionTimeout,
            DioExceptionType.receiveTimeout,
            DioExceptionType.sendTimeout
          ].contains(e.type) ||
          [502, 503, 504].contains(e.response?.statusCode)) {
        continue;
      }
      rethrow;
    }
    if (!active()) throw StateError('Подтверждение отменено');
    if (reply.data['pending'] != true) return reply.data as Map;
  }
  throw StateError(
      active() ? 'Время подтверждения истекло' : 'Подтверждение отменено');
}
