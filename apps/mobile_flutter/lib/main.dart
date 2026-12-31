import 'package:flutter/services.dart';
import 'core/api/review_demo.dart';
import 'package:flutter/foundation.dart' show kIsWeb, defaultTargetPlatform;
import 'core/utils/driver_entry.dart';
import 'core/utils/driver_invitation_navigation.dart';
import 'core/services/auth_return.dart';
import 'core/services/driver_offer_launch.dart';
import 'features/auth/screens/linked_accounts_page.dart';
import 'core/services/chat_message_notices.dart';
import 'core/services/sse_service.dart';
import 'features/referral/screens/referral_account_page.dart';
import 'core/services/trip_status_sound.dart';
import 'features/passenger/screens/shared_trip_page.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'core/api/api_client.dart';
import 'core/services/technical_telemetry.dart';
import 'core/constants/app_constants.dart';
import 'core/services/push_notifications_service.dart';
import 'core/theme/theme_controller.dart';
import 'core/utils/localization_service.dart';
import 'core/utils/route_guard.dart';
import 'features/passenger/screens/login_page.dart';
import 'core/utils/web_splash.dart';
import 'core/widgets/startup_screen.dart';
import 'core/widgets/store_update_gate.dart';
import 'features/passenger/screens/register_page.dart';
import 'features/passenger/screens/order_page.dart';
import 'features/passenger/screens/order_searching_page.dart';
import 'features/passenger/screens/intercity_request_page.dart';
import 'features/passenger/screens/profile_page.dart';
import 'features/passenger/screens/wallet_page.dart';
import 'features/passenger/screens/orders_history_page.dart';
import 'features/driver/screens/driver_home_page.dart';
import 'features/driver/screens/driver_verification_page.dart';
import 'features/driver/screens/driver_trip_create_page.dart';
import 'features/driver/screens/driver_wallet_page.dart';
import 'features/driver/screens/driver_profile_page.dart';
import 'features/driver/screens/driver_earnings_page.dart';
import 'features/admin/screens/admin_login_page.dart';
import 'features/admin/screens/admin_dashboard_page.dart';
import 'features/auth/screens/startup_screen.dart';
import 'features/auth/screens/register_role_choice_screen.dart';
import 'features/auth/screens/onboarding_screen.dart';
import 'features/auth/screens/forgot_password_screen.dart';
import 'features/referral/screens/referral_landing_page.dart';
import 'core/services/install_referral.dart';
import 'core/utils/passenger_trip_route.dart';

