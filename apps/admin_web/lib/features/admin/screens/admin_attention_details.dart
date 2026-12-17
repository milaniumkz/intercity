import 'package:flutter/material.dart';

import '../../../core/api/admin_api_client.dart';
import 'admin_people_page.dart';

class AdminAttentionDetails extends StatefulWidget {
  const AdminAttentionDetails({super.key, required this.id});
  final String id;

  @override
  State<AdminAttentionDetails> createState() => _AdminAttentionDetailsState();
}

class _AdminAttentionDetailsState extends State<AdminAttentionDetails> {
  late Future<Map> _details = _load();
  final _note = TextEditingController();
  String? _error;
  bool _saving = false;
  String get _path => '/admin/attention/${Uri.encodeComponent(widget.id)}';

  Future<Map> _load() async =>
      (await AdminApiClient.instance.get('$_path/details')).data as Map;

  @override
  void dispose() {
    _note.dispose();
    super.dispose();
  }

  Future<void> _review(String status, Map technical) async {
    if (_saving) return;
    if (_note.text.trim().length < 5) {
      setState(() => _error = 'Опишите результат проверки или следующий шаг.');
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await AdminApiClient.instance.post('$_path/review', data: {
        'status': status,
        'note': _note.text.trim(),
        'lastAt': technical['lastAt'],
      });
      if (mounted) Navigator.pop(context, true);
    } catch (error) {
      if (mounted) setState(() => _error = recordError(error));
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _event(BuildContext context, Map event) {
    final user = event['user'] as Map?;
    return Card(
        child: Padding(
      padding: const EdgeInsets.all(12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${event['action']}',
            style: Theme.of(context).textTheme.titleSmall),
        Text(recordTime(event['at'])),
        Text('${event['description']}'),
        Text([
          if (event['status'] != null) 'Код ответа ${event['status']}',
          '${event['platform']}',
          if (event['version'] != null) 'Версия ${event['version']}',
        ].join(' · ')),
        if (event['endpoint'] != null) SelectableText('${event['endpoint']}'),
        if (user == null) Text('${event['userState']}'),
        if (user != null)
          TextButton.icon(
            onPressed: () => Navigator.pop(context,
                '/person/${Uri.encodeComponent(user['id'] as String)}'),
            icon: const Icon(Icons.person_outline),
            label: Text('${user['name']} · ${user['phone']}'),
          ),
      ]),
    ));
  }

  @override
  Widget build(BuildContext context) => FutureBuilder<Map>(
        future: _details,
        builder: (context, result) {
          final data = result.data;
          final technical = data?['technical'] as Map?;
          final route = data?['relatedRoute'] as String?;
          final handling = data?['handling'] as Map?;
          final summary = data?['summary'] as Map?;
          final status = handling?['status'];
          final canReview = handling?['canManage'] == true &&
              status != 'RESOLVED' &&
              status != 'NOT_CONFIRMED' &&
              status != 'REJECTED';
          final userRoute = data?['userId'] is String
              ? '/person/${Uri.encodeComponent(data!['userId'] as String)}'
              : null;
          return AlertDialog(
            title: Text(data?['title']?.toString() ?? 'Карточка проблемы'),
            content: SizedBox(
              width: 660,
              child: result.connectionState != ConnectionState.done
                  ? const LinearProgressIndicator()
                  : result.hasError
                      ? Text(recordError(result.error!))
                      : SingleChildScrollView(
                          child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text('${data?['description'] ?? ''}'),
                            if (data?['createdAt'] != null)
                              Text(
                                  'Уведомление от ${recordTime(data!['createdAt'])}'),
                            if (summary != null) ...[
                              Text(
                                  'Сумма ${recordMoney(summary['amount'], '${summary['currency']}')}'),
                              Text(
                                  'Заявка от ${recordTime(summary['createdAt'])}'),
                            ],
                            if (handling != null) ...[
                              Text(const {
                                    'NEW': 'Ожидает разбора',
                                    'IN_REVIEW': 'В работе',
                                    'CONFIRMED': 'Проблема подтверждена',
                                    'NOT_CONFIRMED':
                                        'Проблема не подтвердилась',
                                    'RESOLVED': 'Решено',
                                  }[status] ??
                                  'Статус не определён'),
                              if (handling['note'] != null)
                                Text(
                                    'Последний комментарий · ${handling['note']}'),
                            ],
                            if (technical != null) ...[
                              const SizedBox(height: 12),
                              Text(
                                  'Первый случай ${recordTime(technical['firstAt'])}'),
                              Text(
                                  'Последний случай ${recordTime(technical['lastAt'])} · повторений ${technical['count']}'),
                              if (technical['cause'] != null)
                                Text('Причина · ${technical['cause']}'),
                              if (technical['fixedVersion'] != null)
                                Text(
                                    'Версия исправления ${technical['fixedVersion']}'),
                              const SizedBox(height: 12),
                              Text('Последние события',
                                  style:
                                      Theme.of(context).textTheme.titleMedium),
                              if ((technical['events'] as List).isEmpty)
                                const Text('Связанные события отсутствуют.'),
                              for (final raw in technical['events'] as List)
                                _event(context, raw as Map),
                            ],
                            if (canReview)
                              Padding(
                                  padding: const EdgeInsets.only(top: 12),
                                  child: TextField(
                                    controller: _note,
                                    enabled: !_saving,
                                    maxLength: 1000,
                                    minLines: 2,
                                    maxLines: 4,
                                    decoration: const InputDecoration(
                                        labelText:
                                            'Что проверили или исправили'),
                                  )),
                            if (_error != null)
                              Text(_error!,
                                  style: TextStyle(
                                      color:
                                          Theme.of(context).colorScheme.error)),
                          ],
                        )),
            ),
            actions: [
              if (result.hasError)
                TextButton(
                    onPressed: () => setState(() => _details = _load()),
                    child: const Text('Повторить')),
              if (userRoute != null && userRoute != route)
                TextButton(
                    onPressed: () => Navigator.pop(context, userRoute),
                    child: const Text('Карточка пользователя')),
              if (route != null &&
                  route.startsWith('/') &&
                  !route.startsWith('//'))
                TextButton(
                    onPressed: () => Navigator.pop(context, route),
                    child: const Text('Перейти к обработке')),
              if (canReview) ...[
                if (status != 'IN_REVIEW')
                  OutlinedButton(
                      onPressed: _saving
                          ? null
                          : () => _review('IN_REVIEW', handling!),
                      child: const Text('Взять в работу')),
                FilledButton(
                    onPressed:
                        _saving ? null : () => _review('RESOLVED', handling!),
                    child: const Text('Отметить решённой')),
              ],
              TextButton(
                  onPressed: _saving ? null : () => Navigator.pop(context),
                  child: const Text('Закрыть')),
            ],
          );
        },
      );
}
