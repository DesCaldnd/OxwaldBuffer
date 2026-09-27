import 'package:flutter/material.dart';

import '../theme/theme.dart';

/// Temporary body of a not-yet-implemented screen: shows its id and title.
/// Screen agents replace usages of this widget.
class PlaceholderBody extends StatelessWidget {
  const PlaceholderBody({super.key, required this.id, required this.title});

  final String id;
  final String title;

  @override
  Widget build(BuildContext context) => Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, spacing: 8, children: [
            Text(id,
                style: context.texts.mono.copyWith(color: context.colors.primary)),
            Text(title, style: context.texts.title, textAlign: TextAlign.center),
          ]),
        ),
      );
}
