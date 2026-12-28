import '../services/identity_session.dart';
import '../services/pwa_support.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:intercity_shared/intercity_shared.dart';

import '../constants/app_constants.dart';
import '../services/secure_store.dart';
import 'platform_api_adapter.dart';
import 'review_demo.dart';

abstract class ApiTokenStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

// One secure-storage value is the authoritative, crash-safe token pair.
const _sessionBundleKey = 'session_tokens_v2';
const _installMarkerKey = 'session_install_marker_v2';

class _SessionCredentials {
  const _SessionCredentials(this.access, this.refresh, [this.retryToken]);
  final String? access;
  final String? refresh;
  final String? retryToken;

  factory _SessionCredentials.fromJson(String raw) {
    final value = jsonDecode(raw) as Map<String, dynamic>;
    return _SessionCredentials(value['access'] as String?,
        value['refresh'] as String?, value['retryToken'] as String?);
  }

  String toJson() => jsonEncode({
        'access': access,
        'refresh': refresh,
        'retryToken': retryToken,
      });
  bool sameAttempt(_SessionCredentials other) =>
      refresh == other.refresh && retryToken == other.retryToken;
}

class _SessionCoordinator {
  Future<void>? refresh;
  Future<void>? _tail;
  int generation = 0;

  Future<T> serialize<T>(Future<T> Function() action) async {
    final previous = _tail;
    final done = Completer<void>();
    _tail = done.future;
    try {
      if (previous != null) await previous;
      return await action();
    } finally {
      // Do not retain a completed Future (or its old Flutter test/async zone)
      // in a process-wide coordinator once the current queue is drained.
      if (identical(_tail, done.future)) _tail = null;
      done.complete();
    }
  }
}

class SecureApiTokenStore implements ApiTokenStore {
  SecureApiTokenStore([SecureStore? storage])
      : _storage = storage ??
            createSecureStore(namespace: AppConstants.secureStoreNamespace);

  final SecureStore _storage;

  @override
  Future<String?> read(String key) async {
    if (key == AppConstants.accessTokenKey ||
        key == AppConstants.refreshTokenKey) {
      final raw = await _storage.read(_sessionBundleKey);
      if (raw != null) {
        final pair = _SessionCredentials.fromJson(raw);
        return key == AppConstants.accessTokenKey ? pair.access : pair.refresh;
      }
    }
    return _storage.read(key);
  }

  @override
  Future<void> write(String key, String value) => _storage.write(key, value);

  @override
  Future<void> delete(String key) => _storage.delete(key);
}

class ApiClient {
  static final String _clientSession =
      '${DateTime.now().microsecondsSinceEpoch}-${Random.secure().nextInt(1 << 30)}';
  ApiClient({
    Dio? dio,
    Dio? refreshDio,
    Dio? loginFallbackDio,
    ApiTokenStore? tokenStore,
    String? baseUrl,
  })  : _usesSharedEndpoint = baseUrl == null,
        _storage = tokenStore ?? _globalStorage {
    final resolvedBaseUrl = _normalizeBaseUrl(baseUrl ?? _resolvedBaseUrl);
    _dio = dio ?? Dio();
    _recoveredTransport = dio == null &&
        _preferPortableTransport &&
        _alternateApiBases.containsKey(resolvedBaseUrl);
    // Token rotation must use one connection, not a replay after an ambiguous
    // response. On iOS use the independent HTTP/1.1 transport from the start.
    final refreshTransport =
        refreshDio == null ? createPlatformLoginFallback() : null;
    _refreshDio = refreshDio ?? refreshTransport ?? Dio();
    _loginFallbackDio = loginFallbackDio ??
        (dio == null ? createPlatformLoginFallback() : null);
    if (dio == null) {
      configurePlatformApiAdapter(_dio);
    }
    if (refreshDio == null && refreshTransport == null) {
      configurePlatformApiAdapter(_refreshDio);
    }
    _configureDio(_dio, baseUrl: resolvedBaseUrl);
    _configureDio(_refreshDio, baseUrl: resolvedBaseUrl);
    if (refreshTransport != null) {
      _refreshDio.options
        ..persistentConnection = false
        ..connectTimeout = const Duration(seconds: 10)
        ..sendTimeout = const Duration(seconds: 10)
        ..receiveTimeout = const Duration(seconds: 15);
    }
    if (_loginFallbackDio != null) {
      _configureDio(_loginFallbackDio!, baseUrl: resolvedBaseUrl);
      _loginFallbackDio!.options.connectTimeout = const Duration(seconds: 10);
      _loginFallbackDio!.options.sendTimeout = const Duration(seconds: 10);
      _loginFallbackDio!.options.receiveTimeout = const Duration(seconds: 15);
      // A fallback after changing Wi-Fi/mobile networks must not reuse a
      // connection associated with the previous network.
      _loginFallbackDio!.options.persistentConnection = false;
      _loginFallbackDio!.interceptors.insert(
          0,
          QueuedInterceptorsWrapper(
            onRequest: (options, handler) {
              options.extra[_fallbackTransportKey] = true;
              _onRequest(options, handler);
            },
            onError: _onError,
          ));
    }
    _dio.interceptors.insert(
      0,
      QueuedInterceptorsWrapper(
        onRequest: _onRequest,
        onError: _onError,
      ),
    );
  }

