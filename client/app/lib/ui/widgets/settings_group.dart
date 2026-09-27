import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Caption `НЕЙМСПЕЙСЫ` (11/14/600 uppercase, text3).
class SectionCaption extends StatelessWidget {
  const SectionCaption(this.text,
      {super.key, this.padding = const EdgeInsets.fromLTRB(4, 6, 4, 8)});

  final String text;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) => Padding(
        padding: padding,
        child: Semantics(
          header: true,
          child: Text(text.toUpperCase(), style: context.texts.caption),
        ),
      );
}

/// Bordered card of rows separated by 1 px dividers (`.sgroup`).
class SettingsGroup extends StatelessWidget {
  const SettingsGroup({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final group = Container(
      clipBehavior: Clip.antiAlias,
      decoration: BoxDecoration(
        color: c.surface,
        border: Border.all(color: c.border),
        borderRadius: BorderRadius.circular(Radii.md),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < children.length; i++) ...[
              if (i > 0) Divider(height: 1, thickness: 1, color: c.border),
              children[i],
            ],
          ],
        ),
      ),
    );
    if (title == null) return group;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [SectionCaption(title!), group],
    );
  }
}
