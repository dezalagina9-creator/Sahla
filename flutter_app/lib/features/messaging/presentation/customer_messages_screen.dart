// رسائل العملاء: قائمة المحادثات + الرد + الإغلاق — مطابق لـ CustomerMessages.tsx (تحديث كل 8 ثواني).
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'package:sahla/core/localization/app_localizations.dart';
import 'package:sahla/features/activities/presentation/act_common.dart';
import 'package:sahla/features/admin/data/admin_repository.dart';
import 'package:sahla/features/auth/domain/session_context.dart';
import 'package:sahla/features/auth/presentation/auth_controller.dart';

const Map<String, String> _channelName = <String, String>{'store': 'المتجر', 'restaurant': 'المطعم', 'service': 'الخدمات', 'general': 'عام'};

class CustomerMessagesScreen extends ConsumerStatefulWidget {
  const CustomerMessagesScreen({super.key});
  @override
  ConsumerState<CustomerMessagesScreen> createState() => _MsgState();
}

class _MsgState extends ConsumerState<CustomerMessagesScreen> with ActState<CustomerMessagesScreen> {
  late AdminRepository _repo;
  late bool _canManage;
  String _filter = 'open';
  String _sel = '';
  List<Map<String, dynamic>> _list = <Map<String, dynamic>>[];
  Map<String, dynamic>? _thread;
  Timer? _timer;
  final TextEditingController _draft = TextEditingController();
  final ScrollController _scroll = ScrollController();

  @override
  void initState() {
    super.initState();
    _repo = ref.read(adminRepositoryProvider)!;
    final String role = ref.read(sessionContextProvider)!.profile.role.wire;
    _canManage = role == 'cfo' || role == 'branch_manager';
    _tick();
    _timer = Timer.periodic(const Duration(seconds: 8), (_) => _tick());
  }

  @override
  void dispose() {
    _timer?.cancel();
    _draft.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<void> _tick() async {
    try {
      final List<Map<String, dynamic>> l = await _repo.conversations(_filter);
      Map<String, dynamic>? t = _thread;
      String sel = _sel;
      if (sel.isNotEmpty) {
        if (_filter != 'all' && !l.any((Map<String, dynamic> c) => c['id'] == sel)) {
          sel = '';
          t = null;
        } else {
          t = await _repo.thread(sel);
        }
      }
      if (mounted) setState(() {
        _list = l;
        _sel = sel;
        _thread = t;
      });
    } catch (_) {/* الدورة الجاية */}
  }

  Future<void> _open(String id) async {
    setState(() => _sel = id);
    try {
      final Map<String, dynamic> t = await _repo.thread(id);
      if (mounted) setState(() => _thread = t);
      await _tick();
    } catch (e) {
      say(adminErr(e), error: true);
    }
  }

  Future<void> _send() async {
    final String txt = _draft.text.trim();
    if (_sel.isEmpty || txt.isEmpty) return;
    if (await guard(() => _repo.reply(_sel, txt), lock: true)) {
      _draft.clear();
      await _tick();
    }
  }

  String _time(Object? iso) {
    final DateTime? d = DateTime.tryParse('$iso')?.toLocal();
    return d == null ? '' : '${dateStr(d)} ${d.hour.toString().padLeft(2, '0')}:${d.minute.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    if (_sel.isNotEmpty) return _threadView(context);
    return Scaffold(
      appBar: AppBar(title: Text(context.tr('رسائل العملاء'))),
      body: Column(children: <Widget>[
        Padding(
          padding: const EdgeInsets.all(8),
          child: Wrap(spacing: 6, children: <Widget>[
            for (final (String, String) f in const <(String, String)>[('open', 'المفتوحة'), ('closed', 'المغلقة'), ('all', 'الكل')])
              ChoiceChip(
                  label: Text(context.tr(f.$2)),
                  selected: _filter == f.$1,
                  onSelected: (_) {
                    setState(() => _filter = f.$1);
                    _tick();
                  }),
          ]),
        ),
        Expanded(
          child: _list.isEmpty
              ? Center(child: Text(context.tr('مفيش محادثات هنا.')))
              : ListView.separated(
                  itemCount: _list.length,
                  separatorBuilder: (_, __) => const Divider(height: 1),
                  itemBuilder: (BuildContext c, int i) {
                    final Map<String, dynamic> m = _list[i];
                    final int unread = (m['unread_count'] as num?)?.toInt() ?? 0;
                    return ListTile(
                      title: Text('${m['customer_name'] ?? ''}${(m['subject'] ?? '') == '' ? '' : ' · ${m['subject']}'}', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontWeight: unread > 0 ? FontWeight.w800 : FontWeight.w500)),
                      subtitle: Text('${c.tr(_channelName['${m['channel']}'] ?? 'عام')}${m['branch_name'] == null ? '' : ' · ${m['branch_name']}'}\n${m['last_message_preview'] ?? ''}', maxLines: 2, overflow: TextOverflow.ellipsis),
                      isThreeLine: true,
                      trailing: unread > 0 ? CircleAvatar(radius: 11, child: Text('$unread', style: const TextStyle(fontSize: 11))) : Text(m['status'] == 'closed' ? c.tr('مغلقة') : '', style: const TextStyle(fontSize: 11)),
                      onTap: () => _open('${m['id']}'),
                    );
                  }),
        ),
      ]),
    );
  }

