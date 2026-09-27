import '../platform/platform_interfaces.dart';

/// Bindings to register on this OS. Settings store the macOS form
/// (⇧⌘C / ⇧⌘V / ⇧⌘B); on Windows/Linux ⌘ becomes Ctrl
/// (Ctrl+Shift+C …) — the Win/Super key is never grabbed.
Map<HotkeyAction, HotkeyBinding> platformHotkeys(
    Map<HotkeyAction, HotkeyBinding> fromSettings,
    {required bool mac}) {
  if (mac) return Map.unmodifiable(fromSettings);
  return Map.unmodifiable({
    for (final e in fromSettings.entries)
      e.key: HotkeyBinding(
        key: e.value.key,
        shift: e.value.shift,
        alt: e.value.alt,
        control: e.value.control || e.value.meta,
      ),
  });
}

/// True when two binding maps register the same shortcuts.
bool sameHotkeys(
    Map<HotkeyAction, HotkeyBinding> a, Map<HotkeyAction, HotkeyBinding> b) {
  if (a.length != b.length) return false;
  for (final e in a.entries) {
    if (b[e.key] != e.value) return false;
  }
  return true;
}
