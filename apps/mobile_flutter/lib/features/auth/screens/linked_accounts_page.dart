import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'provider_sign_in.dart';
import '../../../core/api/api_client.dart';

class LinkedAccountsEntry extends StatelessWidget {
  const LinkedAccountsEntry({super.key});

  @override
  Widget build(BuildContext context) => TextButton.icon(
        icon: const Icon(Icons.link),
        label: const Text('Аккаунты для восстановления'),
        onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
            builder: (_) => const LinkedAccountsPage())),
      );
}

class LinkedAccountsPage extends StatefulWidget {
  const LinkedAccountsPage({super.key, this.apiClient});
  final ApiClient? apiClient;
  @override
  State<LinkedAccountsPage> createState() => _LinkedAccountsState();
}

class _LinkedAccountsState extends State<LinkedAccountsPage> {
  late final api = widget.apiClient ?? ApiClient();
  Set<String>? linked;
  Map<String, dynamic> available = {};
  bool busy = false;
  bool demonstration = false;
  String message = '';

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    try {
      final result = await api.get('/auth/recovery/links');
      final providers = Set<String>.from(result.data['providers'] as List);
      if (mounted) {
        setState(() {
          linked = providers;
          demonstration = result.data['demonstration'] == true;
          available =
              Map<String, dynamic>.from(result.data['available'] as Map? ?? {});
          message = '';
        });
      }
    } catch (_) {
      if (mounted) {
        setState(() => message = 'Не удалось получить список аккаунтов.');
      }
    }
  }

  Future<void> connect(String provider, {bool unlink = false}) async {
    if (busy) return;
    if (kIsWeb) {
      await openInterCityAccountFlow(link: true);
      if (mounted) {
        setState(() => message = 'Продолжите в приложении InterCity.');
      }
      return;
    }
    String currentPassword = '';
    if (unlink) {
      final approved = await showDialog<bool>(
          context: context,
          builder: (dialog) => AlertDialog(
                title: const Text('Подтвердите пароль InterCity'),
                content: TextField(
                    obscureText: true, onChanged: (v) => currentPassword = v),
                actions: [
                  TextButton(
                      onPressed: () => Navigator.pop(dialog),
                      child: const Text('Отмена')),
                  FilledButton(
                      onPressed: () => Navigator.pop(dialog, true),
                      child: const Text('Продолжить'))
                ],
              ));
      if (!mounted || approved != true || currentPassword.isEmpty) return;
    }
    setState(() {
      busy = true;
      message = '';
    });
    try {
      if (unlink) {
        await api.post('/auth/recovery/link/unlink',
            data: {'provider': provider, 'password': currentPassword});
      } else {
        await providerSignIn(api, provider, link: true, active: () => mounted);
      }
      await load();
    } catch (e) {
      if (mounted) setState(() => message = providerSignInError(e));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Аккаунты для восстановления')),
        body: ListView(children: [
          if (demonstration)
            const Padding(
              padding: EdgeInsets.all(16),
              child: Text(
                  'Демонстрационный аккаунт использует тестовые данные. '
                  'Привязка личного Google или Apple доступна в обычном аккаунте InterCity.'),
            ),
          for (final provider in defaultTargetPlatform == TargetPlatform.iOS
              ? ['APPLE', 'GOOGLE']
              : ['GOOGLE', 'APPLE'])
            ListTile(
                title: Text(provider == 'APPLE' ? 'Apple' : 'Google'),
                subtitle: Text(linked == null
                    ? 'Проверяем подключение'
                    : linked!.contains(provider)
                        ? 'Подключён'
                        : available[provider] == true
                            ? 'Не подключён'
                            : 'Подключение готовится'),
                trailing: TextButton(
                    onPressed: linked == null ||
                            busy ||
                            (!linked!.contains(provider) &&
                                available[provider] != true)
                        ? null
                        : () => connect(provider,
                            unlink: linked!.contains(provider)),
                    child: Text(linked?.contains(provider) == true
                        ? 'Отключить'
                        : 'Подключить'))),
          if (busy) const LinearProgressIndicator(),
          if (message.isNotEmpty) Text(message),
          if (linked == null && message.isNotEmpty)
            TextButton(onPressed: load, child: const Text('Повторить')),
        ]),
      );
}