  static final ApiTokenStore _globalStorage = SecureApiTokenStore();
  static final _coordinators = Expando<_SessionCoordinator>();
  static const String _generationKey = 'intercity.auth.generation';
  static const _installChannel = MethodChannel('intercity/session_install');
  static const String _retriedRequestKey = 'intercity.auth.retried';
  static const String _skipRefreshKey = 'intercity.auth.skip_refresh';
  static const String _tokenSnapshotKey = 'intercity.auth.token_snapshot';
  static const String _fallbackTransportKey = 'intercity.network.fallback';

  static final String _buildTimeBaseUrl = AppConstants.baseUrl;
  static String _resolvedBaseUrl = _buildTimeBaseUrl;
  static bool _preferPortableTransport = false;

  late final Dio _dio;
  late final Dio _refreshDio;
  late final Dio? _loginFallbackDio;
  final ApiTokenStore _storage;
  final bool _usesSharedEndpoint;
  _SessionCoordinator get _sessions =>
      _coordinators[_storage] ??= _SessionCoordinator();
  bool _recoveredTransport = false;
  Dio get _requestDio => _recoveredTransport ? _loginFallbackDio ?? _dio : _dio;

  // Both names are served by the same Caddy/backend configuration. Never
  // discover or construct an arbitrary destination for account credentials.
  static const _alternateApiBases = {
    'https://api.intercity.89-207-255-27.sslip.io/api':
        'https://api.intercity.89-207-255-27.nip.io/api',
    'https://api.intercity.89-207-255-27.nip.io/api':
        'https://api.intercity.89-207-255-27.sslip.io/api',
  };

  Uri? _alternateRequestUri(RequestOptions request) {
    final alternate = _alternateApiBases[request.baseUrl];
    if (alternate == null) return null;
    final source = Uri.parse(request.baseUrl);
    final uri = request.uri;
    if (uri.scheme != 'https' ||
        uri.host != source.host ||
        uri.port != source.port ||
        uri.userInfo.isNotEmpty) {
      return null;
    }
    return uri.replace(host: Uri.parse(alternate).host);
  }

  void _preferRecoveredEndpoint(String failedBaseUrl) {
    final recovered = _alternateApiBases[failedBaseUrl];
    if (recovered == null) return;
    _dio.options.baseUrl = recovered;
    _refreshDio.options.baseUrl = recovered;
    _loginFallbackDio?.options.baseUrl = recovered;
    if (_usesSharedEndpoint &&
        _alternateApiBases.containsKey(_resolvedBaseUrl)) {
      // Future API instances, map URLs and realtime reconnects use the endpoint
      // that just answered successfully. No permanent override is persisted.
      _resolvedBaseUrl = recovered;
    }
  }

