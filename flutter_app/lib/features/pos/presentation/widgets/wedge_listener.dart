// قارئ باركود USB/بلوتوث بيشتغل كلوحة مفاتيح (مطابق لـ useWedge + src/core/wedge.ts).
// بيتجاهل الضغطات لو المستخدم بيكتب في خانة نص (الخانة نفسها بتتعامل مع Enter).
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:sahla/core/logic/barcode.dart';

class WedgeListener extends StatefulWidget {
  const WedgeListener({super.key, required this.child, required this.onCode, this.enabled = true});
  final Widget child;
  final ValueChanged<String> onCode;
  final bool enabled;

  @override
  State<WedgeListener> createState() => _WedgeListenerState();
}

class _WedgeListenerState extends State<WedgeListener> {
  WedgeState _st = const WedgeState();

  @override
  void initState() {
    super.initState();
    HardwareKeyboard.instance.addHandler(_onKey);
  }

  @override
  void dispose() {
    HardwareKeyboard.instance.removeHandler(_onKey);
    super.dispose();
  }

  bool _typingInField() {
    final BuildContext? c = FocusManager.instance.primaryFocus?.context;
    if (c == null) return false;
    return c.widget is EditableText || c.findAncestorWidgetOfExactType<EditableText>() != null;
  }

  bool _onKey(KeyEvent e) {
    if (!widget.enabled || e is! KeyDownEvent || !mounted) return false;
    if (_typingInField()) return false;
    final int t = DateTime.now().millisecondsSinceEpoch;
    String? key;
    if (e.logicalKey == LogicalKeyboardKey.enter || e.logicalKey == LogicalKeyboardKey.numpadEnter) {
      key = 'Enter';
    } else if (e.character != null && e.character!.runes.length == 1) {
      key = e.character;
    }
    if (key == null) return false;
    final WedgeStep r = wedgeKey(_st, key, t);
    _st = r.next;
    if (r.code != null) widget.onCode(r.code!);
    return false;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
