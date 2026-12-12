import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../api/api_client.dart';
import '../services/driver_offer_launch.dart';
import 'driver_entry.dart';

/// Personal invitation taps from driver utility pages only. The driver home
/// has its own listener and must never be replaced over an active ride.
class DriverInvitationNavigation extends NavigatorObserver {
  static const _safePages = {
    '/driver/wallet',
    '/driver/profile',
    '/driver/earnings',
  };

  Route<dynamic>? _top;
  int _navigationVersion = 0;
  int _tapVersion = 0;

  @override
  void didChangeTop(Route<dynamic> topRoute, Route<dynamic>? previousTopRoute) {
    _top = topRoute;
    _navigationVersion++;
  }

  bool get handlesCurrentPage =>
      _top is PageRoute<dynamic> &&
      _safePages.contains(_top?.settings.name) &&
      _top?.isCurrent == true;

  bool _coversActiveTrip(GoRouter router) {
    // GoRouter’s base URI remains on the trip when a utility page was
    // imperatively pushed above it. Leave that navigation stack in place.
    final base = router.routerDelegate.currentConfiguration.uri;
    return base.path == '/driver/home/active' ||
        (base.path == '/driver/home' &&
            (base.queryParameters.containsKey('orderId') ||
                base.queryParameters.containsKey('intercityRequestId')));
  }

  Future<void> open(
    GoRouter router,
    Map<String, dynamic> payload, {
    ApiClient? apiClient,
  }) async {
    final invitation = parseDriverOfferLaunch(payload);
    final source = _top;
    if (invitation?.isInvitation != true ||
        source == null ||
        !handlesCurrentPage ||
        _coversActiveTrip(router)) {
      return;
    }

    final navigationVersion = _navigationVersion;
    final tapVersion = ++_tapVersion;
    final api = apiClient ?? ApiClient();
    try {
      final result = await api.get('/me').timeout(const Duration(seconds: 3));
      final user = result.data;
      if (user is! Map ||
          user['role']?.toString().toUpperCase() != 'DRIVER' ||
          (user['id']?.toString().trim() ?? '').isEmpty ||
          navigationVersion != _navigationVersion ||
          tapVersion != _tapVersion) {
        return;
      }
      if (await driverEntryRedirect(api).timeout(const Duration(seconds: 3)) !=
          null) {
        return;
      }
      if (!source.isCurrent ||
          _coversActiveTrip(router) ||
          navigationVersion != _navigationVersion ||
          tapVersion != _tapVersion) {
        return;
      }
      router.go('/driver/home', extra: invitation);
    } catch (_) {
      // A tap must not bypass authorization or navigate after a failed check.
    }
  }
}