  void _preferHealthyTransport(Dio transport) {
    _recoveredTransport = identical(transport, _loginFallbackDio);
    if (_usesSharedEndpoint &&
        _alternateApiBases.containsKey(_resolvedBaseUrl)) {
      _preferPortableTransport = _recoveredTransport;
    }
  }

  void _rememberRespondingEndpoint(RequestOptions request) {
    _preferHealthyTransport(request.extra[_fallbackTransportKey] == true
        ? _loginFallbackDio ?? _dio
        : _dio);
    final alternate = _alternateApiBases[request.baseUrl];
    if (alternate == null) return;
    final uri = request.uri;
    final target = Uri.parse(alternate);
    if (uri.scheme == target.scheme &&
        uri.host == target.host &&
        uri.port == target.port &&
        uri.userInfo.isEmpty) {
      // An authenticated 401 still proves the TLS/DNS endpoint is reachable.
      // Refresh tokens at that endpoint before replaying the protected read.
      _preferRecoveredEndpoint(request.baseUrl);
    }
  }

  static Future<void> init() async {
    // iOS Keychain survives deletion. The independent app-container marker
    // does not, so a new installation must not inherit a v2 login.
    if (!kIsWeb &&
        (defaultTargetPlatform == TargetPlatform.iOS ||
            defaultTargetPlatform == TargetPlatform.android)) {
      final current = await _installChannel.invokeMethod<String>('marker');
      if (current == null || current.isEmpty) {
        throw StateError('Session installation marker unavailable');
      }
      final previous = await _globalStorage.read(_installMarkerKey);
      if (previous != null && previous != current) {
        await ApiClient().clearTokens();
      }
      await _globalStorage.write(_installMarkerKey, current);
    }
    ReviewDemo.active.value =
        await _globalStorage.read(ReviewDemo.storageKey) == 'true' &&
            await _globalStorage.read(AppConstants.accessTokenKey) != null;
    final storedBaseUrl = await _globalStorage.read(AppConstants.apiBaseUrlKey);
    final resolvedBaseUrl = resolveInitialBaseUrlForTesting(
      storedBaseUrl: storedBaseUrl,
      buildTimeBaseUrl: _buildTimeBaseUrl,
    );
    final normalizedStoredBaseUrl = IntercityApiConfig.normalize(storedBaseUrl);
    final shouldDropStoredOverride = (storedBaseUrl ?? '').trim().isNotEmpty &&
        resolvedBaseUrl == _buildTimeBaseUrl &&
        _buildTimeBaseUrl != IntercityApiConfig.safePlaceholderBaseUrl &&
        normalizedStoredBaseUrl != _buildTimeBaseUrl;

    if (shouldDropStoredOverride) {
      await _globalStorage.delete(AppConstants.apiBaseUrlKey);
    }

    _resolvedBaseUrl = resolvedBaseUrl;
  }

  static String get currentBaseUrl => _resolvedBaseUrl;

