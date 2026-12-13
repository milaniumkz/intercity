/// An authenticated launch intent transported only in the in-memory router.
class DriverOfferLaunch {
  DriverOfferLaunch(String orderId, {this.isInvitation = false})
      : _orderId = orderId;

  final bool isInvitation;

  String? _orderId;

  String? takeOrderId() {
    final orderId = _orderId;
    _orderId = null;
    return orderId;
  }
}

DriverOfferLaunch? parseDriverOfferLaunch(Map<String, dynamic>? payload) {
  final type = payload?['type']?.toString().trim().toLowerCase();
  final isInvitation = type == 'intercity_invitation';
  if (type != 'driver_offer' && type != 'order_offer' && !isInvitation) {
    return null;
  }
  final raw = payload?['orderId'];
  if (raw is! String) return null;
  final orderId = raw.trim();
  if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(orderId)) return null;
  return DriverOfferLaunch(orderId, isInvitation: isInvitation);
}

typedef DriverOfferPayloadReader = Future<Map<String, dynamic>?> Function();

/// Read each provider once. A missing or slow plugin must not block startup.
class InitialDriverOfferReader {
  InitialDriverOfferReader({
    required this.readLocal,
    required this.readRemote,
    this.sourceTimeout = const Duration(milliseconds: 1500),
  });

  final DriverOfferPayloadReader readLocal;
  final DriverOfferPayloadReader readRemote;
  final Duration sourceTimeout;
  bool _taken = false;

  Future<DriverOfferLaunch?> take() async {
    if (_taken) return null;
    _taken = true;
    final launches = await Future.wait([
      _readLaunch(readLocal),
      _readLaunch(readRemote),
    ]);
    // A local plugin that explicitly reports starting this app takes precedence.
    return launches[0] ?? launches[1];
  }

  Future<DriverOfferLaunch?> _readLaunch(DriverOfferPayloadReader read) async {
    try {
      return parseDriverOfferLaunch(
        await Future.sync(read).timeout(sourceTimeout),
      );
    } catch (_) {
      return null;
    }
  }
}
