import 'package:flutter/widgets.dart';
import 'package:lucide_icons_flutter/lucide_icons.dart';

import '../../util/format.dart';
import '../../widgets/widgets.dart';

/// S15 pause toast: «Синхронизация на паузе до 14:48 · Возобновить».
void showPauseToast(BuildContext context, DateTime until,
    {required VoidCallback onResume}) {
  final l = context.l10n;
  showAppToast(context, l.toastPausedUntil(clockTime(until)),
      kind: ToastKind.warning,
      icon: LucideIcons.pause,
      actionLabel: l.toastResume,
      onAction: onResume);
}