  static Future<void> setCustomBaseUrl(String value) async {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      await clearCustomBaseUrl();
      return;
    }
    final normalized = _normalizeBaseUrl(trimmed);
    await _globalStorage.write(AppConstants.apiBaseUrlKey, normalized);
    _resolvedBaseUrl = normalized;
  }

  static Future<void> clearCustomBaseUrl() async {
    await _globalStorage.delete(AppConstants.apiBaseUrlKey);
    _resolvedBaseUrl = _buildTimeBaseUrl;
  }

  @visibleForTesting
  static String resolveInitialBaseUrlForTesting({
    String? storedBaseUrl,
    String? buildTimeBaseUrl,
  }) {
    final normalizedBuildTimeBaseUrl =
        IntercityApiConfig.normalize(buildTimeBaseUrl);
    final normalizedStoredBaseUrl = IntercityApiConfig.normalize(storedBaseUrl);
    final hasExplicitBuildTimeBaseUrl =
        normalizedBuildTimeBaseUrl != IntercityApiConfig.safePlaceholderBaseUrl;

    if (hasExplicitBuildTimeBaseUrl) {
      return normalizedBuildTimeBaseUrl;
    }

    final hasStoredOverride = (storedBaseUrl ?? '').trim().isNotEmpty &&
        normalizedStoredBaseUrl != IntercityApiConfig.safePlaceholderBaseUrl;
    if (hasStoredOverride) {
      return normalizedStoredBaseUrl;
    }

    return normalizedBuildTimeBaseUrl;
  }

  static String _normalizeBaseUrl(String? raw) {
    final normalized = IntercityApiConfig.normalize(raw);
    if ((raw ?? '').trim().isEmpty) {
      return _buildTimeBaseUrl;
    }
    return normalized;
  }

  void _configureDio(Dio dio, {required String baseUrl}) {
    dio.options.baseUrl = baseUrl;
    dio.options.connectTimeout ??= const Duration(seconds: 30);
    dio.options.receiveTimeout ??= const Duration(seconds: 30);
    final headers = Map<String, dynamic>.from(dio.options.headers);
    headers.putIfAbsent('Content-Type', () => 'application/json');
    dio.options.headers = headers;
  }

  Future<void> _onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    if (options.path == '/auth/login' &&
        ReviewDemo.matchesLocalLogin(options.data)) {
      handler.resolve(Response(requestOptions: options, statusCode: 201, data: {
        'user': {...ReviewDemo.user},
        'accessToken': 'review-demo-local-access',
        'refreshToken': 'review-demo-local-refresh',
      }));
      return;
    }
    if (ReviewDemo.active.value && options.path != '/auth/login') {
      try {
        handler.resolve(Response(
            requestOptions: options,
            statusCode: 200,
            data: ReviewDemo.respond(options)));
      } on DioException catch (error) {
        handler.reject(error);
      }
      return;
    }
    if (const {'/auth/login', '/me', '/app/runtime-settings'}
            .contains(options.path) &&
        _loginFallbackDio != null) {
      options.connectTimeout = const Duration(seconds: 8);
    }
    options.headers['X-Client-Session'] = _clientSession;
    options.headers['X-Client-Platform'] =
        kIsWeb ? 'web' : defaultTargetPlatform.name;
    options.headers['X-App-Version'] = const String.fromEnvironment(
        'INTERCITY_APP_VERSION',
        defaultValue: 'unknown');
    if (_shouldAttachAuthorization(options)) {
      final generation = _sessions.generation;
      final original = options.extra[_generationKey];
      if (original != null && original != generation) {
        handler.reject(DioException(
            requestOptions: options, error: StateError('Session changed during the request')));
        return;
      }
      String? token;
      try {
        token = await getAccessToken();
      } catch (error) {
        handler.reject(DioException(requestOptions: options, error: error));
        return;
      }
      if (generation != _sessions.generation) {
        handler.reject(DioException(
            requestOptions: options, error: StateError('Session changed during the request')));
        return;
      }
      options.extra[_generationKey] = generation;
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
    if (error.response != null) {
      _rememberRespondingEndpoint(error.requestOptions);
    }
    if (error.response?.statusCode == 403 &&
        error.response?.data is Map &&
        error.response?.data['code'] == 'IDENTITY_REQUIRED') {
      IdentitySession.required.value = true;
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
      final response =
          await _retryRequestWithToken(error.requestOptions, token);
      handler.resolve(response);
    } on AuthSessionExpiredException catch (sessionError) {
      handler.reject(
        _buildManagedAuthError(error.requestOptions, sessionError),
      );
    } on DioException catch (transportOrServerError) {
      // A failed refresh transport is not evidence that the credentials expired.
      handler.reject(transportOrServerError);
    } catch (cause) {
      // Secure-store/codec failures are not proof that the account was revoked.
      handler.reject(DioException(
          requestOptions: error.requestOptions, error: cause));
    }
  }

  bool _shouldAttachAuthorization(RequestOptions options) {
    return options.extra[_skipRefreshKey] != true &&
        !_isNonRefreshableRequest(options.path);
  }

  bool _shouldAttemptRefresh(DioException error) {
    if (error.response?.statusCode != 401) return false;
    if (error.requestOptions.path.endsWith('/auth/identity/enroll') ||
        error.requestOptions.path.endsWith('/auth/identity/driver-consent')) {
      return false;
    }
    // An authenticated password check can fail while the session is valid.
    // Preserve that error instead of retrying it as an expired access token.
    final body = error.response?.data;
    if (error.requestOptions.path.endsWith('/auth/change-password') &&
        body is Map &&
        body['message'] == 'Неверный текущий пароль') {
      return false;
    }
    if (error.requestOptions.extra[_retriedRequestKey] == true) return false;
    if (error.requestOptions.extra[_skipRefreshKey] == true) return false;
    return !_isNonRefreshableRequest(error.requestOptions.path);
  }

  bool _isNonRefreshableRequest(String path) {
    final normalized = path.toLowerCase();
    return normalized.endsWith('/auth/refresh') ||
        normalized.endsWith('/auth/logout') ||
        normalized.endsWith('/auth/login') ||
        normalized.endsWith('/auth/admin/login') ||
        normalized.endsWith('/auth/register') ||
        normalized.endsWith('/auth/reset-password') ||
        normalized.contains('/auth/recovery/provider/') ||
        normalized.contains('/auth/recovery/whatsapp/') ||
        normalized.endsWith('/auth/recovery/password') ||
        normalized.endsWith('/auth/recovery/admin-request') ||
        normalized.contains('/auth/identity/recovery') ||
        normalized.endsWith('/auth/identity/challenge-status') ||
        normalized.endsWith('/auth/identity/reset-password');
  }

  Future<String?> _resolveRetryToken(RequestOptions requestOptions) async {
    final generation = requestOptions.extra[_generationKey];
    if (generation != _sessions.generation) {
      throw StateError('Session changed during the request');
    }
    final currentToken = await getAccessToken();
    if (generation != _sessions.generation) {
      throw StateError('Session changed during the request');
    }
    final requestToken = requestOptions.extra[_tokenSnapshotKey]?.toString();
    if (currentToken != null &&
        currentToken.isNotEmpty &&
        requestToken != null &&
        requestToken.isNotEmpty &&
        currentToken != requestToken) {
      return currentToken;
    }
    await _refreshAccessToken();
    if (generation != _sessions.generation) {
      throw StateError('Session changed during the request');
    }
    return getAccessToken();
  }

  Future<Response<dynamic>> _retryRequestWithToken(
    RequestOptions requestOptions,
    String token,
  ) {
    // Dio finalizes multipart bodies on the first send. A refreshed-token
    // retry must build a fresh stream, including identity video and documents.
    if (requestOptions.data is FormData) {
      requestOptions.data = (requestOptions.data as FormData).clone();
    }
    requestOptions
      ..headers['Authorization'] = 'Bearer $token'
      ..extra[_retriedRequestKey] = true
      ..extra[_tokenSnapshotKey] = token;
    final transport = requestOptions.extra[_fallbackTransportKey] == true
        ? _loginFallbackDio ?? _requestDio
        : _requestDio;
    return transport.fetch<dynamic>(requestOptions);
  }

  Future<_SessionCredentials> _readSession() async {
    final raw = await _storage.read(_sessionBundleKey);
    if (raw != null) return _SessionCredentials.fromJson(raw);
    return _SessionCredentials(
      await _storage.read(AppConstants.accessTokenKey),
      await _storage.read(AppConstants.refreshTokenKey),
    );
  }

  Future<void> _writeSession(_SessionCredentials pair) async {
    await _storage.write(_sessionBundleKey, pair.toJson());
    // Mirrors support older code reading native keys. The atomic bundle is
    // always authoritative if a process is killed between these writes.
    try {
      if (pair.access == null) {
        await _storage.delete(AppConstants.accessTokenKey);
      } else {
        await _storage.write(AppConstants.accessTokenKey, pair.access!);
      }
      if (pair.refresh == null) {
        await _storage.delete(AppConstants.refreshTokenKey);
      } else {
        await _storage.write(AppConstants.refreshTokenKey, pair.refresh!);
      }
    } catch (_) {
      // The committed bundle is intact. Do not discard valid credentials.
    }
  }

  String _newRetryToken() {
    final random = Random.secure();
    return List.generate(
        32, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  Future<void> _refreshAccessToken() {
    final inFlight = _sessions.refresh;
    if (inFlight != null) return inFlight;

    final completer = Completer<void>();
    _sessions.refresh = completer.future;
    final generation = _sessions.generation;

    () async {
      _SessionCredentials? attempt;
      try {
        final pending = await _sessions.serialize(() async {
          if (_sessions.generation != generation) {
            throw StateError('Session changed before refresh');
          }
          final saved = await _readSession();
          if (saved.refresh == null || saved.refresh!.isEmpty) {
            throw const AuthSessionExpiredException('Refresh token is missing.');
          }
          final pending = _SessionCredentials(
              saved.access, saved.refresh, saved.retryToken ?? _newRetryToken());
          // Commit the retry proof before sending. If the response is lost,
          // even a killed process resumes the exact same rotation next time.
          await _writeSession(pending);
          return pending;
        });

        attempt = pending;
        final response = await _refreshDio.post<dynamic>(
          '/auth/refresh',
          data: <String, dynamic>{
            'refreshToken': pending.refresh,
            'retryToken': pending.retryToken,
          },
          options: Options(extra: <String, dynamic>{_skipRefreshKey: true}),
        );
        final tokens = _extractTokens(response.data);
        await _sessions.serialize(() async {
          if (_sessions.generation != generation ||
              !(await _readSession()).sameAttempt(pending)) {
            throw StateError('Session changed during refresh');
          }
          await _writeSession(_SessionCredentials(tokens.$1, tokens.$2));
          PwaSupport.refresh();
        });
        completer.complete();
      } catch (error, stackTrace) {
        final status =
            error is DioException ? error.response?.statusCode : null;
        // Only a definitive rejection from the refresh endpoint can end an
        // otherwise valid session. 5xx, timeout, 429, storage and malformed
        // response errors preserve the durable attempt for another try.
        if (status == 401) {
          final failedAttempt = attempt;
          try {
            final revokedCurrent = await _sessions.serialize(() async {
              if (_sessions.generation == generation && failedAttempt != null &&
                  (await _readSession()).sameAttempt(failedAttempt)) {
                await _clearSession();
                return true;
              }
              return false;
            });
            completer.completeError(
                revokedCurrent ? _toSessionExpired(error) :
                    StateError('Session changed during refresh'),
                stackTrace);
          } catch (cause, trace) {
            completer.completeError(cause, trace);
          }
        } else if (error is AuthSessionExpiredException && attempt == null) {
          // A locally missing credential, not a response/transport error.
          completer.completeError(error, stackTrace);
        } else {
          completer.completeError(error, stackTrace);
        }
      } finally {
        _sessions.refresh = null;
      }
    }();

    return completer.future;
  }

  (String, String) _extractTokens(dynamic data) {
    if (data is! Map) {
      throw const FormatException(
        'Refresh response does not contain token payload.',
      );
    }
    final map = Map<String, dynamic>.from(data);
    final accessToken = map['accessToken']?.toString().trim() ?? '';
    final refreshToken = map['refreshToken']?.toString().trim() ?? '';
    if (accessToken.isEmpty || refreshToken.isEmpty) {
      throw const FormatException(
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

  // A country-scale route on the private VPS may need more than 30 seconds.
  // Keep the longer finite budget confined to road calculation endpoints.
  Options? _roadCalculationOptions(String path, Options? options) {
    if (!const {'/route', '/orders/preview', '/orders'}.contains(path) ||
        options?.receiveTimeout != null) {
      return options;
    }
    return (options ?? Options()).copyWith(
      receiveTimeout: const Duration(seconds: 70),
    );
  }

  Future<Response<dynamic>> get(
    String path, {
    Map<String, dynamic>? queryParameters,
    Options? options,
  }) async {
    final transport = _requestDio;
    final fallback =
        identical(transport, _loginFallbackDio) ? _dio : _loginFallbackDio;
    final recoverRead =
        fallback != null && path.startsWith('/') && !path.startsWith('//');
    final requestOptions =
        path == '/me' && recoverRead && options?.receiveTimeout == null
            ? (options ?? Options())
                .copyWith(receiveTimeout: const Duration(seconds: 8))
            : _roadCalculationOptions(path, options);
    try {
      return await transport.get<dynamic>(path,
          queryParameters: queryParameters, options: requestOptions);
    } on DioException catch (error) {
      // Do not replay refresh rotation after an ambiguous failed response.
      if (!recoverRead ||
          error.requestOptions.path != path ||
          !_isTransportFailure(error)) {
        rethrow;
      }
      final alternate = _alternateRequestUri(error.requestOptions);
      final fallbackOptions =
          (_roadCalculationOptions(path, options) ?? Options())
              .copyWith(extra: {
        ...?options?.extra,
        _fallbackTransportKey: identical(fallback, _loginFallbackDio)
      });
      final response = alternate == null
          ? await fallback.get<dynamic>(path,
              queryParameters: queryParameters, options: fallbackOptions)
          : await fallback.getUri<dynamic>(alternate, options: fallbackOptions);
      if (alternate != null) {
        _preferRecoveredEndpoint(error.requestOptions.baseUrl);
      }
      _preferHealthyTransport(fallback);
      return response;
    }
  }

  Future<Response<dynamic>> post(
    String path, {
    dynamic data,
    Options? options,
  }) async {
    final registrationTransport = _loginFallbackDio;
    if (path == '/auth/register' && registrationTransport != null) {
      if (_alternateApiBases.containsKey(_dio.options.baseUrl)) {
        // Select a reachable DNS endpoint with a read-only probe before creating
        // an account. Never replay registration after an ambiguous POST result.
        await get('/app/runtime-settings',
            options: Options(receiveTimeout: const Duration(seconds: 8)));
      }
      // Use one TLS-validated connection for account creation. A missing
      // response cannot tell us whether the server already created the account.
      return registrationTransport.post<dynamic>(path,
          data: data, options: options);
    }
    final transport = _requestDio;
    final fallback =
        identical(transport, _loginFallbackDio) ? _dio : _loginFallbackDio;
    final isLogin = path == '/auth/login' && fallback != null;
    // A stalled native connection must not hold sign-in for a full minute.
    final primaryOptions = isLogin
        ? (options ?? Options()).copyWith(
            sendTimeout: const Duration(seconds: 8),
            receiveTimeout: const Duration(seconds: 8),
          )
        : _roadCalculationOptions(path, options);
    try {
      final response = await transport.post<dynamic>(path,
          data: data, options: primaryOptions);
      return _reviewLogin(path, response);
    } on DioException catch (error) {
      if (!isLogin || !_isTransportFailure(error)) rethrow;
      // Retry only sign-in, once, through a separate TLS-validated HTTP/1.1
      // connection. Never replay payments, orders, or a rejected password.
      try {
        final alternate = _alternateRequestUri(error.requestOptions);
        final fallbackOptions = (options ?? Options()).copyWith(extra: {
          ...?options?.extra,
          _fallbackTransportKey: identical(fallback, _loginFallbackDio)
        });
        final response = alternate == null
            ? await fallback.post<dynamic>(path,
                data: data, options: fallbackOptions)
            : await fallback.postUri<dynamic>(alternate,
                data: data, options: fallbackOptions);
        if (alternate != null) {
          _preferRecoveredEndpoint(error.requestOptions.baseUrl);
        }
        _preferHealthyTransport(fallback);
        return _reviewLogin(path, response);
      } on DioException catch (fallbackError) {
        // Retain the original cause, but show a connection error rather than
        // an unexplained request failure when both transports are unavailable.
        if (fallbackError.type == DioExceptionType.unknown &&
            _isTransportFailure(fallbackError)) {
          throw fallbackError.copyWith(type: DioExceptionType.connectionError);
        }
        rethrow;
      }
    }
  }

  bool _isTransportFailure(DioException error) {
    if (error.response != null) return false;
    if (error.type == DioExceptionType.connectionTimeout ||
        error.type == DioExceptionType.receiveTimeout ||
        error.type == DioExceptionType.sendTimeout ||
        error.type == DioExceptionType.connectionError) {
      return true;
    }
    if (error.type != DioExceptionType.unknown) return false;
    final cause = error.error;
    // CupertinoAdapter forwards URLSession's NSErrorClientException through
    // package:http; Dio wraps it as unknown, not connectionError. Classify by
    // type instead of localized messages. Cancellation and programming/data
    // errors must not trigger another request.
    return (cause is http.ClientException &&
            cause is! http.RequestAbortedException) ||
        cause is TimeoutException ||
        isPlatformTransportFailure(cause);
  }

  Response<dynamic> _reviewLogin(String path, Response<dynamic> response) {
    if (path == '/auth/login') {
      ReviewDemo.reset();
      if (response.data is Map && ReviewDemo.accepts(response.data['user'])) {
        ReviewDemo.active.value = true;
        response.data['user'] = {...ReviewDemo.user};
      }
    }
    return response;
  }

  Future<Response<dynamic>> patch(
    String path, {
    dynamic data,
    Options? options,
  }) {
    return _requestDio.patch<dynamic>(path, data: data, options: options);
  }

  Future<Response<dynamic>> delete(
    String path, {
    Options? options,
  }) {
    return _requestDio.delete<dynamic>(path, options: options);
  }

  Future<void> setTokens(String accessToken, String refreshToken) =>
      _sessions.serialize(() async {
        _sessions.generation++;
        if (ReviewDemo.active.value) {
          await _storage.write(ReviewDemo.storageKey, 'true');
        } else {
          await _storage.delete(ReviewDemo.storageKey);
        }
        await _writeSession(_SessionCredentials(accessToken, refreshToken));
        PwaSupport.refresh();
      });

  Future<void> _clearSession() async {
    _sessions.generation++;
    ReviewDemo.reset();
    IdentitySession.required.value = false;
    // Tombstone first, so orphaned legacy keys cannot restore the session.
    await _writeSession(const _SessionCredentials(null, null));
    try {
      await _storage.delete(ReviewDemo.storageKey);
    } catch (_) {
      // The tombstone already removed authentication.
    }
    PwaSupport.refresh();
  }

  Future<void> clearTokens() => _sessions.serialize(_clearSession);

  Future<void> logout() async {
    final demo = ReviewDemo.active.value;
    final saved = await _sessions.serialize(() async {
      _SessionCredentials? current;
      try {
        current = await _readSession();
      } catch (_) {
        // A corrupt session must never prevent explicit local logout.
      }
      await _clearSession();
      return current;
    });
    if (demo || saved == null || saved.refresh == null || saved.refresh!.isEmpty) return;
    // Local sign-out already completed, even offline. When the server is
    // reachable, revoke only this device (including any pending rotation).
    try {
      await _refreshDio.post<dynamic>(
        '/auth/logout',
        data: <String, dynamic>{
          'refreshToken': saved.refresh,
          if (saved.retryToken != null) 'retryToken': saved.retryToken,
        },
        options: Options(extra: <String, dynamic>{_skipRefreshKey: true}),
      ).timeout(const Duration(seconds: 5));
    } catch (_) {
      // The user is signed out locally; never restore credentials to retry.
    }
  }

  Future<String?> getAccessToken() async => (await _readSession()).access;
}
