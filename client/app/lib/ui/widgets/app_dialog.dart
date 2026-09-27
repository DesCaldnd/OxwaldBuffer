import 'package:flutter/material.dart';

import '../theme/theme.dart';
import 'app_button.dart';
import 'pill.dart';

/// Marks that the dialog is rendered inside a bottom sheet (compact).
class _SheetMode extends InheritedWidget {
  const _SheetMode({required super.child});
  static bool of(BuildContext c) =>
      c.dependOnInheritedWidgetOfExactType<_SheetMode>() != null;
  @override
  bool updateShouldNotify(_SheetMode old) => false;
}

/// Dialog content (DESIGN.md §4 Dialog): 440 px on desktop, sheet on
/// compact; title `title`, optional tone icon, body, content, actions right
/// (desktop) / full-width stacked with the primary first (compact).
class AppDialog extends StatelessWidget {
  const AppDialog({
    super.key,
    required this.title,
    this.subtitle,
    this.icon,
    this.iconTone = Tone.warning,
    this.leading,
    this.body,
    this.content = const [],
    this.actions = const [],
    this.onClose,
    this.width = 440,
  });

  final String title;
  final String? subtitle;
  final IconData? icon;
  final Tone iconTone;

  /// Next to the title (e.g. NamespaceAvatar in S13).
  final Widget? leading;
  final String? body;
  final List<Widget> content;

  /// Buttons in desktop order (secondary first, primary last). In a sheet
  /// they are stacked full-width with the primary on top.
  final List<Widget> actions;

  /// Shows an `x` button in the title row.
  final VoidCallback? onClose;
  final double width;

  /// True when shown through [showAppDialog] on compact (bottom sheet).
  static bool inSheet(BuildContext context) => _SheetMode.of(context);

  @override
  Widget build(BuildContext context) {
    final sheet = _SheetMode.of(context);
    final c = context.colors;
    final t = context.texts;
    final titleBlock = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(title, style: t.title),
        if (subtitle != null)
          Text(subtitle!, style: t.mono.copyWith(fontSize: 12, color: c.text3)),
      ],
    );
    final children = <Widget>[
      if (icon != null)
        Align(
          alignment: Alignment.centerLeft,
          child: ToneIconBox(icon: icon!, tone: iconTone),
        ),
      if (title.isNotEmpty || leading != null || onClose != null)
        Row(
          spacing: 12,
          children: [
            ?leading,
            Expanded(child: titleBlock),
            if (onClose != null)
              IconButton(
                onPressed: onClose,
                tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                icon: Icon(Icons.close, size: 20, color: c.text2),
              ),
          ],
        ),
      if (body != null)
        Text(body!, style: t.bodySm.copyWith(fontSize: 14, height: 1.5)),
      ...content,
      if (actions.isNotEmpty)
        sheet
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: 10,
                children: actions.reversed.toList(),
              )
            : Padding(
                padding: const EdgeInsets.only(top: 4),
                child: Wrap(
                  alignment: WrapAlignment.end,
                  spacing: 10,
                  runSpacing: 10,
                  children: actions,
                ),
              ),
    ];
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: 16,
      children: children,
    );
    if (sheet) {
      return Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 8),
        child: column,
      );
    }
    return Dialog(
      backgroundColor: c.surface,
      insetPadding: const EdgeInsets.all(24),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(24),
          child: column,
        ),
      ),
    );
  }
}

/// Bottom sheet frame: grab handle, optional title, content.
class AppSheet extends StatelessWidget {
  const AppSheet({super.key, this.title, required this.children});

  final String? title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(8, 8, 8, 16),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(top: 4, bottom: 12),
                decoration: BoxDecoration(
                  color: c.border,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
            if (title != null)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 14, 8),
                child: Text(
                  title!,
                  style: context.texts.titleSm.copyWith(fontSize: 17),
                ),
              ),
            ...children,
          ],
        ),
      ),
    );
  }
}

/// Shows [builder] (an [AppDialog]) as a centered dialog on medium/expanded
/// or as a bottom sheet on compact.
Future<T?> showAppDialog<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) {
  if (context.isCompact) {
    return showAppSheet<T>(
      context,
      dismissible: dismissible,
      builder: (ctx) => AppSheet(
        children: [_SheetMode(child: Builder(builder: builder))],
      ),
    );
  }
  return showDialog<T>(
    context: context,
    barrierDismissible: dismissible,
    builder: builder,
  );
}

/// Modal bottom sheet with the design shape (radius 24, scrim).
Future<T?> showAppSheet<T>(
  BuildContext context, {
  required WidgetBuilder builder,
  bool dismissible = true,
}) => showModalBottomSheet<T>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: dismissible,
  enableDrag: dismissible,
  builder: (ctx) => Padding(
    padding: EdgeInsets.only(bottom: MediaQuery.viewInsetsOf(ctx).bottom),
    child: builder(ctx),
  ),
);

/// Confirm dialog («Удалить у всех?», «Отозвать …?»); true when confirmed.
Future<bool> confirmAppDialog(
  BuildContext context, {
  required String title,
  required String body,
  required String confirmLabel,
  required String cancelLabel,
  bool danger = false,
  IconData? icon,
}) async {
  final r = await showAppDialog<bool>(
    context,
    builder: (ctx) {
      final size = AppDialog.inSheet(ctx)
          ? AppButtonSize.full
          : AppButtonSize.regular;
      return AppDialog(
        title: title,
        body: body,
        icon: icon,
        iconTone: danger ? Tone.danger : Tone.warning,
        actions: [
          AppButton(
            label: cancelLabel,
            variant: AppButtonVariant.outline,
            size: size,
            onPressed: () => Navigator.of(ctx).pop(false),
          ),
          AppButton(
            label: confirmLabel,
            variant: danger
                ? AppButtonVariant.danger
                : AppButtonVariant.primary,
            size: size,
            onPressed: () => Navigator.of(ctx).pop(true),
          ),
        ],
      );
    },
  );
  return r ?? false;
}

/// Menu row inside a sheet (`.navitem` in S08/S10 action sheets).
class SheetAction extends StatelessWidget {
  const SheetAction({
    super.key,
    required this.icon,
    required this.label,
    this.onTap,
    this.danger = false,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    return InkWell(
      onTap: onTap,
      borderRadius: BorderRadius.circular(10),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 13),
        child: Row(
          spacing: 10,
          children: [
            Icon(icon, size: 20, color: danger ? c.danger : c.text2),
            Expanded(
              child: Text(
                label,
                style: context.texts.body.copyWith(
                  fontSize: 14,
                  color: danger ? c.danger : c.text,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
