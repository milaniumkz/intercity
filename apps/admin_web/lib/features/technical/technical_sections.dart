import 'package:flutter/material.dart';

import 'technical_api.dart';

class TechnicalHome extends StatelessWidget {
  const TechnicalHome({
    super.key,
    required this.api,
    required this.permissions,
    required this.onSignOut,
  });

  final TechnicalApi api;
  final Set<String> permissions;
  final VoidCallback onSignOut;

  @override
  Widget build(BuildContext context) {
    final sections = [
      ('Состояние сервисов', '/overview', Icons.monitor_heart_outlined),
      if (permissions.contains('events')) ...[
        (
          'Требуют внимания',
          '/attention',
          Icons.notification_important_outlined
        ),
        ('Проблемы', '/issues', Icons.warning_amber_outlined),
        ('Уведомления', '/notifications', Icons.notifications_outlined),
        ('Действия пользователей', '/activity', Icons.history),
        ('События', '/events', Icons.receipt_long_outlined),
      ],
      if (permissions.contains('personal')) ...[
        ('Пользователи', '/users', Icons.people_outline),
        ('Видеопроверки', '/identity-attempts', Icons.verified_user_outlined),
        ('Данные', '/data', Icons.dataset_outlined),
        ('Файлы', '/files', Icons.folder_outlined),
      ],
      if (permissions.contains('settings'))
        ('Настройки', '/settings', Icons.settings_outlined),
      if (permissions.containsAll({'settings', 'personal'}))
        ('Журнал аудита', '/audit', Icons.policy_outlined),
    ];
    return Scaffold(
      appBar: AppBar(
        title: const Text('Техническая панель'),
        actions: [
          IconButton(
            tooltip: 'Выйти',
            icon: const Icon(Icons.logout),
            onPressed: () async {
              try {
                await api.post('/logout', {});
              } catch (_) {
                // End the local session even if the network is unavailable.
              }
              await api.clear();
              onSignOut();
            },
          ),
        ],
      ),
      body: ListView(
        children: [
          for (final (title, path, icon) in sections)
            ListTile(
              title: Text(title),
              leading: Icon(icon),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => openTechnicalSection(context, api, title, path),
            ),
        ],
      ),
    );
  }
}

void openTechnicalSection(
    BuildContext context, TechnicalApi api, String title, String path) {
  Navigator.of(context).push(MaterialPageRoute<void>(
      builder: (_) => _SectionPage(api: api, title: title, path: path)));
}

class _SectionPage extends StatefulWidget {
  const _SectionPage({
    required this.api,
    required this.title,
    required this.path,
  });

  final TechnicalApi api;
  final String title;
  final String path;

  @override
  State<_SectionPage> createState() => _SectionPageState();
}

class _SectionPageState extends State<_SectionPage> {
  final _search = TextEditingController();
  late Future<dynamic> _pending;

  bool get _canSearch =>
      const {'/issues', '/users', '/events', '/activity'}.contains(widget.path);

