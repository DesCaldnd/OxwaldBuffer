import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Inline hint box (`.note`): «Пароль не отправляется на сервер…».
class AppNote extends StatelessWidget {
  const AppNote({super.key, required this.icon, required this.text, this.success = false});

  final IconData icon;
  final String text;
  final bool success;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final fg = success ? Color.lerp(c.success, c.text, .2)! : c.text2;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
          color: success ? c.successSoft : c.surface2,
          borderRadius: BorderRadius.circular(10)),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, spacing: 10, children: [
        Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 16, color: fg)),
        Expanded(
            child: Text(text,
                style: context.texts.bodySm.copyWith(height: 1.45, color: fg))),
      ]),
    );
  }
}
