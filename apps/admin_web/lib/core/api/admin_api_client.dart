import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:intercity_shared/intercity_shared.dart';

import 'admin_token_store.dart';

export 'admin_token_store.dart';

abstract class AdminApi {
  Future<Map<String, dynamic>> login(String phone, String password);
  Future<void> logout();
  Future<Response<dynamic>> get(String path, {Map<String, dynamic>? query});
  Future<Response<dynamic>> post(String path, {dynamic data});
  Future<Response<dynamic>> patch(String path, {dynamic data});
  Future<Response<dynamic>> delete(String path);
}

class AdminApiClient implements AdminApi {
  AdminApiClient({
    Dio? dio,
    Dio? refreshDio,
    Dio? probeDio,
    AdminTokenStore? tokenStore,
    String? baseUrl,
  }) : _storage = tokenStore ?? createDefaultAdminTokenStore() {
    final resolvedBaseUrl = IntercityApiConfig.normalize(
      baseUrl ??
          const String.fromEnvironment(
            IntercityApiConfig.envKey,
            defaultValue: IntercityApiConfig.safePlaceholderBaseUrl,
          ),
    );
    _dio = dio ?? Dio();
    _refreshDio = refreshDio ?? Dio();
    if (!kIsWeb &&
        defaultTargetPlatform == TargetPlatform.android &&
        _alternateApiBases.containsKey(resolvedBaseUrl)) {
      _probeDio = probeDio ?? Dio();
    }
    _configureDio(_dio, baseUrl: resolvedBaseUrl);
    _configureDio(_refreshDio, baseUrl: resolvedBaseUrl);
    _dio.interceptors.insert(
      0,
      QueuedInterceptorsWrapper(
        onRequest: _onRequest,
        onError: _onError,
      ),
    );
  }

  // Both authenticated endpoints are operated by InterCity.
  static const _alternateApiBases = {
    'https://api.intercity.89-207-255-27.sslip.io/api':
        'https://api.intercity.89-207-255-27.nip.io/api',
    'https://api.intercity.89-207-255-27.nip.io/api':
        'https://api.intercity.89-207-255-27.sslip.io/api',
  };

  static final AdminApiClient _defaultInstance = AdminApiClient();
  static AdminApi? _overrideInstance;
  static final sessionExpired = ValueNotifier<int>(0);

  static const String _accessTokenKey = 'admin_access_token';
  static const String _refreshTokenKey = 'admin_refresh_token';
  static const String _retriedRequestKey = 'intercity.admin.retried';
  static const String _skipRefreshKey = 'intercity.admin.skip_refresh';
  static const String _tokenSnapshotKey = 'intercity.admin.token_snapshot';

  static AdminApi get instance => _overrideInstance ?? _defaultInstance;

  static void debugOverride(AdminApi? client) {
    _overrideInstance = client;
  }

  late final Dio _dio;
  late final Dio _refreshDio;
  final AdminTokenStore _storage;
  Dio? _probeDio;
  Future<String?>? _endpointProbe;
  String? _confirmedEndpoint;
  Future<void>? _refreshFuture;

  void _configureDio(Dio dio, {required String baseUrl}) {
    dio.options.baseUrl = baseUrl;
    dio.options.connectTimeout ??= const Duration(seconds: 30);
    dio.options.receiveTimeout ??= const Duration(seconds: 30);
    final headers = Map<String, dynamic>.from(dio.options.headers);
    headers.putIfAbsent('Content-Type', () => 'application/json');
    dio.options.headers = headers;
  }

