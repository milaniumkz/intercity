import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/api/admin_api_client.dart';

class WhatsappPhoto extends StatefulWidget {
  const WhatsappPhoto({super.key, required this.path});

  final String path;

  @override
  State<WhatsappPhoto> createState() => _WhatsappPhotoState();
}

class _WhatsappPhotoState extends State<WhatsappPhoto> {
  late Future<Uint8List> _photo = _load();

  Future<Uint8List> _load() =>
      AdminApiClient.instance.readPrivateBytes(widget.path);

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
        future: _photo,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return TextButton.icon(
              onPressed: () => setState(() => _photo = _load()),
              icon: const Icon(Icons.refresh),
              label: const Text('Загрузить фото'),
            );
          }
          final bytes = snapshot.data;
          if (bytes == null) {
            return const SizedBox(
              height: 96,
              width: 160,
              child: Center(child: CircularProgressIndicator()),
            );
          }
          return InkWell(
            onTap: () => showDialog<void>(
              context: context,
              builder: (context) => Dialog(
                child: Stack(alignment: Alignment.topRight, children: [
                  SizedBox(
                    width: 980,
                    height: 700,
                    child: InteractiveViewer(
                      maxScale: 5,
                      child: Image.memory(bytes, fit: BoxFit.contain),
                    ),
                  ),
                  IconButton.filledTonal(
                    tooltip: 'Закрыть фото',
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Icons.close),
                  ),
                ]),
              ),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: Image.memory(
                bytes,
                width: 250,
                height: 168,
                cacheWidth: 500,
                fit: BoxFit.cover,
                errorBuilder: (_, error, stack) =>
                    const Text('Не удалось открыть фото'),
              ),
            ),
          );
        },
      );
}
