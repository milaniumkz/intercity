import 'dart:typed_data';

import 'package:flutter/material.dart';

import '../../../core/api/admin_api_client.dart';

const driverDocumentLabels = {
  'selfieUrl': 'Фото водителя',
  'passportUrl': 'Удостоверение личности',
  'driverLicenseUrl': 'Водительское удостоверение',
  'techPassportFrontUrl': 'Техпаспорт',
  'techPassportBackUrl': 'Техпаспорт, оборотная сторона',
};

Future<void> openDriverDocuments(BuildContext context, String userId) {
  return Navigator.of(context).push<void>(
    MaterialPageRoute(
      fullscreenDialog: true,
      builder: (_) => _DriverDocumentScreen(userId: userId),
    ),
  );
}

class _DriverDocumentScreen extends StatefulWidget {
  const _DriverDocumentScreen({required this.userId});
  final String userId;

  @override
  State<_DriverDocumentScreen> createState() => _DriverDocumentScreenState();
}

class _DriverDocumentScreenState extends State<_DriverDocumentScreen> {
  final _zoom = TransformationController();
  final _images = <String, Future<Uint8List>>{};
  late Future<Map> _documents = _load();
  int _selected = 0;

  Future<Map> _load() async {
    final response = await AdminApiClient.instance
        .get('/admin/people/${widget.userId}/documents');
    return response.data as Map? ?? {};
  }

  @override
  void dispose() {
    _zoom.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<Map>(
      future: _documents,
      builder: (context, documents) {
        const prefix = '/api/driver/docs/files/';
        final available = driverDocumentLabels.entries
            .where((entry) =>
                documents.data?[entry.key] is String &&
                (documents.data![entry.key] as String).startsWith(prefix))
            .toList();
        final current = available.isEmpty ? null : available[_selected];
        final path =
            current == null ? null : documents.data![current.key] as String;
        return Scaffold(
          backgroundColor: const Color(0xFF171A20),
          appBar: AppBar(
            title: Text(current?.value ?? 'Документы водителя'),
            actions: [
              if (path != null) ...[
                IconButton(
                  tooltip: 'Увеличить',
                  onPressed: () {
                    final scale = (_zoom.value.getMaxScaleOnAxis() * 1.5)
                        .clamp(1.0, 8.0)
                        .toDouble();
                    _zoom.value = Matrix4.diagonal3Values(scale, scale, 1);
                  },
                  icon: const Icon(Icons.zoom_in),
                ),
                IconButton(
                  tooltip: 'Сбросить масштаб',
                  onPressed: () => _zoom.value = Matrix4.identity(),
                  icon: const Icon(Icons.fit_screen),
                ),
              ],
              IconButton(
                tooltip: 'Закрыть',
                onPressed: () => Navigator.pop(context),
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          body: SafeArea(
            child: documents.connectionState != ConnectionState.done
                ? const Center(child: CircularProgressIndicator())
                : path == null
                    ? Center(
                        child: documents.hasError
                            ? TextButton(
                                onPressed: () =>
                                    setState(() => _documents = _load()),
                                child:
                                    const Text('Повторить загрузку документов'),
                              )
                            : const Text('Документы ещё не загружены',
                                style: TextStyle(color: Colors.white)),
                      )
                    : Column(
                        children: [
                          Expanded(
                            child: FutureBuilder<Uint8List>(
                              key: ValueKey(path),
                              future: _images.putIfAbsent(
                                  path,
                                  () => AdminApiClient.instance
                                      .readPrivateBytes(path.substring(4))),
                              builder: (context, image) {
                                if (image.connectionState !=
                                    ConnectionState.done) {
                                  return const Center(
                                      child: CircularProgressIndicator());
                                }
                                if (!image.hasData) {
                                  return Center(
                                      child: TextButton(
                                    onPressed: () =>
                                        setState(() => _images.remove(path)),
                                    child: const Text(
                                        'Повторить загрузку документа'),
                                  ));
                                }
                                return InteractiveViewer(
                                  transformationController: _zoom,
                                  minScale: 1,
                                  maxScale: 8,
                                  child: SizedBox.expand(
                                    child: Image.memory(
                                      image.data!,
                                      fit: BoxFit.contain,
                                      errorBuilder: (_, __, ___) => const Center(
                                          child: Text(
                                              'Не удалось открыть изображение',
                                              style: TextStyle(
                                                  color: Colors.white))),
                                    ),
                                  ),
                                );
                              },
                            ),
                          ),
                          Material(
                            child: Padding(
                              padding: const EdgeInsets.all(8),
                              child: Wrap(
                                alignment: WrapAlignment.center,
                                spacing: 8,
                                children: [
                                  for (var i = 0; i < available.length; i++)
                                    ChoiceChip(
                                      label: Text(available[i].value),
                                      selected: i == _selected,
                                      onSelected: (_) => setState(() {
                                        _selected = i;
                                        _zoom.value = Matrix4.identity();
                                      }),
                                    ),
                                ],
                              ),
                            ),
                          ),
                        ],
                      ),
          ),
        );
      },
    );
  }
}

Future<Map<String, dynamic>?> driverRejectionDialog(BuildContext context) {
  const options = {
    'passport': 'Удостоверение личности',
    'driverLicense': 'Водительское удостоверение',
    'techPassportFront': 'Техпаспорт',
  };
  final selected = <String>{};
  var reason = '';
  return showDialog<Map<String, dynamic>>(
    context: context,
    builder: (dialog) => StatefulBuilder(
      builder: (_, refresh) => AlertDialog(
        title: const Text('Вернуть анкету на исправление'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                minLines: 2,
                maxLines: 4,
                maxLength: 500,
                onChanged: (value) => refresh(() => reason = value.trim()),
                decoration: const InputDecoration(
                    labelText: 'Причина, которую увидит водитель'),
              ),
              for (final entry in options.entries)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(entry.value),
                  value: selected.contains(entry.key),
                  onChanged: (checked) => refresh(() {
                    if (checked == true) {
                      selected.add(entry.key);
                    } else {
                      selected.remove(entry.key);
                    }
                  }),
                ),
            ],
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: const Text('Назад')),
          FilledButton(
            onPressed: reason.length < 5 || selected.isEmpty
                ? null
                : () => Navigator.pop(dialog,
                    {'reason': reason, 'documentTypes': selected.toList()}),
            child: const Text('Отклонить и уведомить'),
          ),
        ],
      ),
    ),
  );
}