GoRouter createRouter({
  String initialLocation = '/startup',
  bool disableAuthRedirect = false,
  ApiClient? orderApiClient,
  OrderRealtimeConnector? orderRealtimeConnector,
  ApiClient? driverVerificationApiClient,
  TileProvider? mapTileProvider,
  DriverInvitationNavigation? driverInvitationNavigation,
}) =>
    GoRouter(
      initialLocation: initialLocation,
      observers: [
        if (driverInvitationNavigation != null) driverInvitationNavigation,
      ],
      redirect: (context, state) async {
        if (disableAuthRedirect) return null;
        final tokenStore = SecureApiTokenStore();
        final token = await tokenStore.read(AppConstants.accessTokenKey);
        final hasToken = (token ?? '').isNotEmpty;
        if (hasToken &&
            (state.uri.path == '/driver/profile' ||
                state.uri.path == '/driver/home' ||
                state.uri.path.startsWith('/driver/home/'))) {
          try {
            final destination = await driverEntryRedirect(ApiClient());
            if (destination != null) return destination;
          } catch (_) {
            // The driver screen keeps network failures visible and retryable.
          }
        }
        return resolveAuthRedirect(
          path: state.uri.path,
          hasToken: hasToken,
        );
      },
      routes: [
        GoRoute(path: '/identity', redirect: (_, __) => '/startup'),
        GoRoute(
            path: '/startup',
            builder: (context, state) => const StartupScreen()),
        GoRoute(
            path: '/login',
            builder: (context, state) => LoginPage(
                driverEnrollment: state.uri.queryParameters['driver'] == '1')),
        GoRoute(
          path: '/admin/login',
          builder: (context, state) => const AdminLoginPage(),
        ),
        GoRoute(
          path: '/admin/dashboard',
          builder: (context, state) => const AdminDashboardPage(),
        ),
        GoRoute(
            path: '/register',
            builder: (context, state) => const RegisterRoleChoiceScreen()),
        GoRoute(
          path: '/onboarding',
          builder: (context, state) => const OnboardingScreen(),
        ),
        GoRoute(
          path: '/onboarding/:stage',
          builder: (context, state) => OnboardingScreen(
            routeStage: state.pathParameters['stage'],
          ),
        ),
        GoRoute(
          path: '/register/:role',
          builder: (context, state) => RegisterPage(
            role: state.pathParameters['role'] ?? 'passenger',
            referralCode: state.uri.queryParameters['ref'],
            downloadAfterRegistration:
                state.uri.queryParameters['download'] == '1',
          ),
        ),
        GoRoute(
          path: '/ref/:code/download',
          builder: (context, state) => ReferralLandingPage(
              referralCode: state.pathParameters['code'] ?? '',
              downloadOnly: true),
        ),
        GoRoute(
          path: '/ref/:code',
          builder: (context, state) => ReferralLandingPage(
            referralCode: state.pathParameters['code'] ?? '',
          ),
        ),
        GoRoute(
          path: '/forgot-password',
          builder: (context, state) => const ForgotPasswordScreen(),
        ),
        GoRoute(
          path: '/linked-accounts',
          builder: (context, state) => const LinkedAccountsPage(),
        ),
        GoRoute(
          path: '/order',
          redirect: (_, state) =>
              state.uri.replace(path: '/order/auction').toString(),
        ),
        GoRoute(
          path: '/order/:stage',
          redirect: (_, state) => state.pathParameters['stage'] == 'mode'
              ? state.uri.replace(path: '/order/auction').toString()
              : null,
          builder: (context, state) => OrderPage(
            apiClient: orderApiClient,
            mapTileProvider: mapTileProvider,
            key: ValueKey(state.uri.toString()),
            resetToken: state.uri.queryParameters['reset'],
            routeStage: state.pathParameters['stage'],
            initialStep: int.tryParse(state.uri.queryParameters['step'] ?? ''),
          ),
        ),
        GoRoute(
            path: '/trip/:token',
            builder: (context, state) => SharedTripPage(
                token: state.pathParameters['token'] ?? '',
                apiClient: orderApiClient,
                mapTileProvider: mapTileProvider)),
        GoRoute(
          path: '/order/searching/:id',
          builder: (context, state) => OrderSearchingPage(
            key: ValueKey(state.uri.toString()),
            orderId: state.pathParameters['id'] ?? '',
            apiClient: orderApiClient,
            realtimeConnector: orderRealtimeConnector ?? SseService.connect,
            mapTileProvider: mapTileProvider,
          ),
        ),
        GoRoute(
          path: '/intercity/request/:id',
          builder: (context, state) => IntercityRequestPage(
            key: ValueKey(state.uri.toString()),
            apiClient: orderApiClient,
            requestId: state.pathParameters['id'] ?? '',
          ),
        ),
        GoRoute(
          path: '/market/request/:id',
          builder: (context, state) => IntercityRequestPage(
            key: ValueKey(state.uri.toString()),
            apiClient: orderApiClient,
            requestId: state.pathParameters['id'] ?? '',
          ),
        ),
        GoRoute(
          path: '/referral-account',
          builder: (context, state) => const ReferralAccountPage(),
        ),
        GoRoute(
          path: '/profile',
          builder: (context, state) => const ProfilePage(),
        ),
        GoRoute(
          path: '/profile/payments',
          builder: (context, state) => const WalletPage(paymentsOnly: true),
        ),
        GoRoute(
          path: '/profile/:stage',
          builder: (context, state) => ProfilePage(
            routeStage: state.pathParameters['stage'],
          ),
        ),
        GoRoute(
          path: '/wallet',
          builder: (context, state) => const WalletPage(),
        ),
        GoRoute(
          path: '/orders-history',
          builder: (context, state) => const OrdersHistoryPage(),
        ),
        GoRoute(
          path: '/orders-history/:stage',
          builder: (context, state) => OrdersHistoryPage(
            routeStage: state.pathParameters['stage'],
          ),
        ),
        GoRoute(
          path: '/driver/home',
          builder: (context, state) => DriverHomePage(
              key: ValueKey(state.uri.toString()),
              initialOffer: state.extra is DriverOfferLaunch
                  ? state.extra as DriverOfferLaunch
                  : null,
              deferInvitationTap: () =>
                  driverInvitationNavigation?.handlesCurrentPage == true,
              mapTileProvider: mapTileProvider),
        ),
        GoRoute(
          path: '/driver/home/:stage',
          builder: (context, state) => DriverHomePage(
            mapTileProvider: mapTileProvider,
            routeStage: state.pathParameters['stage'],
            deferInvitationTap: () =>
                driverInvitationNavigation?.handlesCurrentPage == true,
          ),
        ),
        GoRoute(
          path: '/driver/verification',
          builder: (context, state) =>
              DriverVerificationPage(apiClient: driverVerificationApiClient),
        ),
        GoRoute(
          path: '/driver/verification/:stage',
          builder: (context, state) => DriverVerificationPage(
            apiClient: driverVerificationApiClient,
            routeStage: state.pathParameters['stage'],
          ),
        ),
        GoRoute(
          path: '/driver/trip-create',
          builder: (context, state) => const DriverTripCreatePage(),
        ),
        GoRoute(
          path: '/driver/trip-create/:stage',
          builder: (context, state) => DriverTripCreatePage(
            routeStage: state.pathParameters['stage'],
          ),
        ),
        GoRoute(
          path: '/driver/wallet',
          builder: (context, state) => const DriverWalletPage(),
        ),
        GoRoute(
          path: '/driver/wallet/:stage',
          builder: (context, state) => DriverWalletPage(
            routeStage: state.pathParameters['stage'],
          ),
        ),
        GoRoute(
          path: '/driver/profile',
          builder: (context, state) => const DriverProfilePage(),
        ),
        GoRoute(
          path: '/driver/earnings',
          builder: (context, state) => const DriverEarningsPage(),
        ),
      ],
    );

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(
      child: AppBootstrap(
    initialize: _initializeApp,
    child: IntercityApp(),
  )));
  WidgetsBinding.instance.addPostFrameCallback((_) => removeWebSplash());
}

