import 'dart:async';
import 'dart:typed_data';
import 'package:dio/dio.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../core/api/admin_api_client.dart';
import 'admin_dashboard_page.dart';
import 'admin_people_page.dart' show recordTime;

class WhatsappPage extends StatefulWidget {
  const WhatsappPage({super.key});
  @override
  State<WhatsappPage> createState() => _WhatsappState();
}

class _WhatsappState extends State<WhatsappPage> {
  Timer? timer;
  bool loading = false;
  bool sending = false;
  bool connecting = false;
  bool requestingCode = false;
  final pairingPhone = TextEditingController();
  String? pairingCode;
  String? pairingError;
  String? refreshError;
  int channelRevision = 0;
  String phone = '';
  String message = '';
  Future<void> testDelivery() async {
    if (sending) return;
    setState(() {
      sending = true;
      message = '';
    });
    try {
      await AdminApiClient.instance
          .post('/admin/whatsapp/test', data: {'phone': phone.trim()});
      if (mounted) {
        setState(() => message =
            'WhatsApp принял сообщение. Проверьте WhatsApp на выбранном телефоне.');
      }
    } on DioException catch (error) {
      final body = error.response?.data;
      final reason = body is Map ? body['message'] : null;
      if (mounted) {
        setState(() => message = reason is String &&
                RegExp('[А-Яа-я]').hasMatch(reason)
            ? reason
            : 'Не удалось отправить сообщение. Проверьте соединение и повторите.');
      }
    } catch (_) {
      if (mounted) {
        setState(() => message =
            'Отправить не удалось. Проверьте номер профиля и состояние канала.');
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  bool switching = false;
  Future<void> logout() async {
    final approved = await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
              title: const Text('Выйти из WhatsApp?'),
              content: const Text(
                  'Отправка кодов и переписка приостановятся до подключения номера по QR-коду.'),
              actions: [
                TextButton(
                    onPressed: () => Navigator.pop(dialog, false),
                    child: const Text('Отмена')),
                FilledButton(
                    onPressed: () => Navigator.pop(dialog, true),
                    child: const Text('Выйти из WhatsApp')),
              ],
            ));
    if (!mounted || approved != true || switching) return;
    setState(() {
      switching = true;
      channelRevision++;
    });
    try {
      await AdminApiClient.instance.post('/admin/whatsapp/logout');
      if (mounted) {
        setState(() {
          status = 'STOPPED';
          message = 'Подключите нужный номер через QR-код.';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() =>
            message = 'Выход не подтверждён. Проверьте состояние канала.');
      }
    } finally {
      if (mounted) setState(() => switching = false);
      await refresh();
    }
  }

  String? status;
  Map? heartbeat;
  String? imageSource;
  Uint8List? image;

  Future<void> requestPairingCode() async {
    if (requestingCode || status != 'SCAN_QR_CODE') return;
    setState(() {
      requestingCode = true;
      pairingCode = null;
      pairingError = null;
    });
    try {
      final result = await AdminApiClient.instance.post(
        '/admin/whatsapp/pairing-code',
        data: {'phone': pairingPhone.text.trim()},
      );
      if (mounted && status == 'SCAN_QR_CODE') {
        setState(() => pairingCode = result.data['code'] as String);
      }
    } on DioException catch (error) {
      final body = error.response?.data;
      final reason = body is Map ? body['message'] : null;
      if (mounted && status == 'SCAN_QR_CODE') {
        setState(() => pairingError = error.response?.statusCode == 429
            ? 'Подождите минуту перед следующим запросом.'
            : reason is String && RegExp('[А-Яа-я]').hasMatch(reason)
                ? reason
                : 'Не удалось получить код привязки. Повторите или отсканируйте QR-код.');
      }
    } catch (_) {
      if (mounted && status == 'SCAN_QR_CODE') {
        setState(() => pairingError =
            'Не удалось получить код привязки. Повторите или отсканируйте QR-код.');
      }
    } finally {
      if (mounted) setState(() => requestingCode = false);
    }
  }

  @override
  void initState() {
    super.initState();
    refresh();
    timer = Timer.periodic(const Duration(seconds: 5), (_) => refresh());
  }

  Future<void> refresh({bool connect = false}) async {
    if (switching || !mounted) return;
    if (connect &&
        (connecting ||
            status == 'STARTING' ||
            status == 'SCAN_QR_CODE' ||
            status == 'WORKING')) {
      return;
    }
    if (!connect && (loading || connecting)) return;
    if (connect) {
      setState(() {
        connecting = true;
        channelRevision++;
      });
      try {
        await AdminApiClient.instance.post('/admin/whatsapp/connect');
      } catch (_) {
        if (mounted) {
          setState(() => refreshError =
              'Не удалось запустить WhatsApp. Повторите подключение.');
        }
        return;
      } finally {
        if (mounted) setState(() => connecting = false);
      }
      await refresh();
      return;
    }
    loading = true;
    final revision = channelRevision;
    try {
      final result = await AdminApiClient.instance.get('/admin/whatsapp');
      if (mounted && revision == channelRevision) {
        final nextStatus = result.data['status'] as String?;
        final nextImage = result.data['image'] as String?;
        final nextBytes = nextStatus == 'SCAN_QR_CODE' &&
                nextImage != null &&
                nextImage != imageSource
            ? base64Decode(nextImage)
            : null;
        setState(() {
          status = nextStatus;
          heartbeat = result.data['heartbeat'] as Map?;
          refreshError = null;
          if (nextStatus != 'SCAN_QR_CODE') {
            image = null;
            imageSource = null;
            pairingCode = null;
            pairingError = null;
          } else if (nextBytes != null) {
            image = nextBytes;
            imageSource = nextImage;
          }
        });
      }
    } catch (_) {
      if (mounted && revision == channelRevision) {
        setState(() {
          refreshError =
              'Не удалось обновить состояние канала. Проверка повторится автоматически.';
        });
      }
    } finally {
      loading = false;
    }
  }

  @override
  void dispose() {
    timer?.cancel();
    pairingPhone.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AdminShell(
      title: 'Канал WhatsApp',
      subtitle: 'Отправка кодов восстановления',
      child: ListView(padding: const EdgeInsets.all(20), children: [
        Text(const {
              'WORKING': 'Подключён',
              'SCAN_QR_CODE': 'Отсканируйте QR-код',
              'STARTING': 'Подключается',
              'DEGRADED': 'Проверяем связь и восстанавливаем подключение',
              'STOPPED': 'Отключён',
              'FAILED':
                  'Соединение потеряно. Можно попробовать восстановить его без повторной привязки.'
            }[status] ??
            (refreshError == null ? 'Загрузка' : 'Канал недоступен')),
        if (heartbeat?['version'] != null)
          Text('Версия шлюза WhatsApp · ${heartbeat!['version']}'),
        if (heartbeat?['confirmedAt'] != null)
          Text(
              'Последний успешный выход в сеть · ${recordTime(heartbeat!['confirmedAt'])}'),
        if (status == 'WORKING')
          Text(heartbeat?['fresh'] == true
              ? 'Связь подтверждена. Проверка каждую минуту.'
              : 'Ждём подтверждение выхода в сеть.'),
        if (refreshError != null) Text(refreshError!),
        if (status == 'WORKING')
          OutlinedButton.icon(
              onPressed: switching || sending ? null : logout,
              icon: const Icon(Icons.logout),
              label: const Text('Выйти из WhatsApp')),
        TextButton(
            onPressed: () => Navigator.pushNamed(context, '/whatsapp-dialogs'),
            child: const Text('Открыть диалоги WhatsApp')),
        if (status == 'WORKING')
          TextField(
            keyboardType: TextInputType.phone,
            enabled: !sending,
            decoration: const InputDecoration(
                labelText: 'Тестовый номер WhatsApp',
                hintText: '+7',
                helperText:
                    'Оставьте пустым для отправки на телефон из профиля.'),
            onChanged: (value) => phone = value,
          ),
        if (status == 'WORKING')
          FilledButton(
              onPressed: sending ? null : testDelivery,
              child: const Text('Отправить тестовый код')),
        if (message.isNotEmpty) Text(message),
        if (image != null) ...[
          const Text(
              'На служебном телефоне откройте WhatsApp → Связанные устройства → Привязка устройства.'),
          Center(
              child: Image.memory(image!,
                  width: 288, height: 288, gaplessPlayback: true)),
        ],
        if (status == 'SCAN_QR_CODE') ...[
          const SizedBox(height: 16),
          TextField(
            controller: pairingPhone,
            enabled: !requestingCode,
            keyboardType: TextInputType.phone,
            decoration: const InputDecoration(
                labelText: 'Номер WhatsApp для привязки', hintText: '+7'),
          ),
          OutlinedButton(
            onPressed: requestingCode ? null : requestPairingCode,
            child: Text(
                requestingCode ? 'Получаем код…' : 'Получить код привязки'),
          ),
          if (pairingError != null) Text(pairingError!),
          if (pairingCode != null) ...[
            const Text(
                'На телефоне в WhatsApp откройте «Связанные устройства» → «Привязка устройства» → «Привязать по номеру телефона» и введите код.'),
            SelectableText(pairingCode!,
                style: Theme.of(context).textTheme.headlineSmall),
          ],
        ],
        if (status == 'STOPPED' || status == 'FAILED')
          FilledButton(
              onPressed: connecting ? null : () => refresh(connect: true),
              child: Text(status == 'FAILED'
                  ? 'Восстановить соединение'
                  : 'Подключить WhatsApp')),
      ]));
}