  @override
  void initState() {
    super.initState();
    _pending = _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<dynamic> _load() => widget.api.get(widget.path, query: {
        if (_search.text.trim().isNotEmpty) 'search': _search.text.trim(),
        'take': 50,
      });

  Future<void> _reload() async {
    final pending = _load();
    setState(() => _pending = pending);
    try {
      await pending;
    } catch (_) {
      // FutureBuilder renders the service error.
    }
  }

  String? _rowPath(Map row) {
    final id = row['id'];
    final route = row['technicalRoute'];
    final issue = row['issueId'];
    final model = row['name'];
    if (widget.path == '/attention' && route is String) {
      final uri = Uri.tryParse('/$route');
      const supported = {
        'attention',
        'issues',
        'users',
        'data',
        'notifications',
        'activity',
        'events',
        'files',
        'identity',
      };
      if (uri == null ||
          uri.hasAuthority ||
          uri.pathSegments.isEmpty ||
          !supported.contains(uri.pathSegments.first)) {
        return null;
      }
      final record = uri.queryParameters['record'];
      if (uri.path.startsWith('/data/') && record != null) {
        return '${uri.path}/${Uri.encodeComponent(record)}';
      }
      return uri.path == '/identity' ? '/identity-attempts' : uri.path;
    }
    if (widget.path == '/notifications' && issue is String) {
      return '/issues/${Uri.encodeComponent(issue)}';
    }
    if (widget.path == '/data' && model is String) {
      return '/data/${Uri.encodeComponent(model)}';
    }
    if (id is String &&
        (const {'/issues', '/users', '/events', '/files'}
                .contains(widget.path) ||
            widget.path.startsWith('/data/'))) {
      return '${widget.path}/${Uri.encodeComponent(id)}';
    }
    return null;
  }

  Future<void> _ack(Map row) async {
    try {
      await widget.api.post(
          widget.path == '/attention'
              ? '/attention/${row['id']}/read'
              : '/notifications/${row['id']}/ack',
          {});
      if (mounted) await _reload();
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(TechnicalApi.message(error))));
      }
    }
  }

  Iterable<Widget> _rows(List<dynamic> rows) sync* {
    if (rows.isEmpty) yield const Center(child: Text('Записей пока нет'));
    for (final row in rows.whereType<Map>()) {
      final title = _title(row);
      final path = _rowPath(row);
      final subtitle = [
        row['body'],
        row['phone'],
        row['status'],
        row['severity']
      ].whereType<String>().join(' · ');
      final canAck = (widget.path == '/attention' && row['read'] != true) ||
          (widget.path == '/notifications' && row['acknowledgedAt'] == null);
      yield Card(
        child: ListTile(
          title: Text(title),
          subtitle: subtitle.isEmpty ? null : Text(subtitle),
          onTap: () {
            if (path != null) {
              openTechnicalSection(context, widget.api, title, path);
            } else {
              Navigator.of(context).push(MaterialPageRoute<void>(
                  builder: (_) => Scaffold(
                        appBar: AppBar(title: Text(title)),
                        body: ListView(children: _fields(row).toList()),
                      )));
            }
          },
          trailing: canAck
              ? IconButton(
                  tooltip: 'Отметить прочитанным',
                  onPressed: () => _ack(row),
                  icon: const Icon(Icons.done),
                )
              : const Icon(Icons.chevron_right),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: Text(widget.title),
          actions: [
            IconButton(
                tooltip: 'Обновить',
                icon: const Icon(Icons.refresh),
                onPressed: _reload),
          ],
        ),
        body: Column(
          children: [
            if (_canSearch)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: TextField(
                  controller: _search,
                  textInputAction: TextInputAction.search,
                  onSubmitted: (_) => _reload(),
                  decoration: const InputDecoration(
                    labelText: 'Поиск',
                    prefixIcon: Icon(Icons.search),
                  ),
                ),
              ),
            Expanded(
              child: FutureBuilder<dynamic>(
                future: _pending,
                builder: (context, snapshot) {
                  if (snapshot.connectionState == ConnectionState.waiting) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  if (snapshot.hasError) {
                    return Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Text(TechnicalApi.message(snapshot.error!)),
                          TextButton(
                              onPressed: _reload,
                              child: const Text('Повторить')),
                        ],
                      ),
                    );
                  }
                  final data = snapshot.data;
                  final rows = data is List
                      ? data
                      : data is Map && data['items'] is List
                          ? data['items'] as List
                          : null;
                  return RefreshIndicator(
                    onRefresh: _reload,
                    child: ListView(
                      physics: const AlwaysScrollableScrollPhysics(),
                      padding: const EdgeInsets.all(16),
                      children: rows != null
                          ? _rows(rows).toList()
                          : data is Map
                              ? _fields(data).toList()
                              : const [],
                    ),
                  );
                },
              ),
            ),
          ],
        ),
      );
}

String _title(Map row) =>
    '${row['title'] ?? row['name'] ?? row['action'] ?? row['login'] ?? row['type'] ?? row['id'] ?? 'Запись'}';

const _labels = {
  'status': 'Состояние',
  'phone': 'Телефон',
  'name': 'Имя',
  'title': 'Название',
  'database': 'База данных',
  'storage': 'Хранилище',
  'application': 'Приложение',
  'checkedAt': 'Время проверки',
  'issues': 'Проблемы',
  'issue': 'Описание проблемы',
  'events': 'События',
  'recommendation': 'Рекомендация',
  'records': 'Записи',
  'createdAt': 'Создано',
  'updatedAt': 'Обновлено',
  'severity': 'Важность',
  'rules': 'Правила',
  'accounts': 'Технические аккаунты',
  'permissions': 'Разрешения',
  'role': 'Роль',
};

Iterable<Widget> _fields(Map<dynamic, dynamic> values) sync* {
  for (final MapEntry(:key, :value) in values.entries) {
    if (value == null) continue;
    final label = _labels[key] ?? '$key';
    if (value is Map) {
      yield ExpansionTile(
          title: Text(label), children: _fields(value).toList());
    } else if (value is List) {
      yield ExpansionTile(
        title: Text('$label (${value.length})'),
        children: [
          for (final item in value)
            if (item is Map)
              ExpansionTile(
                  title: Text(_title(item)), children: _fields(item).toList())
            else
              ListTile(title: Text('$item')),
        ],
      );
    } else {
      yield ListTile(title: Text(label), subtitle: SelectableText('$value'));
    }
  }
}
