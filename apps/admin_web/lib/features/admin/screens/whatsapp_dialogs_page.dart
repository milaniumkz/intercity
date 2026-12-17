import 'dart:async';
import 'package:dio/dio.dart';
import 'package:flutter/material.dart';
import '../../../core/api/admin_api_client.dart';
import 'admin_dashboard_page.dart';
import 'whatsapp_reply_templates.dart';

class WhatsappDialogsPage extends StatefulWidget {
  const WhatsappDialogsPage({
    super.key, this.initialChat, this.initialName, this.initialAlertId,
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
    final value = existing.isEmpty ? selected.text : '$existing\n\n${selected.text}';
    if (value.length > 4096) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Шаблон не помещается. Сократите черновик.')),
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
  int request = 0;
  bool sending = false;
  bool refreshing = false;
  bool needsChannel = false;
  Map? reply;
  String clock(int n) => n.toString().padLeft(2,'0');
  DateTime? sentAt(Map row) {
    final time = row['time'];
    return time is num && time > 0 ? DateTime.fromMillisecondsSinceEpoch(time.toInt()*1000) : null;
  }
  String day(DateTime date) => '${clock(date.day)}.${clock(date.month)}.${date.year}';
  @override
  void initState() {
    super.initState();
    chat = widget.initialChat;
    title = widget.initialName ?? title;
    unawaited(_loadOperatorName());
    if (widget.initialAlertId == null) {
      refresh();
    } else {
      unawaited(_openAlert());
    }
    timer = Timer.periodic(const Duration(seconds: 8), (_) {
      if (!refreshing && !openingAlert && !alertFailed) refresh();
    });
  }

  Future<void> _openAlert() async {
    final id = Uri.encodeComponent(widget.initialAlertId!);
    setState(() { openingAlert = true; alertFailed = false; error = ''; });
    try {
      final result = await AdminApiClient.instance.get('/admin/whatsapp/alerts/$id');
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
    final path = chat == null ? '/admin/whatsapp/dialogs' : '/admin/whatsapp/dialogs/${Uri.encodeComponent(chat!)}/messages';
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
          error = (needsChannel || response?.statusCode == 503) && reason is String
              ? reason
              : 'Не удалось загрузить переписку. Проверьте подключение канала.';
        });
      }
    } finally {
      if (serial == request) refreshing = false;
    }
  }

  void open(String? id, String name) {
    setState(() {chat=id; title=name; rows=[]; error=''; reply=null; draft.clear();});
    refresh();
  }

  Future<void> send() async {
    if (sending || draft.text.trim().isEmpty || chat == null) return;
    setState(() => sending = true);
    try {
      await AdminApiClient.instance.post('/admin/whatsapp/dialogs/${Uri.encodeComponent(chat!)}/messages',data:{'text':draft.text.trim(),if(reply!=null) 'replyTo':reply!['id']});
      if (!mounted) return;
      setState(() {draft.clear(); reply=null;});
      await refresh();
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content:Text('Отправка не подтверждена. Проверьте историю перед повтором.')));
    } finally {
      if (mounted) setState(() => sending=false);
    }
  }

  @override
  void dispose() {timer?.cancel(); draft.dispose(); super.dispose();}
  @override
  Widget build(BuildContext context) => AdminShell(title:title,subtitle:'Личная переписка служебного номера',child:Column(children:[
    if(chat!=null) TextButton(onPressed:sending?null:()=>open(null,'Диалоги WhatsApp'),child:const Text('К списку диалогов')),
    if(error.isNotEmpty) Text(error),
    if(openingAlert) const LinearProgressIndicator(),
    if(alertFailed) Wrap(children: [
      TextButton(onPressed: _openAlert, child: const Text('Повторить')),
      TextButton(onPressed: () {
        setState(() => alertFailed = false);
        open(null, 'Диалоги WhatsApp');
      }, child: const Text('К списку диалогов')),
    ]),
    if (needsChannel)
      TextButton(
        onPressed: () => Navigator.pushNamed(context, '/whatsapp'),
        child: const Text('Открыть канал WhatsApp'),
      ),
    Expanded(child:ListView.builder(reverse:chat!=null,itemCount:rows.length,itemBuilder:(_,i){
      final index=chat==null?i:rows.length-1-i;
      final row=rows[index];
      if(chat==null) return ListTile(title:Text(row['name'].toString()),onTap:()=>open(row['id'] as String,row['name'].toString()));
      final mine=row['mine']==true;
      final date=sentAt(row);
      final prev=index>0?sentAt(rows[index-1]):null;
      final ack=row['ack'];
      final colors=Theme.of(context).colorScheme;
      return Column(children:[
        if(date!=null && (prev==null || !DateUtils.isSameDay(date,prev))) Padding(
          padding:const EdgeInsets.symmetric(vertical:8),child:Text(day(date))),
        Align(alignment:mine?Alignment.centerRight:Alignment.centerLeft,child:FractionallySizedBox(
          widthFactor:.84,alignment:mine?Alignment.centerRight:Alignment.centerLeft,child:Align(
          alignment:mine?Alignment.centerRight:Alignment.centerLeft,child:Container(
          margin:const EdgeInsets.symmetric(vertical:3,horizontal:8),padding:const EdgeInsets.fromLTRB(12,8,6,4),
          decoration:BoxDecoration(color:mine?colors.primaryContainer:colors.surfaceContainerHighest,borderRadius:BorderRadius.circular(14)),
          child:Column(mainAxisSize:MainAxisSize.min,crossAxisAlignment:CrossAxisAlignment.start,children:[
            if(row['quote']!=null) Text('▎ ${row['quote']}',maxLines:3,overflow:TextOverflow.ellipsis),
            SelectableText(row['text'].toString()),
            Wrap(crossAxisAlignment:WrapCrossAlignment.center,spacing:5,children:[
              if(date!=null) Text('${clock(date.hour)}:${clock(date.minute)}',style:Theme.of(context).textTheme.labelSmall),
              if(mine && ack is num && ack>=0) Tooltip(message:ack>=3?'Прочитано':ack==2?'Доставлено':ack==1?'Отправлено':'Ожидает отправки',
                child:Icon(ack>=2?Icons.done_all:ack==1?Icons.done:Icons.schedule,size:16,color:ack>=3?Colors.blue:null)),
              IconButton(tooltip:'Ответить на сообщение',visualDensity:VisualDensity.compact,icon:const Icon(Icons.reply,size:18),
                onPressed:sending?null:()=>setState(()=>reply=row)),
            ]),
          ]))))),
      ]);
    })),
    if(reply!=null) ListTile(leading:const Icon(Icons.reply),title:Text(reply!['mine']==true?'Ответ на ваше сообщение':'Ответ клиенту'),
      subtitle:Text(reply!['text'].toString(),maxLines:2,overflow:TextOverflow.ellipsis),
      trailing:IconButton(tooltip:'Убрать цитату',onPressed:sending?null:()=>setState(()=>reply=null),icon:const Icon(Icons.close))),
    if (chat != null)
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton.icon(
          icon: const Icon(Icons.quickreply_outlined),
          label: const Text('Шаблоны ответов'),
          onPressed: sending ? null : _insertTemplate,
        ),
      ),
    if(chat!=null) Row(children:[
      Expanded(child:TextField(controller:draft,enabled:!sending,maxLength:4096,decoration:const InputDecoration(labelText:'Сообщение клиенту'))),
      IconButton(onPressed:sending?null:send,tooltip:'Отправить',icon:const Icon(Icons.send)),
    ]),
  ]));
}
