import 'package:audioplayers/audioplayers.dart';

class DriverOfferSound {
  static int _generation = 0;
  static final AudioPlayer _player = AudioPlayer();
  static final AudioPlayer _statusPlayer = AudioPlayer();

  static Future<void> prepare() =>
      _configure(_player, AndroidUsageType.notificationRingtone);

  static Future<void> prepareStatus() =>
      _configure(_statusPlayer, AndroidUsageType.notification);

  static Future<void> _configure(
      AudioPlayer player, AndroidUsageType usageType) async {
    try {
      await player.setAudioContext(AudioContext(
        android: AudioContextAndroid(
          contentType: AndroidContentType.sonification,
          usageType: usageType,
          audioFocus: AndroidAudioFocus.gainTransientMayDuck,
        ),
        iOS: AudioContextIOS(
            category: AVAudioSessionCategory.playback,
            options: const {AVAudioSessionOptions.duckOthers}),
      ));
    } catch (_) {}
  }

  static Future<void> playStatus() async {
    try {
      await prepareStatus();
      await _statusPlayer.play(AssetSource('sounds/intercity_status.wav'));
    } catch (_) {}
  }

  static Future<void> play() async {
    final generation = ++_generation;
    try {
      await prepare();
      if (generation != _generation) return;
      await _player.play(AssetSource('sounds/intercity_order.wav'), volume: 1);
    } catch (_) {}
  }

  static Future<void> stop() async {
    _generation++;
    try {
      await _player.stop();
    } catch (_) {}
  }
}
