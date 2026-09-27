import 'dart:math';

/// Exponential backoff 1 s → 30 s with ±20 % jitter (CONTRACT.md §8).
class Backoff {
  Backoff({
    this.initial = const Duration(seconds: 1),
    this.max = const Duration(seconds: 30),
    Random? random,
  }) : _rng = random ?? Random();

  final Duration initial;
  final Duration max;
  final Random _rng;
  int attempt = 0;

  Duration next() {
    final base = initial.inMilliseconds * pow(2, attempt.clamp(0, 20));
    attempt++;
    final capped = base.clamp(0, max.inMilliseconds).toDouble();
    final jitter = 0.8 + 0.4 * _rng.nextDouble();
    return Duration(milliseconds: (capped * jitter).round());
  }

  void reset() => attempt = 0;
}
