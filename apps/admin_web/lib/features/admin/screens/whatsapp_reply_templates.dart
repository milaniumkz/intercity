import 'package:flutter/material.dart';

typedef _ReplyTemplate = ({String title, String text});

const _templates = <String, List<_ReplyTemplate>>{
  'Регистрация и вход': [
    (
      title: 'Уточнить проблему после регистрации',
      text:
          'Вижу, что вы зарегистрировались в InterCity. Подскажите, на каком шаге возникла проблема и что пишет приложение? Если удобно, пришлите скриншот без пароля, кодов и личных документов.',
    ),
    (
      title: 'Помочь войти',
      text:
          'Проверьте номер телефона, который указали при регистрации. Если появится ошибка, пришлите её текст или скриншот. Пароль и коды входа присылать не нужно.',
    ),
    (
      title: 'Восстановить пароль',
      text:
          'На экране входа нажмите «Забыли пароль?» и введите номер аккаунта. Если код не пришёл, напишите, на каком шаге остановилось восстановление. Сам код нам не отправляйте.',
    ),
    (
      title: 'Открыть режим водителя',
      text:
          'Откройте профиль в InterCity и выберите режим водителя. Там можно заполнить анкету, загрузить документы или посмотреть результат проверки.',
    ),
  ],
  'Анкета и документы водителя': [
    (
      title: 'Анкета на проверке',
      text:
          'Ваша анкета поступила на проверку. Как только будет решение, статус обновится в режиме водителя.',
    ),
    (
      title: 'Исправить документы',
      text:
          'Анкету вернули на исправление. Откройте режим водителя, посмотрите причину отказа и заново загрузите отмеченные документы в приложении. Присылать их в WhatsApp не нужно.',
    ),
    (
      title: 'Нечитаемое фото документа',
      text:
          'На фото документа не читаются данные. Переснимите оригинал при хорошем освещении, без бликов и обрезанных краёв, затем загрузите новое фото в режиме водителя.',
    ),
    (
      title: 'Заменить водительское удостоверение',
      text:
          'Пожалуйста, заново загрузите фотографию действующего водительского удостоверения. Проверьте, что ФИО, номер и срок действия хорошо видны.',
    ),
    (
      title: 'Заменить техпаспорт',
      text:
          'Пожалуйста, загрузите чёткую фотографию техпаспорта автомобиля, указанного в анкете. На фото должны читаться марка, модель и госномер.',
    ),
    (
      title: 'Данные автомобиля расходятся',
      text:
          'Данные автомобиля в анкете и техпаспорте расходятся. Проверьте марку, модель и госномер в приложении и отправьте исправленную анкету на проверку.',
    ),
    (
      title: 'Уточнить полное ФИО',
      text:
          'Проверьте ФИО в анкете. Укажите фамилию, имя и отчество так, как они указаны в документе.',
    ),
    (
      title: 'Анкета одобрена',
      text:
          'Ваша анкета одобрена. Откройте режим водителя в InterCity, чтобы выйти на линию и увидеть доступные заказы.',
    ),
  ],
  'Заказы и приложение': [
    (
      title: 'Заказ не виден или не обновляется',
      text:
          'Пришлите номер заказа, примерное время и режим, в котором это произошло: город, межгород или доставка. По этим данным проверим статус заказа.',
    ),
    (
      title: 'Адрес не находится',
      text:
          'Напишите населённый пункт, улицу и номер дома. Если поиск не находит адрес, можно отметить нужное место на карте. По ссылке на точку проверим, что возвращает поиск.',
    ),
    (
      title: 'Не определяется геолокация',
      text:
          'Проверьте, разрешён ли InterCity доступ к точному местоположению. Если проблема остаётся, напишите модель телефона и что видно на экране карты.',
    ),
    (
      title: 'Ошибка приложения или соединения',
      text:
          'Уточните модель телефона, версию InterCity и действие, после которого появилась ошибка. Скриншот без личных данных поможет найти причину быстрее.',
    ),
    (
      title: 'Не приходят уведомления',
      text:
          'Проверьте, разрешены ли уведомления InterCity в настройках телефона. Напишите, какое уведомление вы ждали и когда оно должно было прийти.',
    ),
  ],
  'Баланс и бонусы': [
    (
      title: 'Не отображается пополнение',
      text:
          'Уточните дату, сумму и способ пополнения. Если есть номер операции, пришлите его. Полные данные карты, пароль и коды не нужны.',
    ),
    (
      title: 'Статус вывода',
      text:
          'Напишите дату и сумму заявки на вывод. Проверю её статус и сообщу результат. Реквизиты и коды подтверждения повторно присылать не нужно.',
    ),
    (
      title: 'Проверить списание комиссии',
      text:
          'Пришлите номер заказа и сумму списания, которая отображается в кошельке. Сверю операцию с данными поездки.',
    ),
    (
      title: 'Проверить реферальный бонус',
      text:
          'Пришлите код приглашения и примерную дату регистрации приглашённого пользователя. Проверю, было ли приглашение привязано и выполнены ли условия начисления.',
    ),
  ],
  'Общие ответы': [
    (
      title: 'Взяли обращение в работу',
      text:
          'Спасибо за подробности. Проверю информацию и напишу сюда, как только будет результат.',
    ),
    (
      title: 'Попросить повторить после исправления',
      text:
          'Попробуйте, пожалуйста, повторить действие в InterCity. Если ошибка снова появится, напишите, во сколько это произошло и что показалось на экране.',
    ),
    (
      title: 'Закрыть обращение',
      text:
          'Спасибо, что сообщили о проблеме. Если она повторится или появятся вопросы, напишите в этот чат.',
    ),
  ],
};

