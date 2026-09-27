import 'package:flutter/material.dart';

import '../../theme/theme.dart';
import 'history_list.dart';

/// S08 «История»: phone tab (compact) or separate page (medium/expanded).
class HistoryScreen extends StatelessWidget {
  const HistoryScreen({super.key});

  @override
  Widget build(BuildContext context) {
    if (context.isCompact) {
      return const HistoryView(layout: HistoryLayout.compact);
    }
    return Align(
      alignment: Alignment.topCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 820),
        child: const HistoryView(layout: HistoryLayout.page),
      ),
    );
  }
}
