import 'package:flutter/material.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../theme/theme.dart';
import '../util/format.dart';

/// Text field of DESIGN.md §4: label above, 48 px, surface2 fill,
/// 2 px primary border on focus, 2 px danger on error, message below.
class AppTextField extends StatefulWidget {
  const AppTextField({
    super.key,
    this.label,
    this.optionalLabel,
    this.hint,
    this.error,
    this.helper,
    this.helperIcon,
    this.helperSuccess = false,
    this.controller,
    this.initialValue,
    this.password = false,
    this.mono = false,
    this.enabled = true,
    this.autofocus = false,
    this.suffix,
    this.onChanged,
    this.onSubmitted,
    this.textInputAction,
    this.keyboardType,
    this.focusNode,
  });

  final String? label;

  /// «необязательно» appended to the label in text3.
  final String? optionalLabel;
  final String? hint;

  /// Error message (danger, with alert icon); also turns the border red.
  final String? error;

  /// Hint under the field (text3), or success confirmation.
  final String? helper;
  final IconData? helperIcon;
  final bool helperSuccess;
  final TextEditingController? controller;
  final String? initialValue;

  /// Obscured with an eye toggle.
  final bool password;
  final bool mono, enabled, autofocus;
  final Widget? suffix;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final TextInputAction? textInputAction;
  final TextInputType? keyboardType;
  final FocusNode? focusNode;

  @override
  State<AppTextField> createState() => _AppTextFieldState();
}

class _AppTextFieldState extends State<AppTextField> {
  late final FocusNode _focus = widget.focusNode ?? FocusNode();
  TextEditingController? _own;
  var _obscure = true;

  TextEditingController get _ctl =>
      widget.controller ?? (_own ??= TextEditingController(text: widget.initialValue));

  @override
  void initState() {
    super.initState();
    _focus.addListener(_onFocus);
  }

  void _onFocus() => setState(() {});

  @override
  void dispose() {
    _focus.removeListener(_onFocus);
    if (widget.focusNode == null) _focus.dispose();
    _own?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final t = context.texts;
    final l = context.l10n;
    final focused = _focus.hasFocus;
    final hasError = widget.error != null;
    final style = (widget.mono
            ? t.mono.copyWith(fontSize: 14)
            : t.body.copyWith(color: c.text))
        .copyWith(height: 1.3);
    final borderColor = hasError ? c.danger : (focused ? c.primary : Colors.transparent);

    final field = AnimatedContainer(
      duration: Motion.hover,
      height: 48,
      padding: EdgeInsets.only(left: 13, right: widget.password || widget.suffix != null ? 4 : 13),
      decoration: BoxDecoration(
        color: focused ? c.surface : c.surface2,
        borderRadius: BorderRadius.circular(Radii.sm),
        border: Border.all(color: borderColor, width: 2),
      ),
      child: Row(children: [
        Expanded(
          child: TextField(
            controller: _ctl,
            focusNode: _focus,
            enabled: widget.enabled,
            autofocus: widget.autofocus,
            obscureText: widget.password && _obscure,
            onChanged: widget.onChanged,
            onSubmitted: widget.onSubmitted,
            textInputAction: widget.textInputAction,
            keyboardType: widget.keyboardType,
            autocorrect: !widget.password && !widget.mono,
            enableSuggestions: !widget.password,
            style: style,
            cursorColor: c.primary,
            decoration: InputDecoration.collapsed(
              hintText: widget.hint,
              hintStyle: style.copyWith(color: c.text3),
            ),
          ),
        ),
        ?widget.suffix,
        if (widget.password)
          IconButton(
            tooltip: _obscure ? l.showPassword : l.hidePassword,
            onPressed: () => setState(() => _obscure = !_obscure),
            icon: Icon(_obscure ? LucideIcons.eye : LucideIcons.eyeOff,
                size: 16, color: c.text3),
          ),
      ]),
    );

    return Opacity(
      opacity: widget.enabled ? 1 : .5,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        spacing: 6,
        children: [
          if (widget.label != null)
            Text.rich(
              TextSpan(text: widget.label, children: [
                if (widget.optionalLabel != null)
                  TextSpan(
                      text: ' · ${widget.optionalLabel}',
                      style: TextStyle(color: c.text3, fontWeight: FontWeight.w400)),
              ]),
              style: t.bodySm.copyWith(fontWeight: FontWeight.w500),
            ),
          field,
          if (hasError)
            _Message(icon: LucideIcons.triangleAlert, text: widget.error!, color: c.danger)
          else if (widget.helper != null)
            _Message(
                icon: widget.helperIcon,
                text: widget.helper!,
                color: widget.helperSuccess ? c.success : c.text3),
        ],
      ),
    );
  }
}

class _Message extends StatelessWidget {
  const _Message({required this.icon, required this.text, required this.color});
  final IconData? icon;
  final String text;
  final Color color;

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: 6,
        children: [
          if (icon != null)
            Padding(padding: const EdgeInsets.only(top: 1), child: Icon(icon, size: 14, color: color)),
          Expanded(
            child: Text(text,
                style: context.texts.bodySm.copyWith(fontSize: 12.5, color: color)),
          ),
        ],
      );
}