  Future<String?> _findReachableEndpoint(String configured) async {
    final probe = _probeDio!;
    for (final endpoint in [configured, _alternateApiBases[configured]!]) {
      final uri = Uri.parse('$endpoint/app/runtime-settings');
      try {
        final response = await probe
            .getUri<dynamic>(uri, options: Options(followRedirects: false))
            .timeout(const Duration(seconds: 5));
        if (response.data is Map &&
            response.data['passengerMinPriceKzt'] is num) {
          return endpoint;
        }
      } on DioException catch (_) {
        // Try the other hostname before creating an authenticated request.
      } on TimeoutException catch (_) {
        // The two endpoints have separate DNS names and a bounded deadline.
      }
    }
    return null;
  }

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (_probeDio != null &&
        _alternateApiBases.containsKey(options.baseUrl) &&
        options.path.startsWith('/') &&
        !options.path.startsWith('//')) {
      if (_confirmedEndpoint == null) {
        final pending =
            _endpointProbe ??= _findReachableEndpoint(options.baseUrl);
        final endpoint = await pending;
        if (identical(_endpointProbe, pending)) _endpointProbe = null;
        if (endpoint == null) {
          handler.reject(DioException(
            requestOptions: options,
            type: DioExceptionType.connectionError,
            message: 'Не удалось связаться с сервером InterCity',
          ));
          return;
        }
        _confirmedEndpoint = endpoint;
        _dio.options.baseUrl = endpoint;
        _refreshDio.options.baseUrl = endpoint;
      }
      options.baseUrl = _confirmedEndpoint!;
    }
    if (_shouldAttachAuthorization(options)) {
      final token = await _storage.read(_accessTokenKey);
      if (token != null && token.isNotEmpty) {
        options.headers['Authorization'] = 'Bearer $token';
        options.extra[_tokenSnapshotKey] = token;
      }
    }
    handler.next(options);
  }

  Future<void> _onError(
    DioException error,
    ErrorInterceptorHandler handler,
  ) async {
    if (error.response == null &&
        error.requestOptions.baseUrl == _confirmedEndpoint &&
        (error.type == DioExceptionType.connectionError ||
            error.type == DioExceptionType.connectionTimeout ||
            error.type == DioExceptionType.receiveTimeout)) {
      _confirmedEndpoint = null;
    }
    if (error.response?.statusCode == 403 &&
        _extractServerMessage(error.response?.data) == 'MUST_CHANGE_PASSWORD') {
      sessionExpired.value++;
      handler.next(error);
      return;
    }
    if (error.response?.statusCode == 401 &&
        error.requestOptions.extra[_retriedRequestKey] == true) {
      await logout();
      sessionExpired.value++;
    }
    if (!_shouldAttemptRefresh(error)) {
      handler.next(error);
      return;
    }

    try {
      final token = await _resolveRetryToken(error.requestOptions);
      if (token == null || token.isEmpty) {
        throw const AuthSessionExpiredException();
      }
      final retried = await _retryRequestWithToken(error.requestOptions, token);
      handler.resolve(retried);
    } on AuthSessionExpiredException catch (sessionError) {
      sessionExpired.value++;
      handler.reject(
        _buildManagedAuthError(error.requestOptions, sessionError),
      );
    } catch (_) {
      handler.reject(
        _buildManagedAuthError(
          error.requestOptions,
          const AuthSessionExpiredException(),
        ),
      );
    }
  }

  bool _shouldAttachAuthorization(RequestOptions options) {
    return options.extra[_skipRefreshKey] != true &&
        !_isNonRefreshableRequest(options.path);
  }

  bool _shouldAttemptRefresh(DioException error) {
    if (error.response?.statusCode != 401) return false;
    if (error.requestOptions.extra[_retriedRequestKey] == true) return false;
    if (error.requestOptions.extra[_skipRefreshKey] == true) return false;
    return !_isNonRefreshableRequest(error.requestOptions.path);
  }

  bool _isNonRefreshableRequest(String path) {
    final normalized = path.toLowerCase();
    return normalized.endsWith('/auth/refresh') ||
        normalized.endsWith('/auth/login') ||
        normalized.endsWith('/auth/admin/login');
  }

  Future<String?> _resolveRetryToken(RequestOptions requestOptions) async {
    final currentToken = await _storage.read(_accessTokenKey);
    final requestToken = requestOptions.extra[_tokenSnapshotKey]?.toString();
    if (currentToken != null &&
        currentToken.isNotEmpty &&
        requestToken != null &&
        requestToken.isNotEmpty &&
        currentToken != requestToken) {
      return currentToken;
    }
    await _refreshTokens();
    return _storage.read(_accessTokenKey);
  }

  Future<Response<dynamic>> _retryRequestWithToken(
    RequestOptions requestOptions,
    String token,
  ) {
    requestOptions
      ..headers['Authorization'] = 'Bearer $token'
      ..extra[_retriedRequestKey] = true
      ..extra[_tokenSnapshotKey] = token;
    final data = requestOptions.data;
    if (data is FormData) requestOptions.data = data.clone();
    return _dio.fetch<dynamic>(requestOptions);
  }

  Future<void> _refreshTokens() {
    final inFlight = _refreshFuture;
    if (inFlight != null) return inFlight;

    final completer = Completer<void>();
    _refreshFuture = completer.future;

    () async {
      try {
        final refreshToken = await _storage.read(_refreshTokenKey);
        if (refreshToken == null || refreshToken.isEmpty) {
          throw const AuthSessionExpiredException();
        }

        final response = await _refreshDio.post<dynamic>(
          '/auth/refresh',
          data: <String, dynamic>{'refreshToken': refreshToken},
          options: Options(extra: <String, dynamic>{_skipRefreshKey: true}),
        );
        final tokens = _extractTokens(response.data);
        await _persistTokens(tokens.$1, tokens.$2);
        completer.complete();
      } catch (error, stackTrace) {
        await logout();
        completer.completeError(_toSessionExpired(error), stackTrace);
      } finally {
        _refreshFuture = null;
      }
    }();

    return completer.future;
  }

  (String, String) _extractTokens(dynamic data) {
    if (data is! Map) {
      throw const AuthSessionExpiredException(
        'Refresh response does not contain token payload.',
      );
    }
    final map = Map<String, dynamic>.from(data);
    final accessToken = map['accessToken']?.toString().trim() ?? '';
    final refreshToken = map['refreshToken']?.toString().trim() ?? '';
    if (accessToken.isEmpty || refreshToken.isEmpty) {
      throw const AuthSessionExpiredException(
        'Refresh response does not contain valid tokens.',
      );
    }
    return (accessToken, refreshToken);
  }

  AuthSessionExpiredException _toSessionExpired(Object error) {
    if (error is AuthSessionExpiredException) {
      return error;
    }
    if (error is DioException) {
      final serverMessage = _extractServerMessage(error.response?.data);
      if (serverMessage != null && serverMessage.isNotEmpty) {
        return AuthSessionExpiredException(serverMessage);
      }
    }
    return const AuthSessionExpiredException();
  }

  DioException _buildManagedAuthError(
    RequestOptions requestOptions,
    AuthSessionExpiredException error,
  ) {
    return DioException(
      requestOptions: requestOptions,
      response: Response<dynamic>(
        requestOptions: requestOptions,
        statusCode: 401,
        data: <String, dynamic>{'message': error.message},
      ),
      type: DioExceptionType.badResponse,
      error: error,
      message: error.message,
    );
  }

  String? _extractServerMessage(dynamic data) {
    if (data is Map) {
      final map = Map<String, dynamic>.from(data);
      final message = map['message']?.toString().trim();
      if (message != null && message.isNotEmpty) {
        return message;
      }
    }
    if (data is String && data.trim().isNotEmpty) {
      return data.trim();
    }
    return null;
  }

  Future<void> _persistTokens(String accessToken, String refreshToken) async {
    await _storage.write(_accessTokenKey, accessToken);
    await _storage.write(_refreshTokenKey, refreshToken);
  }

  @override
  Future<Map<String, dynamic>> login(String phone, String password) async {
    final res = await _dio.post<dynamic>(
      '/auth/admin/login',
      data: <String, dynamic>{'phone': phone, 'password': password},
    );
    final data = Map<String, dynamic>.from(res.data as Map);
    final tokens = _extractTokens(data);
    await _persistTokens(tokens.$1, tokens.$2);
    return Map<String, dynamic>.from(data['user'] as Map);
  }

  @override
  Future<void> logout() async {
    await _storage.delete(_accessTokenKey);
    await _storage.delete(_refreshTokenKey);
  }

  @override
  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? query,
  }) {
    return _dio.get<dynamic>(path, queryParameters: query);
  }

  Future<bool> hasSavedSession() async =>
      (await _storage.read(_accessTokenKey))?.isNotEmpty == true;

  Future<Uint8List> getBytes(String path) async {
    final response = await _dio.get<List<int>>(path,
        options: Options(responseType: ResponseType.bytes));
    return Uint8List.fromList(response.data ?? const []);
  }

  @override
  Future<Response<dynamic>> post(String path, {dynamic data}) {
    return _dio.post<dynamic>(path, data: data);
  }

  @override
  Future<Response<dynamic>> patch(String path, {dynamic data}) {
    return _dio.patch<dynamic>(path, data: data);
  }

  @override
  Future<Response<dynamic>> delete(String path) {
    return _dio.delete<dynamic>(path);
  }
}

extension AdminPrivateBytes on AdminApi {
  Future<Uint8List> readPrivateBytes(String path) async {
    final client = this;
    if (client is AdminApiClient) return client.getBytes(path);
    final response = await get(path);
    if (response.data is List<int>) {
      return Uint8List.fromList(response.data as List<int>);
    }
    throw StateError('Не удалось прочитать закрытый файл');
  }
}
