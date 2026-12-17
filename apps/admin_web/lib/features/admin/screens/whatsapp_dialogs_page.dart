import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import '../../../core/api/admin_api_client.dart';
import 'admin_dashboard_page.dart';
import 'whatsapp_reply_templates.dart';
import 'whatsapp_photo.dart';

class WhatsappDialogsPage extends StatefulWidget {
  const WhatsappDialogsPage({
    super.key,
    this.initialChat,
    this.initialName,
    this.initialAlertId,
  });
  final String? initialChat;
  final String? initialName;
  final String? initialAlertId;
  @override
  State<WhatsappDialogsPage> createState() => _DialogsState();
}

class _DialogsState extends State<WhatsappDialogsPage> {
  final draft = TextEditingController();
  final _preferences = createDefaultAdminTokenStore();
  static const _operatorPreference = 'admin_whatsapp_operator_name';
  String _operatorName = defaultWhatsappOperatorName;

  Future<void> _loadOperatorName() async {
    try {
      final name = await _preferences.read(_operatorPreference);
      if (mounted && name != null && name.trim().isNotEmpty) {
        _operatorName = name;
      }
    } catch (_) {
      // The default works if local storage is unavailable.
    }
  }

  Future<void> _insertTemplate() async {
    final currentChat = chat;
    if (currentChat == null || sending) return;
    final selected = await chooseWhatsappReply(
      context,
      customerName: title == _unknownContact ? '' : title,
      operatorName: _operatorName,
    );
    if (!mounted || selected == null || chat != currentChat || sending) return;
    _operatorName = selected.operatorName;
    final existing = draft.text.trimRight();
    final value =
        existing.isEmpty ? selected.text : '$existing\n\n${selected.text}';
    if (value.length > 4096) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
            content: Text('Шаблон не помещается. Сократите черновик.')),
      );
      return;
    }
    draft.value = TextEditingValue(
      text: value,
      selection: TextSelection.collapsed(offset: value.length),
    );
    try {
      await _preferences.write(_operatorPreference, selected.operatorName);
    } catch (_) {
      // The editor still works without stored preferences.
    }
  }

  Timer? timer;
  String? chat;
  String title = 'Диалоги WhatsApp';
  static const _unknownContact = 'Диалог WhatsApp';
  bool openingAlert = false;
  bool alertFailed = false;
  String error = '';
  List rows = [];
  List<Map> dialogs = [];
  final search = TextEditingController();
  String inboxError = '';
  bool inboxLoading = true;
  bool unreadOnly = false;
  bool markingRead = false;
  bool sendingRecovery = false;
  bool loadingInbox = false;

  int unread(Map row) => (row['unread'] as num?)?.toInt() ?? 0;

  Future<void> refreshInbox() async {
    if (loadingInbox) return;
    loadingInbox = true;
    try {
      final response =
          await AdminApiClient.instance.get('/admin/whatsapp/dialogs');
      if (!mounted) return;
      setState(() {
        dialogs = (response.data as List).whereType<Map>().toList();
        inboxError = '';
      });
    } catch (exception) {
      if (!mounted) return;
      final data = exception is DioException ? exception.response?.data : null;
      final message = data is Map ? data['message'] : null;
      setState(() => inboxError = message is String
          ? message
          : 'Не удалось загрузить диалоги WhatsApp.');
    } finally {
      loadingInbox = false;
      if (mounted && inboxLoading) setState(() => inboxLoading = false);
    }
  }

  Future<void> sendRecoveryCode() async {
    final recipient = chat;
    if (recipient == null || sendingRecovery) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Отправить код восстановления?'),
        content: Text(
            'Код получит $title в WhatsApp. Попросите пользователя открыть «Забыли пароль?» в InterCity и ввести код там.'),
        actions: [
          TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Отмена')),
          FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Отправить код')),
        ],
      ),
    );
    if (!mounted || confirmed != true || recipient != chat || sendingRecovery) {
      return;
    }
    setState(() => sendingRecovery = true);
    try {
      await AdminApiClient.instance.post(
        '/admin/whatsapp/dialogs/${Uri.encodeComponent(recipient)}/recovery-code',
        data: {},
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: Text('Код отправлен в WhatsApp. Он действует 5 минут.'),
      ));
      await Future.wait([refresh(), refreshInbox()]);
    } catch (exception) {
      if (!mounted) return;
      final response = exception is DioException ? exception.response : null;
      final data = response?.data;
      final reason = data is Map ? data['message'] : null;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(response?.statusCode == 403
            ? 'Нужно право на управление пользователями.'
            : reason is String
                ? reason
                : 'Не удалось отправить код восстановления.'),
      ));
    } finally {
      if (mounted) setState(() => sendingRecovery = false);
    }
  }

  Future<void> markRead() async {
    final current = chat;
    if (current == null || markingRead) return;
    setState(() => markingRead = true);
    try {
      await AdminApiClient.instance.post(
        '/admin/whatsapp/dialogs/${Uri.encodeComponent(current)}/read',
        data: {},
      );
      if (mounted) {
        await refreshInbox();
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
              content: Text('Не удалось отметить сообщения прочитанными.')),
        );
      }
    } finally {
      if (mounted) setState(() => markingRead = false);
    }
  }

  int request = 0;
  bool sending = false;
  bool refreshing = false;
  bool needsChannel = false;
  Map? reply;
  String clock(int n) => n.toString().padLeft(2, '0');
  DateTime? sentAt(Map row) {
    final time = row['time'];
    return time is num && time > 0
        ? DateTime.fromMillisecondsSinceEpoch(time.toInt() * 1000)
        : null;
  }

  String day(DateTime date) =>
      '${clock(date.day)}.${clock(date.month)}.${date.year}';
  @override
  void initState() {
    super.initState();
    chat = widget.initialChat;
    title = widget.initialName ?? title;
    unawaited(_loadOperatorName());
    unawaited(refreshInbox());
    if (widget.initialAlertId == null && chat != null) {
      refresh();
    } else if (widget.initialAlertId != null) {
      unawaited(_openAlert());
    }
    timer = Timer.periodic(const Duration(seconds: 8), (_) {
      unawaited(refreshInbox());
      if (chat != null && !refreshing && !openingAlert && !alertFailed) {
        refresh();
      }
    });
  }

  Future<void> _openAlert() async {
    final id = Uri.encodeComponent(widget.initialAlertId!);
    setState(() {
      openingAlert = true;
      alertFailed = false;
      error = '';
    });
    try {
      final result =
          await AdminApiClient.instance.get('/admin/whatsapp/alerts/$id');
      if (!mounted) return;
      final data = result.data as Map;
      open(data['chat'] as String, data['name'] as String? ?? _unknownContact);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        alertFailed = true;
        error = 'Не удалось открыть диалог из уведомления.';
      });
    } finally {
      if (mounted) setState(() => openingAlert = false);
    }
  }

  Future<void> refresh() async {
    final serial = ++request;
    refreshing = true;
    final path =
        '/admin/whatsapp/dialogs/${Uri.encodeComponent(chat!)}/messages';
    try {
      final result = await AdminApiClient.instance.get(path);
      if (mounted && serial == request) {
        setState(() {
          rows = result.data as List;
          error = '';
          needsChannel = false;
        });
      }
    } catch (exception) {
      if (mounted && serial == request) {
        final response = exception is DioException ? exception.response : null;
        final body = response?.data;
        final reason = body is Map ? body['message'] : null;
        setState(() {
          needsChannel = response?.statusCode == 409;
          error = (needsChannel || response?.statusCode == 503) &&
                  reason is String
              ? reason
              : 'Не удалось загрузить переписку. Проверьте подключение канала.';
        });
      }
    } finally {
      if (serial == request) refreshing = false;
    }
  }

  void open(String? id, String name) {
    setState(() {
      chat = id;
      title = name;
      rows = [];
      error = '';
      reply = null;
      draft.clear();
    });
    if (id != null) {
      refresh();
    } else {
      request++;
      refreshing = false;
    }
  }

  Future<void> attachPhoto() async {
    final recipient = chat;
    if (recipient == null || sending) return;
    setState(() => sending = true);
    try {
      final picked = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (!mounted || picked == null) return;
      if (await picked.length() > 5 * 1024 * 1024) {
        throw const FormatException('Выберите фото размером до 5 МБ');
      }
      if (!mounted) return;
      final caption = draft.text.trim();
      if (caption.length > 1024) {
        throw const FormatException(
            'Сократите подпись к фото до 1024 символов');
      }
      final bytes = await picked.readAsBytes();
      if (!mounted || chat != recipient) return;
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text('Отправить фото · $title'),
          content: SizedBox(
              width: 460,
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Image.memory(bytes,
                    height: 220,
                    fit: BoxFit.contain,
                    errorBuilder: (_, error, stack) =>
                        const Text('Предпросмотр недоступен')),
                if (caption.isNotEmpty)
                  Text(caption, maxLines: 3, overflow: TextOverflow.ellipsis),
              ])),
          actions: [
            TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Отмена')),
            FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Отправить фото')),
          ],
        ),
      );
      if (!mounted || confirmed != true || chat != recipient) return;
      await AdminApiClient.instance.post(
        '/admin/whatsapp/dialogs/${Uri.encodeComponent(recipient)}/photos',
        data: FormData.fromMap({
          'file': MultipartFile.fromBytes(bytes, filename: 'photo'),
          if (caption.isNotEmpty) 'caption': caption,
        }),
      );
      if (!mounted) return;
      setState(() {
        draft.clear();
        reply = null;
      });
      await Future.wait([refresh(), refreshInbox()]);
    } catch (error) {
      if (!mounted) return;
      final payload = error is DioException ? error.response?.data : null;
      final reason = payload is Map ? payload['message'] : null;
      final message = error is FormatException
          ? error.message
          : reason is String
              ? reason
              : 'Не удалось подтвердить отправку фото';
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> send() async {
    if (sending || draft.text.trim().isEmpty || chat == null) return;
    setState(() => sending = true);
    try {
      await AdminApiClient.instance.post(
          '/admin/whatsapp/dialogs/${Uri.encodeComponent(chat!)}/messages',
          data: {
            'text': draft.text.trim(),
            if (reply != null) 'replyTo': reply!['id']
          });
      if (!mounted) return;
      setState(() {
        draft.clear();
        reply = null;
      });
      await Future.wait([refresh(), refreshInbox()]);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: Text(
                'Отправка не подтверждена. Проверьте историю перед повтором.')));
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    search.dispose();
    draft.dispose();
    super.dispose();
  }

  String timeLabel(Map row) {
    final time = sentAt(row);
    if (time == null) return '';
    return DateUtils.isSameDay(time, DateTime.now())
        ? '${clock(time.hour)}:${clock(time.minute)}'
        : day(time);
  }

  Widget inbox(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final incoming = dialogs.fold<int>(0, (total, row) => total + unread(row));
    final query = search.text.trim().toLowerCase();
    final visible = dialogs
        .where((row) =>
            (!unreadOnly || unread(row) > 0) &&
            [row['name'], row['phone'], row['text']].any((value) =>
                value != null &&
                value.toString().toLowerCase().contains(query)))
        .toList();
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 12, 8),
        child: Row(children: [
          Expanded(
              child: Text('Входящие',
                  style: Theme.of(context).textTheme.titleLarge)),
          if (incoming > 0) Badge(label: Text('$incoming')),
          IconButton(
              onPressed: refreshInbox,
              tooltip: 'Обновить диалоги',
              icon: const Icon(Icons.refresh)),
        ]),
      ),
      Padding(
        padding: const EdgeInsets.symmetric(horizontal: 12),
        child: TextField(
          controller: search,
          onChanged: (_) => setState(() {}),
          decoration: const InputDecoration(
            hintText: 'Имя, номер или сообщение',
            prefixIcon: Icon(Icons.search),
          ),
        ),
      ),
      Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
        child: Wrap(spacing: 8, children: [
          ChoiceChip(
              label: const Text('Все'),
              selected: !unreadOnly,
              onSelected: (_) => setState(() => unreadOnly = false)),
          ChoiceChip(
              label: const Text('Непрочитанные'),
              selected: unreadOnly,
              onSelected: (_) => setState(() => unreadOnly = true)),
        ]),
      ),
      if (inboxLoading) const LinearProgressIndicator(),
      if (inboxError.isNotEmpty)
        Padding(
          padding: const EdgeInsets.all(12),
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(inboxError),
            TextButton(
                onPressed: () => Navigator.pushNamed(context, '/whatsapp'),
                child: const Text('Открыть канал WhatsApp')),
          ]),
        ),
      if (!inboxLoading && inboxError.isEmpty && visible.isEmpty)
        Padding(
            padding: const EdgeInsets.all(18),
            child: Text(query.isNotEmpty
                ? 'Ничего не найдено'
                : unreadOnly
                    ? 'Нет непрочитанных сообщений'
                    : 'Диалогов пока нет')),
      Expanded(
          child: ListView.separated(
        itemCount: visible.length,
        separatorBuilder: (_, index) => const Divider(height: 1, indent: 64),
        itemBuilder: (context, i) {
          final row = visible[i];
          final name = row['name'].toString();
          final count = unread(row);
          final preview = row['text'] as String?;
          return ListTile(
            selected: row['id'] == chat,
            selectedTileColor: colors.secondaryContainer,
            leading: CircleAvatar(
                child: Text(name.trim().isEmpty
                    ? '?'
                    : name.trim().characters.first.toUpperCase())),
            title: Text(name,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontWeight: count > 0 ? FontWeight.w700 : FontWeight.w500)),
            subtitle: Text(
                preview == null
                    ? (row['phone']?.toString() ?? 'Диалог WhatsApp')
                    : '${row['mine'] == true ? 'Вы: ' : ''}$preview',
                maxLines: 2,
                overflow: TextOverflow.ellipsis),
            trailing:
                Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(timeLabel(row),
                  style: Theme.of(context).textTheme.labelSmall),
              if (count > 0) Badge(label: Text('$count')),
            ]),
            onTap: sending ? null : () => open(row['id'] as String, name),
          );
        },
      )),
    ]);
  }

  @override
  Widget build(BuildContext context) => AdminShell(
        title: 'Диалоги WhatsApp',
        subtitle: 'Переписка служебного номера',
        child: LayoutBuilder(builder: (context, constraints) {
          final wide = constraints.maxWidth >= 740;
          final colors = Theme.of(context).colorScheme;
          return Material(
            color: colors.surface,
            borderRadius: BorderRadius.circular(16),
            clipBehavior: Clip.antiAlias,
            child: Row(children: [
              if (wide) SizedBox(width: 320, child: inbox(context)),
              if (wide) VerticalDivider(width: 1, color: colors.outlineVariant),
              Expanded(
                  child: !wide && chat == null && !openingAlert && !alertFailed
                      ? inbox(context)
                      : conversation(context, wide: wide)),
            ]),
          );
        }),
      );

  Widget conversation(BuildContext context, {required bool wide}) {
    if (openingAlert) return const Center(child: CircularProgressIndicator());
    if (alertFailed) {
      return Center(
          child: Wrap(spacing: 8, children: [
        Text(error),
        TextButton(onPressed: _openAlert, child: const Text('Повторить')),
        TextButton(
            onPressed: () {
              setState(() => alertFailed = false);
              open(null, 'Диалоги WhatsApp');
            },
            child: const Text('К списку диалогов')),
      ]));
    }
    if (chat == null) return const Center(child: Text('Выберите диалог'));
    final colors = Theme.of(context).colorScheme;
    final selected = dialogs.where((row) => row['id'] == chat).firstOrNull;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      ListTile(
        tileColor: colors.surfaceContainerLow,
        leading: wide
            ? const Icon(Icons.forum_outlined)
            : IconButton(
                onPressed:
                    sending ? null : () => open(null, 'Диалоги WhatsApp'),
                tooltip: 'К списку диалогов',
                icon: const Icon(Icons.arrow_back)),
        title: Text(title),
        subtitle: selected?['phone'] == null
            ? null
            : Text(selected!['phone'].toString()),
        trailing: selected != null && unread(selected) > 0
            ? IconButton(
                onPressed: markingRead ? null : markRead,
                tooltip: 'Отметить прочитанным',
                icon: const Icon(Icons.done_all))
            : null,
      ),
      if (error.isNotEmpty)
        Padding(padding: const EdgeInsets.all(12), child: Text(error)),
      if (needsChannel)
        TextButton(
          onPressed: () => Navigator.pushNamed(context, '/whatsapp'),
          child: const Text('Открыть канал WhatsApp'),
        ),
      Expanded(
          child: ListView.builder(
              reverse: chat != null,
              itemCount: rows.length,
              itemBuilder: (_, i) {
                final index = rows.length - 1 - i;
                final row = rows[index];
                final mine = row['mine'] == true;
                final date = sentAt(row);
                final prev = index > 0 ? sentAt(rows[index - 1]) : null;
                final ack = row['ack'];
                final colors = Theme.of(context).colorScheme;
                return Column(children: [
                  if (date != null &&
                      (prev == null || !DateUtils.isSameDay(date, prev)))
                    Padding(
                        padding: const EdgeInsets.symmetric(vertical: 8),
                        child: Text(day(date))),
                  Align(
                      alignment:
                          mine ? Alignment.centerRight : Alignment.centerLeft,
                      child: FractionallySizedBox(
                          widthFactor: .84,
                          alignment: mine
                              ? Alignment.centerRight
                              : Alignment.centerLeft,
                          child: Align(
                              alignment: mine
                                  ? Alignment.centerRight
                                  : Alignment.centerLeft,
                              child: Container(
                                  margin: const EdgeInsets.symmetric(
                                      vertical: 3, horizontal: 8),
                                  padding:
                                      const EdgeInsets.fromLTRB(12, 8, 6, 4),
                                  decoration: BoxDecoration(
                                      color: mine
                                          ? colors.primaryContainer
                                          : colors.surfaceContainerHighest,
                                      borderRadius: BorderRadius.circular(14)),
                                  child: Column(
                                      mainAxisSize: MainAxisSize.min,
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (row['quote'] != null)
                                          Text('▎ ${row['quote']}',
                                              maxLines: 3,
                                              overflow: TextOverflow.ellipsis),
                                        if (row['photo'] == true &&
                                            row['id'] is String)
                                          WhatsappPhoto(
                                            key: ValueKey('$chat/${row['id']}'),
                                            path:
                                                '/admin/whatsapp/dialogs/${Uri.encodeComponent(chat!)}/messages/${Uri.encodeComponent(row['id'] as String)}/photo',
                                          ),
                                        if (row['photo'] != true ||
                                            row['text'] != 'Фото')
                                          SelectableText(
                                              row['text'].toString()),
                                        Wrap(
                                            crossAxisAlignment:
                                                WrapCrossAlignment.center,
                                            spacing: 5,
                                            children: [
                                              if (date != null)
                                                Text(
                                                    '${clock(date.hour)}:${clock(date.minute)}',
                                                    style: Theme.of(context)
                                                        .textTheme
                                                        .labelSmall),
                                              if (mine &&
                                                  ack is num &&
                                                  ack >= 0)
                                                Tooltip(
                                                    message: ack >= 3
                                                        ? 'Прочитано'
                                                        : ack == 2
                                                            ? 'Доставлено'
                                                            : ack == 1
                                                                ? 'Отправлено'
                                                                : 'Ожидает отправки',
                                                    child: Icon(
                                                        ack >= 2
                                                            ? Icons.done_all
                                                            : ack == 1
                                                                ? Icons.done
                                                                : Icons
                                                                    .schedule,
                                                        size: 16,
                                                        color: ack >= 3
                                                            ? Colors.blue
                                                            : null)),
                                              IconButton(
                                                  tooltip:
                                                      'Ответить на сообщение',
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  icon: const Icon(Icons.reply,
                                                      size: 18),
                                                  onPressed: sending
                                                      ? null
                                                      : () => setState(
                                                          () => reply = row)),
                                            ]),
                                      ]))))),
                ]);
              })),
      if (reply != null)
        ListTile(
            leading: const Icon(Icons.reply),
            title: Text(reply!['mine'] == true
                ? 'Ответ на ваше сообщение'
                : 'Ответ клиенту'),
            subtitle: Text(reply!['text'].toString(),
                maxLines: 2, overflow: TextOverflow.ellipsis),
            trailing: IconButton(
                tooltip: 'Убрать цитату',
                onPressed: sending ? null : () => setState(() => reply = null),
                icon: const Icon(Icons.close))),
      Wrap(spacing: 8, children: [
        TextButton.icon(
          icon: const Icon(Icons.quickreply_outlined),
          label: const Text('Шаблоны ответов'),
          onPressed: sending ? null : _insertTemplate,
        ),
        TextButton.icon(
          icon: const Icon(Icons.lock_reset),
          label: const Text('Код восстановления'),
          onPressed: sendingRecovery ? null : sendRecoveryCode,
        ),
      ]),
      if (chat != null)
        Row(children: [
          IconButton(
              onPressed: sending ? null : attachPhoto,
              tooltip: 'Прикрепить фото',
              icon: const Icon(Icons.add_photo_alternate_outlined)),
          Expanded(
              child: TextField(
                  controller: draft,
                  enabled: !sending,
                  maxLength: 4096,
                  decoration:
                      const InputDecoration(labelText: 'Сообщение клиенту'))),
          IconButton(
              onPressed: sending ? null : send,
              tooltip: 'Отправить',
              icon: const Icon(Icons.send)),
        ]),
    ]);
  }
}
