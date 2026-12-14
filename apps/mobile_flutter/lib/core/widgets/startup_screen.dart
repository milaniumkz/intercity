import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// Draw the artwork before storage, authentication or other startup work.
class AppBootstrap extends StatefulWidget {
  const AppBootstrap(
      {super.key, required this.initialize, required this.child});

  final Future<void> Function() initialize;
  final Widget child;

  @override
  State<AppBootstrap> createState() => _AppBootstrapState();
}

class _AppBootstrapState extends State<AppBootstrap> {
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) => _initialize());
  }

  Future<void> _initialize() async {
    if (mounted) setState(() => _failed = false);
    try {
      await widget.initialize();
      if (mounted) setState(() => _ready = true);
    } catch (_) {
      if (mounted) setState(() => _failed = true);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_ready) return widget.child;
    return Localizations(
      locale: const Locale('en'),
      delegates: const [
        DefaultMaterialLocalizations.delegate,
        DefaultWidgetsLocalizations.delegate
      ],
      child: Directionality(
        textDirection: TextDirection.ltr,
        child: AnnotatedRegion<SystemUiOverlayStyle>(
          value: const SystemUiOverlayStyle(
            statusBarColor: Colors.transparent,
            statusBarIconBrightness: Brightness.light,
            statusBarBrightness: Brightness.dark,
            systemNavigationBarColor: Colors.transparent,
            systemNavigationBarIconBrightness: Brightness.light,
          ),
          child: Stack(fit: StackFit.expand, children: [
            const StartupArtwork(),
            if (_failed)
              SafeArea(
                child: Align(
                  alignment: Alignment.bottomCenter,
                  child: Material(
                    color: const Color(0xDD090814),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: TextButton(
                        onPressed: _initialize,
                        child: const Text(
                            'Не удалось запустить приложение. Повторить',
                            style: TextStyle(color: Colors.white)),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

/// Keep the whole brand visible on wide screens without empty side bars.
class StartupArtwork extends StatelessWidget {
  const StartupArtwork({super.key});

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (context, bounds) {
        final wide = bounds.maxWidth / bounds.maxHeight > 9 / 16;
        return Stack(fit: StackFit.expand, children: [
          const ColoredBox(color: Color(0xFF062986)),
          if (wide)
            ImageFiltered(
              imageFilter: ui.ImageFilter.blur(sigmaX: 14, sigmaY: 14),
              child: Image.asset('assets/branding/splash.jpg',
                  fit: BoxFit.cover,
                  excludeFromSemantics: true,
                  color: const Color(0x99062986),
                  colorBlendMode: BlendMode.srcATop),
            ),
          Image.asset('assets/branding/splash.jpg',
              key: const ValueKey('startup-artwork'),
              fit: wide ? BoxFit.contain : BoxFit.cover,
              alignment: Alignment.center,
              excludeFromSemantics: true),
        ]);
      });
}
