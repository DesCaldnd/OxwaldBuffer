import 'package:flutter/material.dart';

/// go_router page shown as a modal dialog route (desktop S02/S04, S09).
class DialogPage<T> extends Page<T> {
  const DialogPage({required this.child, super.key, super.name});

  final Widget child;

  @override
  Route<T> createRoute(BuildContext context) => DialogRoute<T>(
        context: context,
        settings: this,
        barrierColor: Theme.of(context).colorScheme.scrim,
        builder: (_) => child,
      );
}
