import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:intercity_shared/intercity_shared.dart';

class TechnicalApi {
  TechnicalApi()
      : _dio = Dio(BaseOptions(
          baseUrl: '${IntercityApiConfig.normalize(const String.fromEnvironment(
            IntercityApiConfig.envKey,
            defaultValue: IntercityApiConfig.safePlaceholderBaseUrl,
          ))}/technical',
          connectTimeout: const Duration(seconds: 15),
          receiveTimeout: const Duration(seconds: 25),
        ));

  static const _sessionKey = 'technical_session';
  final _storage = const FlutterSecureStorage();
  final Dio _dio;
  String? _session;

  Future<Map<String, dynamic>?> resume() async {
    _session = await _storage.read(key: _sessionKey);
    if (_session == null) return null;
    try {
      return Map<String, dynamic>.from(await get('/me') as Map);
    } on DioException catch (error) {
      if (error.response?.statusCode != 401) rethrow;
      await clear();
      return null;
    }
  }

  Future<Map<String, dynamic>> login(String phone, String password) async {
    final response = await _dio.post<dynamic>('/login',
        data: {'login': phone, 'password': password},
        options: Options(headers: {'X-Tech-Request': '1'}));
    final cookies = response.headers['set-cookie'] ?? const <String>[];
    final session = cookies
        .map((cookie) => cookie.split(';').first)
        .where((cookie) => cookie.startsWith('tech_session='))
        .firstOrNull;
    if (session == null) throw StateError('Сервер не открыл сеанс');
    await _storage.write(key: _sessionKey, value: session);
    _session = session;
    return Map<String, dynamic>.from(response.data as Map);
  }

  Options get _options => Options(headers: {
        if (_session != null) 'Cookie': _session,
        'X-Tech-Request': '1',
      });

  Future<dynamic> get(String path, {Map<String, dynamic>? query}) async =>
      (await _dio.get<dynamic>(path, queryParameters: query, options: _options))
          .data;

  Future<dynamic> post(String path, Map<String, dynamic> data) async =>
      (await _dio.post<dynamic>(path, data: data, options: _options)).data;

  Future<Uint8List> getImage(String path) async {
    final response = await _dio.get<List<int>>(path,
        options: _options.copyWith(responseType: ResponseType.bytes));
    return Uint8List.fromList(response.data!);
  }

  Uri mediaUri(String path) => Uri.parse('${_dio.options.baseUrl}$path');

  Map<String, String> get mediaHeaders => {
        if (_session != null) 'Cookie': _session!,
        'X-Tech-Request': '1',
      };

  Future<void> clear() async {
    _session = null;
    await _storage.delete(key: _sessionKey);
  }

  static String message(Object error) {
    if (error is FormatException) return error.message;
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map && data['message'] is String) {
        return data['message'] as String;
      }
      if (error.response?.statusCode == 401) return 'Войдите заново';
      return 'Не удалось соединиться с сервером';
    }
    return 'Не удалось выполнить действие';
  }
}
