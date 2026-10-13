/// In-memory aggregation of client metrics between two reports.
library;

/// Upper bounds (seconds) of the fixed histogram buckets; a final +Inf
/// bucket follows (telemetry.proto `HistogramValue`).
const telemetryBucketBounds = <double>[0.05, 0.1, 0.25, 0.5, 1, 2.5, 5, 10, 30];

/// Number of buckets per histogram (incl. +Inf).
const telemetryBucketCount = 10;

/// Largest counter delta sent in one report (the rest stays for the next).
const maxCounterValuePerReport = 1000000;

/// Protocol limits per report.
const maxCountersPerReport = 64;
const maxHistogramsPerReport = 16;

final _nameRe = RegExp(r'^[a-z0-9_]{1,32}$');
final _reasonRe = RegExp(r'^[a-z0-9_]{0,32}$');

/// Metric names must be `[a-z0-9_]`, ≤ 32 chars.
bool isValidMetricName(String n) => _nameRe.hasMatch(n);
bool isValidMetricReason(String r) => _reasonRe.hasMatch(r);

/// Non-cumulative bucket counts and sum of one histogram.
class HistogramData {
  HistogramData() : counts = List<int>.filled(telemetryBucketCount, 0);
  HistogramData.of(this.counts, this.sumSeconds);

  final List<int> counts;
  double sumSeconds = 0;

  bool get isEmpty => counts.every((c) => c == 0);

  static int bucketOf(double seconds) {
    for (var i = 0; i < telemetryBucketBounds.length; i++) {
      if (seconds <= telemetryBucketBounds[i]) return i;
    }
    return telemetryBucketCount - 1;
  }

  void observe(double seconds) {
    counts[bucketOf(seconds)]++;
    sumSeconds += seconds;
  }

  void merge(HistogramData o) {
    for (var i = 0; i < telemetryBucketCount; i++) {
      counts[i] += o.counts[i];
    }
    sumSeconds += o.sumSeconds;
  }

  Map<String, Object?> toJson() => {'b': counts, 's': sumSeconds};

  static HistogramData? fromJson(Object? j) {
    if (j is! Map) return null;
    final b = j['b'];
    final s = j['s'];
    if (b is! List || b.length != telemetryBucketCount || s is! num) return null;
    final counts = <int>[];
    for (final c in b) {
      if (c is! int || c < 0) return null;
      counts.add(c);
    }
    final sum = s.toDouble();
    return HistogramData.of(counts, sum.isFinite && sum >= 0 ? sum : 0);
  }
}

/// A taken (reset) part of the registry, merged back when the report fails.
class MetricsSnapshot {
  MetricsSnapshot(this.counters, this.histograms);

  /// (name, reason) → delta.
  final Map<(String, String), int> counters;
  final Map<String, HistogramData> histograms;

  bool get isEmpty => counters.isEmpty && histograms.isEmpty;
}

/// Counters keyed by (name, reason) and fixed-bucket histograms.
class MetricRegistry {
  final _counters = <(String, String), int>{};
  final _histograms = <String, HistogramData>{};

  /// Distinct keys kept at most (beyond: new keys are ignored) — keeps
  /// memory and the persisted state bounded.
  static const maxKeys = 256;

  bool get isEmpty => _counters.isEmpty && _histograms.isEmpty;
  Map<(String, String), int> get counters => Map.unmodifiable(_counters);
  Map<String, HistogramData> get histograms => Map.unmodifiable(_histograms);

  void count(String name, String reason, int by) {
    if (by <= 0) return;
    final k = (name, reason);
    final cur = _counters[k];
    if (cur == null && _counters.length >= maxKeys) return;
    _counters[k] = (cur ?? 0) + by;
  }

  void observe(String name, double seconds) {
    var h = _histograms[name];
    if (h == null) {
      if (_histograms.length >= maxKeys) return;
      h = _histograms[name] = HistogramData();
    }
    h.observe(seconds);
  }

  void clear() {
    _counters.clear();
    _histograms.clear();
  }

  /// Takes up to [maxCounters] counters (each ≤ [maxCounterValuePerReport];
  /// the rest stays) and up to [maxHistograms] histograms, resetting them.
  MetricsSnapshot take(
      {int maxCounters = maxCountersPerReport,
      int maxHistograms = maxHistogramsPerReport}) {
    final c = <(String, String), int>{};
    for (final k in _counters.keys.take(maxCounters).toList()) {
      final v = _counters[k]!;
      if (v > maxCounterValuePerReport) {
        c[k] = maxCounterValuePerReport;
        _counters[k] = v - maxCounterValuePerReport;
      } else {
        c[k] = v;
        _counters.remove(k);
      }
    }
    final h = <String, HistogramData>{};
    for (final k in _histograms.keys.take(maxHistograms).toList()) {
      h[k] = _histograms.remove(k)!;
    }
    return MetricsSnapshot(c, h);
  }

  /// Puts a snapshot back (report failed).
  void merge(MetricsSnapshot s) {
    s.counters.forEach((k, v) => _counters[k] = (_counters[k] ?? 0) + v);
    s.histograms.forEach((k, v) {
      final cur = _histograms[k];
      if (cur == null) {
        _histograms[k] = HistogramData.of(List.of(v.counts), v.sumSeconds);
      } else {
        cur.merge(v);
      }
    });
  }

  Map<String, Object?> toJson() => {
        'c': [
          for (final e in _counters.entries) [e.key.$1, e.key.$2, e.value],
        ],
        'h': {for (final e in _histograms.entries) e.key: e.value.toJson()},
      };

  /// Adds persisted state (invalid entries are skipped).
  void mergeJson(Object? j) {
    if (j is! Map) return;
    final c = j['c'];
    if (c is List) {
      for (final e in c) {
        if (e is List &&
            e.length == 3 &&
            e[0] is String &&
            e[1] is String &&
            e[2] is int &&
            isValidMetricName(e[0] as String) &&
            isValidMetricReason(e[1] as String)) {
          count(e[0] as String, e[1] as String, e[2] as int);
        }
      }
    }
    final h = j['h'];
    if (h is Map) {
      h.forEach((k, v) {
        final d = HistogramData.fromJson(v);
        if (k is String && isValidMetricName(k) && d != null) {
          merge(MetricsSnapshot(const {}, {k: d}));
        }
      });
    }
  }
}
