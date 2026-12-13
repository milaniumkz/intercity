import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intercity_mobile/core/services/text_to_speech_service_native.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('native navigation forwards the slower rate to the speech engine',
      () async {
    const channel = MethodChannel('flutter_tts');
    final calls = <MethodCall>[];
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return 1;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await createTextToSpeechService().setSpeechRate(0.65);
    final rate = calls.singleWhere((c) => c.method == 'setSpeechRate').arguments
        as double;
    expect(rate, closeTo(0.585, 0.0001));
    expect(rate, lessThan(0.9 * 0.9));
  });
}