Future<void> _initializeApp() async {
  await LocalizationService.init();
  await ApiClient.init();
  unawaited(InstallReferral.restore());
  unawaited(_initializeBackgroundServices());
}

Future<void> _initializeBackgroundServices() async {
  try {
    await PushNotificationsService.instance.init();
  } catch (_) {
    // Notifications should never block first paint or routing.
  }
}

class IntercityApp extends ConsumerStatefulWidget {
  const IntercityApp({super.key});

  @override
  ConsumerState<IntercityApp> createState() => _IntercityAppState();
}

class _IntercityAppState extends ConsumerState<IntercityApp> {
  final _authReturn = AuthReturn();
  @override
  void initState() {
    super.initState();
    LocalizationService.notifier.addListener(_onLanguageChanged);
    unawaited(_bindNativeReferrals());
    unawaited(_authReturn.start((mode) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _router
              .go(mode == 'recover' ? '/forgot-password' : '/linked-accounts');
        }
      });
    }));
  }

  void _onLanguageChanged() => setState(() {});

  static const _referralLinks = MethodChannel('intercity/referral_links');

  void _openNativeReferral(Object? code) {
    if (code is! String || !RegExp(r'^[A-Za-z0-9]{1,64}$').hasMatch(code)) {
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      if (!mounted) return;
      try {
        // Referral codes apply only to registration. Do not take a signed-in
        // account through startup (or interrupt its current trip).
        final token =
            await SecureApiTokenStore().read(AppConstants.accessTokenKey);
        if (token != null && token.isNotEmpty) return;
      } catch (_) {
        // Without a reliable session check, preserve the current screen.
        return;
      }
      if (mounted) _router.go('/ref/$code');
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  bool get _hasNativeReferralLinks =>
      !kIsWeb &&
      [TargetPlatform.android, TargetPlatform.iOS]
          .contains(defaultTargetPlatform);

  Future<void> _bindNativeReferrals() async {
    if (!_hasNativeReferralLinks) return;
    _referralLinks.setMethodCallHandler((call) async {
      if (call.method == 'onReferral') {
        _openNativeReferral(call.arguments);
      }
    });
    try {
      _openNativeReferral(
          await _referralLinks.invokeMethod<Object?>('initialReferral'));
    } on MissingPluginException {
      // Still support referral restoration from Google Play.
    } on PlatformException {
      // The native invitation must not prevent normal app startup.
    }
  }

  @override
  void dispose() {
    LocalizationService.notifier.removeListener(_onLanguageChanged);
    _authReturn.dispose();
    if (_hasNativeReferralLinks) {
      _referralLinks.setMethodCallHandler(null);
    }
    super.dispose();
  }

  final _chatMessenger = GlobalKey<ScaffoldMessengerState>();
  final _driverInvitationNavigation = DriverInvitationNavigation();
  late final GoRouter _router = createRouter(
    initialLocation: _initialLocationFromUri(),
    driverInvitationNavigation: _driverInvitationNavigation,
    disableAuthRedirect:
        const bool.fromEnvironment('INTERCITY_DISABLE_AUTH_REDIRECT'),
  );

  String _initialLocationFromUri() {
    final uri = Uri.base;
    if (uri.path.isEmpty || uri.path == '/') return '/startup';
    return uri.hasQuery ? '${uri.path}?${uri.query}' : uri.path;
  }

  @override
  Widget build(BuildContext context) {
    final mode = ref.watch(themeControllerProvider);
    final urlDarkOverride = Uri.base.toString().contains('dark=1');
    final urlLightOverride = Uri.base.toString().contains('light=1');
    return MaterialApp.router(
      title: 'INTERCITY',
      scaffoldMessengerKey: _chatMessenger,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: urlLightOverride
          ? ThemeMode.light
          : urlDarkOverride
              ? ThemeMode.dark
              : switch (mode) {
                  AppThemeMode.light => ThemeMode.light,
                  AppThemeMode.dark => ThemeMode.dark,
                  AppThemeMode.system => ThemeMode.system,
                },
      locale: Locale(LocalizationService.currentLanguage == AppLanguage.kazakh
          ? 'kk'
          : 'ru'),
      supportedLocales: const [
        Locale('ru'),
        Locale('kk'),
        Locale('en'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
      ],
      builder: (context, child) {
        final mediaQuery = MediaQuery.of(context);
        return MediaQuery(
          data: mediaQuery.copyWith(textScaler: TextScaler.noScaling),
          child: StoreUpdateGate(
            child: Listener(
              onPointerDown: (_) => unawaited(TripStatusSound.prepare()),
              child: _ModeSwitcherOverlay(
                router: _router,
                messengerKey: _chatMessenger,
                driverInvitationNavigation: _driverInvitationNavigation,
                child: ValueListenableBuilder<bool>(
                  valueListenable: ReviewDemo.active,
                  builder: (context, demo, _) {
                    final content = child ?? const SizedBox.shrink();
                    if (!demo) return content;
                    return Column(children: [
                      const SafeArea(
                          bottom: false,
                          child: Material(
                              color: Color(0xFF5A28A6),
                              child: SizedBox(
                                  width: double.infinity,
                                  child: Padding(
                                      padding: EdgeInsets.all(8),
                                      child: Text(
                                          'Демонстрация • тестовые данные',
                                          textAlign: TextAlign.center,
                                          style: TextStyle(
                                              color: Colors.white,
                                              fontSize: 13)))))),
                      Expanded(child: content),
                    ]);
                  },
                ),
              ),
            ),
          ),
        );
      },
      routerConfig: _router,
    );
  }
}

class _ModeSwitcherOverlay extends StatefulWidget {
  const _ModeSwitcherOverlay({
    required this.router,
    required this.messengerKey,
    required this.driverInvitationNavigation,
    required this.child,
  });

  final GoRouter router;
  final GlobalKey<ScaffoldMessengerState> messengerKey;
  final DriverInvitationNavigation driverInvitationNavigation;
  final Widget child;

  @override
  State<_ModeSwitcherOverlay> createState() => _ModeSwitcherOverlayState();
}

class _ModeSwitcherOverlayState extends State<_ModeSwitcherOverlay>
    with WidgetsBindingObserver {
  SseConnection? _chatConnection;
  StreamSubscription<Map<String, dynamic>>? _chatSub,
      _chatNoticeSub,
      _chatTapSub;
  Timer? _chatRetry;
  bool _chatConnecting = false;
  int _chatGeneration = 0;
  String _path = '';

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _chatNoticeSub = ChatMessageNotices.shared.events.listen(_showChatNotice);
    _chatTapSub = PushNotificationsService.instance.onNotificationPayload
        .listen((payload) {
      if (payload['type'] == 'chat_message') {
        final route = typedChatNoticeRoute(payload);
        if (route != null) _openChatNotice(route);
      } else if (payload['type'] == 'intercity_invitation') {
        unawaited(
            widget.driverInvitationNavigation.open(widget.router, payload));
      }
    });
    _syncPath();
    widget.router.routerDelegate.addListener(_syncPath);
  }

  @override
  void didUpdateWidget(covariant _ModeSwitcherOverlay oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.router == widget.router) return;
    oldWidget.router.routerDelegate.removeListener(_syncPath);
    widget.router.routerDelegate.addListener(_syncPath);
    _syncPath();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _chatRetry?.cancel();
    unawaited(_chatNoticeSub?.cancel());
    unawaited(_chatTapSub?.cancel());
    unawaited(_closeChatEvents());
    widget.router.routerDelegate.removeListener(_syncPath);
    super.dispose();
  }

  void _syncPath() {
    final next = widget.router.routerDelegate.currentConfiguration.uri.path;
    if (next == _path) return;
    unawaited(TechnicalTelemetry.screenOpened(next));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_connectChatEvents());
    });
    if (mounted) {
      setState(() => _path = next);
    } else {
      _path = next;
    }
  }

  bool get _chatEnabled =>
      _path.isNotEmpty &&
      ![
        '/login',
        '/register',
        '/startup',
        '/onboarding',
        '/forgot-password',
        '/admin',
        '/ref/'
      ].any(_path.startsWith);
  bool get _foreground =>
      WidgetsBinding.instance.lifecycleState == null ||
      WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_connectChatEvents());
    } else {
      unawaited(_closeChatEvents());
    }
  }

  Future<void> _closeChatEvents({bool retry = false}) async {
    _chatGeneration++;
    _chatRetry?.cancel();
    final sub = _chatSub, connection = _chatConnection;
    _chatSub = null;
    _chatConnection = null;
    await sub?.cancel();
    await connection?.close();
    if (retry) _scheduleChatRetry();
  }

  void _scheduleChatRetry() {
    if (!mounted ||
        !_chatEnabled ||
        !_foreground ||
        _chatRetry?.isActive == true) {
      return;
    }
    _chatRetry = Timer(
        const Duration(seconds: 4), () => unawaited(_connectChatEvents()));
  }

  Future<void> _connectChatEvents() async {
    if (!mounted || !_chatEnabled || !_foreground) {
      await _closeChatEvents();
      return;
    }
    if (_chatConnecting || _chatConnection != null) return;
    _chatConnecting = true;
    final generation = _chatGeneration;
    try {
      final connection = await SseService.connect('/realtime/me/stream');
      if (!mounted ||
          generation != _chatGeneration ||
          !_chatEnabled ||
          !_foreground) {
        await connection?.close();
        return;
      }
      if (connection == null) {
        await _closeChatEvents(retry: true);
        return;
      }
      _chatConnection = connection;
      _chatSub = connection.stream.listen((event) {
        final data = event['data'];
        if (data is Map &&
            data['type'] == 'chat.message.created' &&
            data['payload'] is Map) {
          unawaited(ChatMessageNotices.shared
              .notify(Map<String, dynamic>.from(data['payload'] as Map)));
        }
      },
          onDone: () => unawaited(_closeChatEvents(retry: true)),
          onError: (Object _) => unawaited(_closeChatEvents(retry: true)));
    } catch (_) {
      await _closeChatEvents(retry: true);
    } finally {
      _chatConnecting = false;
      // A pending connection can finish after pause/resume invalidated its
      // generation. Resume must still get a retry when no stream was retained.
      if (_chatConnection == null) _scheduleChatRetry();
    }
  }

  void _openChatNotice(String route) {
    widget.router.routerDelegate.navigatorKey.currentState
        ?.popUntil((route) => route is PageRoute);
    widget.router.go(route);
  }

  void _showChatNotice(Map<String, dynamic> notice) {
    if (!mounted ||
        !_chatEnabled ||
        !_foreground ||
        ChatMessageNotices.shared.openThreads.contains(
            ChatMessageNotices.threadKey(
                '${notice['kind']}', '${notice['orderId']}'))) {
      return;
    }
    widget.messengerKey.currentState?.showSnackBar(SnackBar(
        content: Text('${notice['body'] ?? 'Новое сообщение в чате'}'),
        action: SnackBarAction(
            label: 'Открыть',
            onPressed: () => _openChatNotice('${notice['route']}'))));
  }

  bool get _showSwitcher {
    if (_path.startsWith('/admin') ||
        _path.startsWith('/login') ||
        _path.startsWith('/startup') ||
        _path.startsWith('/onboarding') ||
        _path.startsWith('/register') ||
        _path.startsWith('/forgot-password') ||
        _path.startsWith('/ref/')) {
      return false;
    }
    return _path.startsWith('/driver') ||
        _path.startsWith('/order') ||
        _path.startsWith('/intercity') ||
        _path.startsWith('/market') ||
        _path.startsWith('/profile') ||
        _path.startsWith('/wallet') ||
        _path.startsWith('/orders-history');
  }

  @override
  Widget build(BuildContext context) {
    final isDriver = _path.startsWith('/driver');
    final child = _showSwitcher
        ? Padding(
            padding: const EdgeInsets.only(top: 34),
            child: widget.child,
          )
        : widget.child;
    return Stack(
      children: [
        child,
        if (_showSwitcher)
          Positioned(
            top: MediaQuery.paddingOf(context).top + 8,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(child: _ModeBadge(isDriver: isDriver)),
            ),
          ),
      ],
    );
  }
}

class _ModeBadge extends StatelessWidget {
  const _ModeBadge({required this.isDriver});

  final bool isDriver;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final label = isDriver ? 'Режим водителя' : 'Режим пассажира';
    return Material(
      color: Colors.transparent,
      child: Container(
        height: 28,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(
          color: dark ? const Color(0xEE11101D) : const Color(0xEEFFFFFF),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: dark ? const Color(0xFF2B2340) : const Color(0xFFE6DDF8),
          ),
          boxShadow: const [
            BoxShadow(
              color: Color(0x26000000),
              blurRadius: 18,
              offset: Offset(0, 8),
            ),
          ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF8A3FFC),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: dark ? Colors.white : const Color(0xFF211B32),
                fontSize: 12,
                fontWeight: FontWeight.w800,
                decoration: TextDecoration.none,
              ),
            ),
          ],
        ),
      ),
    );
  }
}
