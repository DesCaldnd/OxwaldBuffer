import 'dart:async';

import 'package:flutter/widgets.dart';

/// Rebuilds [builder] every second with the remaining seconds of a
/// rate-limit wait ([seconds] → 0). Restarts when [seconds] changes.
/// Used by S04b and S13.
class Countdown extends StatefulWidget {
  const Countdown({super.key, required this.seconds, required this.builder});

  final int? seconds;
  final Widget Function(BuildContext context, int remaining) builder;

  @override
  State<Countdown> createState() => _CountdownState();
}

class _CountdownState extends State<Countdown> {
  Timer? _timer;
  var _left = 0;

  @override
  void initState() {
    super.initState();
    _start();
  }

  @override
  void didUpdateWidget(Countdown old) {
    super.didUpdateWidget(old);
    if (old.seconds != widget.seconds) _start();
  }

  void _start() {
    _timer?.cancel();
    _left = widget.seconds ?? 0;
    if (_left <= 0) return;
    _timer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (!mounted) return;
      setState(() => _left--);
      if (_left <= 0) t.cancel();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(context, _left);
}
