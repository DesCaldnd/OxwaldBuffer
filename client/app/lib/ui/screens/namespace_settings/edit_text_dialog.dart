import 'package:flutter/material.dart';

import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// Single-field edit dialog (rename device / namespace label / device name).
/// Returns the trimmed new value, or null when cancelled or unchanged.
Future<String?> showEditTextDialog(
  BuildContext context, {
  required String title,
  required String initial,
  String? label,
  String? helper,
  bool allowUnchanged = false,
}) =>
    showAppDialog<String>(
      context,
      builder: (_) => EditTextDialog(
          title: title, initial: initial, label: label, helper: helper,
          allowUnchanged: allowUnchanged),
    );

class EditTextDialog extends StatefulWidget {
  const EditTextDialog(
      {super.key,
      required this.title,
      required this.initial,
      this.allowUnchanged = false,
      this.label,
      this.helper});

  final String title;
  final String initial;
  final String? label;
  final String? helper;
  final bool allowUnchanged;

  @override
  State<EditTextDialog> createState() => _EditTextDialogState();
}

class _EditTextDialogState extends State<EditTextDialog> {
  late final _ctl = TextEditingController(text: widget.initial);

  @override
  void dispose() {
    _ctl.dispose();
    super.dispose();
  }

  String get _value => _ctl.text.trim();
  bool get _canSave => _value.isNotEmpty &&
      (widget.allowUnchanged || _value != widget.initial.trim());

  void _save() {
    if (_canSave) Navigator.of(context).pop(_value);
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    final size =
        AppDialog.inSheet(context) ? AppButtonSize.full : AppButtonSize.regular;
    return AppDialog(
      title: widget.title,
      content: [
        AppTextField(
          controller: _ctl,
          label: widget.label,
          helper: widget.helper,
          autofocus: true,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onSubmitted: (_) => _save(),
        ),
      ],
      actions: [
        AppButton(
            label: l.cancel,
            variant: AppButtonVariant.outline,
            size: size,
            onPressed: () => Navigator.of(context).pop()),
        AppButton(
            label: l.save, size: size, onPressed: _canSave ? _save : null),
      ],
    );
  }
}
