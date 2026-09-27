import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import 'history_list.dart';

/// S08 as the 320 px right panel of the expanded home (placed by
/// AdaptiveShell).
class HistoryPanel extends StatelessWidget {
  const HistoryPanel({super.key});

  @override
  Widget build(BuildContext context) => ColoredBox(
        color: context.colors.surface,
        child: const HistoryView(layout: HistoryLayout.panel),
      );
}
