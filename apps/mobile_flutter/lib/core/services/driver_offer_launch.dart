/// An authenticated launch intent transported only in the in-memory router.
class DriverOfferLaunch {
  DriverOfferLaunch(String orderId) : _orderId = orderId;

  String? _orderId;

  String? takeOrderId() {
    final orderId = _orderId;
    _orderId = null;
    return orderId;
  }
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

  Future<String?> take() async {
    if (_taken) return null;
    _taken = true;
    final launchOrderIds = await Future.wait([
      _readOrderId(readLocal),
      _readOrderId(readRemote),
    ]);
    // A local plugin that explicitly reports starting this app takes precedence.
    return launchOrderIds[0] ?? launchOrderIds[1];
  }

  Future<String?> _readOrderId(DriverOfferPayloadReader read) async {
    try {
      final payload = await Future.sync(read).timeout(sourceTimeout);
      final type = payload?['type']?.toString().trim().toLowerCase();
      if (type != 'driver_offer' && type != 'order_offer') return null;
      final raw = payload?['orderId'];
      if (raw is! String) return null;
      final orderId = raw.trim();
      if (!RegExp(r'^[A-Za-z0-9_-]{1,128}$').hasMatch(orderId)) return null;
      return orderId;
    } catch (_) {
      return null;
    }
  }
}
