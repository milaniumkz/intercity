import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Navigation hints only; OAuth codes and recovery grants never enter app links.
class AuthReturn {
  static const channel = MethodChannel('intercity/auth_session');
  bool _active = true;

  Future<void> start(void Function(String) navigate) async {
    if (kIsWeb ||
        ![TargetPlatform.iOS, TargetPlatform.android]
            .contains(defaultTargetPlatform)) {
      return;
    }
    void accept(dynamic mode) {
      if (_active && (mode == 'recover' || mode == 'link')) {
        navigate(mode as String);
      }
    }

    channel.setMethodCallHandler((call) async {
      if (call.method == 'onReturn') accept(call.arguments);
    });
    try {
      accept(await channel.invokeMethod<String>('getInitialReturn'));
    } on PlatformException catch (_) {
      // Older installed binaries do not support verified account links.
    } on MissingPluginException catch (_) {
      // Non-device test runners do not register the native channel.
    }
  }

  void dispose() {
    _active = false;
    channel.setMethodCallHandler(null);
  }
}
