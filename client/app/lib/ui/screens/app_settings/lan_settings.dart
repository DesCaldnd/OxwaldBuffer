import 'package:buffer_core/buffer_core.dart' show BleRadioState;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../util/format.dart';
import 'settings_rows.dart';

/// «Доставка по локальной сети» (default on): clips also go directly to
/// nearby devices on the same Wi-Fi / LAN. Shown only where supported
/// ([localDeliverySupportedProvider]).
class LocalDeliveryRow extends ConsumerWidget {
  const LocalDeliveryRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SwitchRow(
      icon: LucideIcons.wifi,
      title: l.setLocalDelivery,
      subtitle: l.setLocalDeliveryHint,
      value: ref.watch(settingsProvider.select((s) => s.localNetworkDelivery)),
      onChanged: ref.read(settingsProvider.notifier).setLocalNetworkDelivery,
    );
  }
}

/// «Bluetooth» (default on): clips and small files go to nearby devices
/// over Bluetooth LE when there is no shared network (spec/bt.md). Shown
/// only where supported ([bluetoothSupportedProvider]); the subtitle says
/// when the permission was denied or Bluetooth is off.
class BluetoothDeliveryRow extends ConsumerWidget {
  const BluetoothDeliveryRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    final on = ref.watch(settingsProvider.select((s) => s.bluetoothDelivery));
    final radio = ref.watch(lanStatusProvider.select((s) => s.bluetoothState));
    final hint = l.setBluetoothDeliveryHint(
      formatBytes(l, ref.watch(bluetoothPayloadCapProvider)),
    );
    final denied = on && radio == BleRadioState.unauthorized;
    return SwitchRow(
      icon: denied ? LucideIcons.bluetoothOff : LucideIcons.bluetooth,
      title: l.setBluetoothDelivery,
      subtitle: !on
          ? hint
          : switch (radio) {
              BleRadioState.unauthorized => l.setBluetoothDenied,
              BleRadioState.poweredOff => l.setBluetoothOff,
              _ => hint,
            },
      value: on,
      onChanged: ref.read(settingsProvider.notifier).setBluetoothDelivery,
    );
  }
}
