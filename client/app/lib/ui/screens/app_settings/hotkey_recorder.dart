import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../platform/platform_interfaces.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// Builds a [HotkeyBinding] from a pressed [key] and the currently held
/// modifiers. Returns null unless the key is a letter/digit and at least one
/// modifier is held.
HotkeyBinding? bindingFromKey(
  LogicalKeyboardKey key, {
  required bool shift,
  required bool meta,
  required bool control,
  required bool alt,
}) {
  final label = key.keyLabel.toUpperCase();
  if (label.length != 1 || !RegExp(r'^[A-Z0-9]$').hasMatch(label)) return null;
  if (!(meta || control || alt)) return null;
  return HotkeyBinding(
      key: label, shift: shift, meta: meta, control: control, alt: alt);
}

/// S12 hotkey chip: shows the binding; on click enters the recording state
/// («Нажмите сочетание…»), captures the next modifier+key combo and reports
/// it via [onChanged]. Esc or focus loss cancels.
class HotkeyRecorder extends StatefulWidget {
  const HotkeyRecorder({
    super.key,
    required this.binding,
    required this.mac,
    required this.onChanged,
    this.initiallyRecording = false,
  });

  final HotkeyBinding binding;
  final bool mac;
  final ValueChanged<HotkeyBinding> onChanged;

  /// Start in the recording state (goldens).
  final bool initiallyRecording;

  @override
  State<HotkeyRecorder> createState() => _HotkeyRecorderState();
}

class _HotkeyRecorderState extends State<HotkeyRecorder> {
  final _focus = FocusNode(debugLabel: 'HotkeyRecorder');
  late bool _recording = widget.initiallyRecording;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus && _recording) setState(() => _recording = false);
    });
    if (_recording) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => mounted ? _focus.requestFocus() : null);
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    super.dispose();
  }

  void _start() {
    setState(() => _recording = true);
    _focus.requestFocus();
  }

  void _stop() {
    setState(() => _recording = false);
    _focus.unfocus();
  }

  KeyEventResult _onKey(FocusNode node, KeyEvent e) {
    if (!_recording) return KeyEventResult.ignored;
    if (e is! KeyDownEvent) return KeyEventResult.handled;
    if (e.logicalKey == LogicalKeyboardKey.escape) {
      _stop();
      return KeyEventResult.handled;
    }
    final kb = HardwareKeyboard.instance;
    final b = bindingFromKey(e.logicalKey,
        shift: kb.isShiftPressed,
        meta: kb.isMetaPressed,
        control: kb.isControlPressed,
        alt: kb.isAltPressed);
    if (b != null) {
      _stop();
      widget.onChanged(b);
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final l = context.l10n;
    return Focus(
      focusNode: _focus,
      onKeyEvent: _onKey,
      child: Tooltip(
        message: _recording ? l.s12HotkeyCancel : l.s12HotkeyChange,
        child: Semantics(
          button: true,
          label: l.s12HotkeyChange,
          child: MouseRegion(
            cursor: SystemMouseCursors.click,
            child: GestureDetector(
              onTap: _recording ? _stop : _start,
              child: HotkeyChip(
                _recording ? l.hkRecording : widget.binding.label(mac: widget.mac),
                recording: _recording,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