const defaultWhatsappOperatorName = 'Дмитрий';

String _cleanName(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');

String _customerName(String title) {
  final name = _cleanName(title);
  if (name.contains('@') ||
      !RegExp(r'\p{L}', unicode: true).hasMatch(name) ||
      name.length > 80) {
    return '';
  }
  return name;
}

typedef WhatsappReplyDraft = ({String text, String operatorName});

Future<WhatsappReplyDraft?> chooseWhatsappReply(
  BuildContext context, {
  required String customerName,
  required String operatorName,
}) {
  return showModalBottomSheet<WhatsappReplyDraft>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => _ReplyTemplatePicker(
      customerName: _customerName(customerName),
      operatorName: operatorName,
    ),
  );
}

class _ReplyTemplatePicker extends StatefulWidget {
  const _ReplyTemplatePicker({
    required this.customerName,
    required this.operatorName,
  });
  final String customerName;
  final String operatorName;

  @override
  State<_ReplyTemplatePicker> createState() => _ReplyTemplatePickerState();
}

class _ReplyTemplatePickerState extends State<_ReplyTemplatePicker> {
  late final _customer = TextEditingController(text: widget.customerName);
  late final _operator = TextEditingController(text: widget.operatorName);
  String _query = '';
  bool _greeting = true;

  @override
  void dispose() {
    _customer.dispose();
    _operator.dispose();
    super.dispose();
  }

  void _select(_ReplyTemplate template) {
    final customer = _customerName(_customer.text);
    final operator = _cleanName(_operator.text);
    final displayOperator =
        operator.isEmpty ? defaultWhatsappOperatorName : operator;
    final greeting =
        customer.isEmpty ? 'Здравствуйте!' : 'Здравствуйте, $customer!';
    final text = _greeting
        ? '$greeting\n\nМеня зовут $displayOperator, я технический специалист InterCity.\n\n${template.text}'
        : template.text;
    Navigator.pop(context, (text: text, operatorName: displayOperator));
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(context).bottom),
      child: FractionallySizedBox(
        heightFactor: .88,
        widthFactor: 1,
        child: Column(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: TextField(
                autofocus: false,
                onChanged: (value) =>
                    setState(() => _query = value.trim().toLowerCase()),
                decoration: const InputDecoration(
                  labelText: 'Найти шаблон',
                  prefixIcon: Icon(Icons.search),
                ),
              ),
            ),
            Expanded(
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  TextField(
                    controller: _customer,
                    maxLength: 80,
                    decoration: const InputDecoration(labelText: 'Имя клиента'),
                  ),
                  TextField(
                    controller: _operator,
                    maxLength: 50,
                    decoration:
                        const InputDecoration(labelText: 'Имя специалиста'),
                  ),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Добавить приветствие и представиться'),
                    value: _greeting,
                    onChanged: (value) => setState(() => _greeting = value),
                  ),
                  for (final section in _templates.entries)
                    if (section.value.any(_matches)) ...[
                      Padding(
                        padding: const EdgeInsets.only(top: 12, bottom: 4),
                        child: Text(section.key,
                            style: Theme.of(context).textTheme.titleMedium),
                      ),
                      for (final template in section.value.where(_matches))
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(template.title),
                          subtitle: Text(template.text,
                              maxLines: 2, overflow: TextOverflow.ellipsis),
                          trailing: const Icon(Icons.edit_note),
                          onTap: () => _select(template),
                        ),
                    ],
                  if (!_templates.values.expand((items) => items).any(_matches))
                    const Padding(
                      padding: EdgeInsets.only(top: 16),
                      child: Text('Шаблоны не найдены. Измените запрос.'),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  bool _matches(_ReplyTemplate template) =>
      '${template.title} ${template.text}'.toLowerCase().contains(_query);
}