  Widget _threadView(BuildContext context) {
    final Map<String, dynamic> conv = _thread == null || _thread!['conversation'] is! Map ? <String, dynamic>{} : Map<String, dynamic>.from(_thread!['conversation'] as Map);
    final List<dynamic> msgs = (_thread?['messages'] as List<dynamic>?) ?? const <dynamic>[];
    final bool closed = conv['status'] == 'closed';
    return Scaffold(
      appBar: AppBar(
        leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => setState(() {
              _sel = '';
              _thread = null;
            })),
        title: Text('${conv['customer_name'] ?? context.tr('محادثة')}'),
        actions: <Widget>[
          if (_canManage && !closed)
            TextButton(
                onPressed: () async {
                  if (!await confirm('إغلاق المحادثة؟')) return;
                  if (await guard(() => _repo.closeConversation(_sel), lock: true)) {
                    setState(() {
                      _sel = '';
                      _thread = null;
                    });
                    await _tick();
                  }
                },
                child: Text(context.tr('إغلاق'))),
        ],
      ),
      body: Column(children: <Widget>[
        if ('${conv['customer_phone'] ?? ''}'.isNotEmpty) Padding(padding: const EdgeInsets.all(8), child: Text('${conv['customer_phone']}${conv['customer_email'] == null ? '' : ' · ${conv['customer_email']}'}', textDirection: TextDirection.ltr, style: const TextStyle(fontSize: 12))),
        Expanded(
          child: ListView.builder(
              controller: _scroll,
              padding: const EdgeInsets.all(8),
              itemCount: msgs.length,
              itemBuilder: (BuildContext c, int i) {
                final Map<String, dynamic> m = Map<String, dynamic>.from(msgs[i] as Map);
                final bool mine = m['sender_type'] == 'business';
                final ColorScheme cs = Theme.of(c).colorScheme;
                return Align(
                  alignment: mine ? AlignmentDirectional.centerStart : AlignmentDirectional.centerEnd,
                  child: Container(
                    margin: const EdgeInsets.symmetric(vertical: 3),
                    padding: const EdgeInsets.all(10),
                    constraints: BoxConstraints(maxWidth: MediaQuery.of(c).size.width * .78),
                    decoration: BoxDecoration(color: mine ? cs.primaryContainer : cs.surfaceContainerHighest, borderRadius: BorderRadius.circular(12)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: <Widget>[Text('${m['body'] ?? ''}'), Text(_time(m['created_at']), style: const TextStyle(fontSize: 10))]),
                  ),
                );
              }),
        ),
        if (!closed)
          SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(8),
              child: Row(children: <Widget>[
                Expanded(child: TextField(controller: _draft, minLines: 1, maxLines: 4, decoration: InputDecoration(hintText: context.tr('اكتب ردك'), isDense: true, border: const OutlineInputBorder()))),
                const SizedBox(width: 8),
                IconButton.filled(onPressed: busy ? null : _send, icon: const Icon(Icons.send)),
              ]),
            ),
          )
        else
          Padding(padding: const EdgeInsets.all(12), child: Text(context.tr('المحادثة مغلقة.'))),
      ]),
    );
  }
}
