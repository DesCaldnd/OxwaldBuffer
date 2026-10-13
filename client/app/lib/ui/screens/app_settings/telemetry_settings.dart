import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../../state/providers.dart';
import '../../util/format.dart';
import 'settings_rows.dart';

/// «Отправлять отчёты об ошибках и метрики» (default on): crashes, errors
/// and performance metrics go to the user's own Buffer server, never clip
/// contents or file names. Applied to the core by `ConnectionLifecycle`.
class TelemetryRow extends ConsumerWidget {
  const TelemetryRow({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final l = context.l10n;
    return SwitchRow(
      icon: LucideIcons.activity,
      title: l.setSendTelemetry,
      subtitle: l.setSendTelemetryHint,
      value: ref.watch(settingsProvider.select((s) => s.sendTelemetry)),
      onChanged: ref.read(settingsProvider.notifier).setSendTelemetry,
    );
  }
}
