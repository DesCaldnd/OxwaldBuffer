import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../platform/platform_interfaces.dart';
import '../../../state/providers.dart';
import '../../util/format.dart';
import '../../widgets/widgets.dart';
import 'clipboard_settings.dart';
import 'files_settings.dart';
import 'hotkey_recorder.dart';
import 'lan_settings.dart';
import 'pause_toast.dart';
import 'security_settings.dart';
import 'settings_rows.dart';
import 'telemetry_settings.dart';

/// Desktop groups of S12: Синхронизация, Горячие клавиши | Система,
/// Внешний вид, Хранилище (two columns when [twoColumns]).
class DesktopSettings extends ConsumerWidget {
  const DesktopSettings(
      {super.key, required this.twoColumns, this.recording});

  final bool twoColumns;

  /// Hotkey shown in the recording state initially (goldens).
  final HotkeyAction? recording;

  void _pause(BuildContext context, WidgetRef ref, int minutes) async {
    final n = ref.read(settingsProvider.notifier);
    await n.pauseFor(Duration(minutes: minutes));
    if (!context.mounted) return;
    final until = ref.read(settingsProvider).pausedUntil;
    if (until == null) return;
    showPauseToast(context, until, onResume: n.resume);
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final s = ref.watch(settingsProvider);
    final n = ref.read(settingsProvider.notifier);
    final mac = ref.watch(platformServicesProvider).isMac;
    final now = ref.watch(clockProvider)();
    final paused = s.isPaused(now);
    final copy = mac ? '⌘C' : 'Ctrl+C';
    final paste = mac ? '⌘V' : 'Ctrl+V';

    Widget hotkey(HotkeyAction a, String title) => SettingsRow(
          title: title,
          trailing: HotkeyRecorder(
            key: ValueKey(a),
            binding: s.hotkeys[a] ?? AppSettings.defaultHotkeys[a]!,
            mac: mac,
            initiallyRecording: recording == a,
            onChanged: (b) => n.setHotkey(a, b),
          ),
        );

    final left = [
      SettingsGroup(title: l.setSync, children: [
        SwitchRow(
            icon: LucideIcons.upload,
            title: l.setAutoSend,
            subtitle: l.setAutoSendHint(copy),
            value: s.autoSend,
            onChanged: n.setAutoSend),
        SwitchRow(
            icon: LucideIcons.download,
            title: l.setAutoReceive,
            subtitle: l.setAutoReceiveHint(paste),
            value: s.autoReceive,
            onChanged: n.setAutoReceive),
        SettingsRow(
          icon: LucideIcons.image,
          title: l.setPrefer,
          trailing: Segmented<bool>(
            options: [(true, l.setPreferImage), (false, l.setPreferText)],
            value: s.preferImage,
            onChanged: n.setPreferImage,
          ),
        ),
        SwitchRow(
            icon: LucideIcons.lock,
            title: l.setSkipPasswordManagers,
            value: s.skipPasswordManagers,
            onChanged: n.setSkipPasswordManagers),
        if (!s.skipPasswordManagers) const SendConcealedAsSecretRow(),
        const SendRichTextRow(),
        if (ref.watch(localDeliverySupportedProvider))
          const LocalDeliveryRow(),
        if (ref.watch(bluetoothSupportedProvider))
          const BluetoothDeliveryRow(),
        const SecretLifetimeRow(),
        const ClearClipboardRow(),
        SettingsRow(
          icon: LucideIcons.pause,
          title: l.setPause,
          subtitle:
              paused ? l.statusPausedUntil(clockTime(s.pausedUntil!)) : null,
          trailing: paused
              ? AppButton(
                  label: l.setResume,
                  variant: AppButtonVariant.outline,
                  size: AppButtonSize.small,
                  onPressed: n.resume)
              : Segmented<int>(
                  options: [
                    (5, l.setPause5),
                    (15, l.setPause15),
                    (60, l.setPause60)
                  ],
                  value: null,
                  onChanged: (m) => _pause(context, ref, m),
                ),
        ),
      ]),
      SettingsGroup(title: l.setHotkeys, children: [
        hotkey(HotkeyAction.push, l.hkPush),
        hotkey(HotkeyAction.pull, l.hkPull),
        hotkey(HotkeyAction.showWindow, l.hkShow),
      ]),
    ];
    final right = [
      SettingsGroup(title: l.setSystem, children: [
        SwitchRow(
            icon: LucideIcons.power,
            title: l.setLaunchAtLogin,
            value: s.launchAtLogin,
            onChanged: n.setLaunchAtLogin),
        SwitchRow(
            icon: LucideIcons.bell,
            title: l.setNotifications,
            value: s.notifications,
            onChanged: n.setNotifications),
        SwitchRow(
            icon: LucideIcons.volume2,
            title: l.setSound,
            value: s.sound,
            onChanged: n.setSound),
        SwitchRow(
            icon: LucideIcons.x,
            title: l.setMinimizeToTray,
            value: s.minimizeToTray,
            onChanged: n.setMinimizeToTray),
        const TelemetryRow(),
      ]),
      const FilesSettingsGroup(),
      const SecuritySettingsGroup(),
      SettingsGroup(
          title: l.setAppearance,
          children: const [ThemeRow(), LanguageRow()]),
      SettingsGroup(
          title: l.setStorage, children: const [CacheRow(), AboutRow()]),
    ];

    Widget column(List<Widget> groups) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            for (var i = 0; i < groups.length; i++) ...[
              if (i > 0) const SizedBox(height: 12),
              groups[i],
            ],
          ],
        );

    if (!twoColumns) return column([...left, ...right]);
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      spacing: 18,
      children: [Expanded(child: column(left)), Expanded(child: column(right))],
    );
  }
}
