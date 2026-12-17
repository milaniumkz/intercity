import 'dart:async';

import 'core/services/admin_push_registration.dart';
import 'features/admin/screens/whatsapp_dialogs_page.dart';
import 'features/admin/screens/whatsapp_page.dart';
import 'features/admin/screens/admin_attention_page.dart';
import 'features/admin/screens/admin_identity_history_page.dart';
import 'features/admin/screens/admin_people_page.dart';
import 'features/admin/screens/admin_tax_registry_page.dart';
import 'features/admin/screens/admin_trip_reviews_page.dart';
import 'features/admin/screens/admin_rating_reviews_page.dart';
import 'package:flutter/material.dart';
import 'core/api/admin_api_client.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'features/admin/screens/admin_login_page.dart';
import 'features/admin/screens/admin_dashboard_page.dart';

void main() {
  runApp(const ProviderScope(child: IntercityAdminApp()));
}

class IntercityAdminApp extends StatefulWidget {
  const IntercityAdminApp({super.key});

  @override
  State<IntercityAdminApp> createState() => _IntercityAdminAppState();
}

class _IntercityAdminAppState extends State<IntercityAdminApp> {
  final _navigatorKey = GlobalKey<NavigatorState>();
  bool _redirectScheduled = false;
  late final AppLifecycleListener _pushLifecycle;

  @override
  void initState() {
    super.initState();
    AdminApiClient.sessionExpired.addListener(_onSessionExpired);
    _pushLifecycle = AppLifecycleListener(
      onResume: () => unawaited(AdminPushRegistration.restore()),
    );
    unawaited(AdminPushRegistration.restore());
  }

  void _onSessionExpired() {
    if (_redirectScheduled) return;
    _redirectScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _redirectScheduled = false;
      if (!mounted) return;
      final destination = adminPanelDestination(Uri.base.fragment);
      if (Uri.base.fragment == '/login') return;
      _navigatorKey.currentState?.pushNamedAndRemoveUntil(
        '/login',
        (_) => false,
        arguments: destination,
      );
    });
    WidgetsBinding.instance.scheduleFrame();
  }

  @override
  void dispose() {
    _pushLifecycle.dispose();
    AdminApiClient.sessionExpired.removeListener(_onSessionExpired);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = ColorScheme.fromSeed(
      seedColor: const Color(0xFF0F5B7A),
      brightness: Brightness.light,
    );
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'INTERCITY Админка',
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: scheme,
        scaffoldBackgroundColor: const Color(0xFFF4F7FB),
        appBarTheme: AppBarTheme(
          centerTitle: false,
          backgroundColor: scheme.surface,
          foregroundColor: scheme.onSurface,
          elevation: 0,
        ),
        cardTheme: CardThemeData(
          elevation: 0,
          color: Colors.white,
          margin: EdgeInsets.zero,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(24),
            side: BorderSide(color: scheme.outlineVariant),
          ),
        ),
        inputDecorationTheme: InputDecorationTheme(
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: scheme.outlineVariant),
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(16),
            borderSide: BorderSide(color: scheme.outlineVariant),
          ),
        ),
      ),
      initialRoute:
          Uri.base.fragment.startsWith('/') ? Uri.base.fragment : '/login',
      onGenerateRoute: (settings) {
        final uri = Uri.tryParse(settings.name ?? '');
        if (uri == null) return null;
        Widget? page;
        if (uri.pathSegments.length == 2 &&
            uri.pathSegments.first == 'person') {
          page = AdminPersonPage(userId: uri.pathSegments.last);
        }
        if (uri.query.isNotEmpty) {
          page = switch (uri.path) {
            '/users' => const AdminPeoplePage(),
            '/drivers' => const AdminPeoplePage(drivers: true),
            '/trip-register' => const AdminTripRegisterPage(),
            '/identity-history' => const AdminIdentityHistoryPage(),
            '/whatsapp-dialogs' =>
              WhatsappDialogsPage(initialAlertId: uri.queryParameters['alert']),
            '/attention' => AdminAttentionPage(
                initialCategory: uri.queryParameters['category'],
                initialAlertId: uri.queryParameters['alert']),
            _ => page
          };
        }
        if (page == null) return null;
        return MaterialPageRoute(
            settings: RouteSettings(name: settings.name, arguments: {
              ...uri.queryParameters,
              ...(settings.arguments is Map ? (settings.arguments as Map) : {})
            }),
            builder: (_) => page!);
      },
      routes: {
        '/login': (context) => AdminLoginPage(
            destination: ModalRoute.of(context)?.settings.arguments as String?),
        '/dashboard': (context) => const AdminDashboardPage(),
        '/users': (context) => const AdminPeoplePage(),
        '/person': (context) => ModalRoute.of(context)?.settings.arguments
                is String
            ? AdminPersonPage(
                userId: ModalRoute.of(context)!.settings.arguments as String)
            : const AdminPeoplePage(),
        '/trip-register': (context) => const AdminTripRegisterPage(),
        '/drivers': (context) => const AdminPeoplePage(drivers: true),
        '/drivers/review': (context) =>
            const AdminPeoplePage(drivers: true, reviewOnly: true),
        '/cities': (context) => const AdminCitiesPage(),
        '/tariffs': (context) => const AdminTariffsPage(),
        '/whatsapp-dialogs': (context) {
          final args = ModalRoute.of(context)?.settings.arguments;
          return WhatsappDialogsPage(
            initialChat: args is Map ? args['chat'] as String? : null,
            initialName: args is Map ? args['name'] as String? : null,
          );
        },
        '/whatsapp': (context) => const WhatsappPage(),
        '/settings': (context) => const AdminSettingsPage(),
        '/topups': (context) => const AdminTopupsPage(),
        '/kaspi-payouts': (context) => const AdminPayoutsPage(kaspi: true),
        '/payouts': (context) => const AdminPayoutsPage(),
        '/identity-history': (context) => const AdminIdentityHistoryPage(),
        '/identity-reviews': (context) => const AdminPeoplePage(drivers: true),
        '/notifications': (context) => const AdminNotificationsPage(),
        '/attention': (_) => const AdminAttentionPage(),
        '/finance-audit': (context) => const AdminFinanceAuditPage(),
        '/orders': (context) => const AdminOrdersPage(),
        '/trip-reviews': (context) => const AdminTripReviewsPage(),
        '/tax-self-employed': (context) => const AdminTaxRegistryPage(),
        '/tax-ie': (context) => const AdminTaxRegistryPage(kind: 'IE'),
        '/rating-reviews': (context) => const AdminRatingReviewsPage(),
      },
    );
  }
}
