import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/api_client.dart';

bool isNewerStoreVersion(String installed, String available) {
  final format = RegExp(r'^\d+(\.\d+){1,3}$');
  if (!format.hasMatch(installed) || !format.hasMatch(available)) return false;
  final current = installed.split('.').map(int.parse).toList();
  final latest = available.split('.').map(int.parse).toList();
  for (var i = 0; i < 4; i++) {
    final localPart = i < current.length ? current[i] : 0;
    final storePart = i < latest.length ? latest[i] : 0;
    if (localPart != storePart) return storePart > localPart;
  }
  return false;
}

class StoreUpdateGate extends StatefulWidget {
  const StoreUpdateGate({super.key, required this.child});

  final Widget child;

  @override
  State<StoreUpdateGate> createState() => _StoreUpdateGateState();
}

class _StoreUpdateGateState extends State<StoreUpdateGate> {
  static const _channel = MethodChannel('intercity/store_update');
  static final _playUrl = Uri.https('play.google.com', '/store/apps/details',
      {'id': 'com.milanium.intercity'});

  AppLifecycleListener? _lifecycle;
  Uri? _store;
  bool _checking = false;
  bool _opening = false;
  bool _openFailed = false;

  @override
  void initState() {
    super.initState();
    if (kIsWeb ||
        (defaultTargetPlatform != TargetPlatform.android &&
            defaultTargetPlatform != TargetPlatform.iOS)) {
      return;
    }
    _lifecycle = AppLifecycleListener(onResume: () => unawaited(_check()));
    unawaited(_check());
  }

  Future<void> _check() async {
    if (_checking) return;
    _checking = true;
    try {
      Uri? requiredStore;
      if (defaultTargetPlatform == TargetPlatform.android) {
        final needsUpdate = await _channel.invokeMethod<bool>('requiresUpdate');
        if (needsUpdate == null) return;
        if (needsUpdate) requiredStore = _playUrl;
      } else {
        final installed =
            await _channel.invokeMethod<String>('installedVersion');
        if (installed == null) return;
        final result = await ApiClient()
            .get('/app/ios-store-update')
            .timeout(const Duration(seconds: 8));
        final release = result.data;
        // A temporary lookup failure should not unlock a confirmed update.
        if (release is! Map) return;
        final latest = release['version'];
        final rawUrl = release['url'];
        if (latest is! String || rawUrl is! String) return;
        final uri = Uri.tryParse(rawUrl);
        if (uri == null ||
            uri.scheme != 'https' ||
            uri.host != 'apps.apple.com') {
          return;
        }
        if (isNewerStoreVersion(installed, latest)) requiredStore = uri;
      }
      if (mounted) setState(() => _store = requiredStore);
    } catch (_) {
      // The shop or platform service may be unreachable temporarily.
    } finally {
      _checking = false;
    }
  }

  Future<void> _update() async {
    final store = _store;
    if (store == null || _opening) return;
    setState(() {
      _opening = true;
      _openFailed = false;
    });
    try {
      final started = defaultTargetPlatform == TargetPlatform.android &&
          await _channel.invokeMethod<bool>('startUpdate') == true;
      if (!started &&
          !await launchUrl(store, mode: LaunchMode.externalApplication)) {
        if (mounted) setState(() => _openFailed = true);
      }
    } catch (_) {
      if (mounted) setState(() => _openFailed = true);
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  void dispose() {
    _lifecycle?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(fit: StackFit.expand, children: [
      ExcludeSemantics(
        excluding: _store != null,
        child: IgnorePointer(ignoring: _store != null, child: widget.child),
      ),
      if (_store != null)
        Material(
          color: Theme.of(context).colorScheme.surface,
          child: SafeArea(
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 380),
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.system_update, size: 44),
                      const SizedBox(height: 16),
                      Text('Обновите InterCity',
                          style: Theme.of(context).textTheme.headlineSmall,
                          textAlign: TextAlign.center),
                      const SizedBox(height: 8),
                      const Text(
                          'Чтобы продолжить, установите последнюю версию.',
                          textAlign: TextAlign.center),
                      const SizedBox(height: 20),
                      FilledButton(
                        onPressed: _opening ? null : _update,
                        child: const Text('Обновить'),
                      ),
                      if (_openFailed)
                        const Padding(
                          padding: EdgeInsets.only(top: 12),
                          child: Text(
                              'Не удалось открыть магазин. Попробуйте ещё раз.',
                              textAlign: TextAlign.center),
                        ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}
