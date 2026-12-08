import 'driver_offer_sound.dart';

/// The same transition may arrive through FCM, SSE and polling.
class TripStatusSound {
  static final Set<String> _played = {};
  static Future<void> prepare() => DriverOfferSound.prepareStatus();
  static Future<void> playOnce(String tripId, String status) async {
    final canonical = status;
    if (!_played.add('$tripId:$canonical')) return;
    if (_played.length > 200) _played.remove(_played.first);
    await DriverOfferSound.playStatus();
  }
}
