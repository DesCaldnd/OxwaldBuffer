/// Bounded, deduplicating queue of redacted error reports.
library;

import 'dart:convert';

import 'redaction.dart';

/// One (deduplicated) redacted error waiting for upload.
class QueuedError {
  QueuedError({
    required this.kind,
    required this.type,
    required this.message,
    required this.stackTrace,
    required this.occurredAt,
    required this.appVersion,
    required this.fingerprint,
    this.count = 1,
    this.fatal = false,
  });

  /// `TelemetryErrorKind.name`.
  final String kind;
  final String type;
  final String message;
  final String stackTrace;
  final DateTime occurredAt;
  final String appVersion;
  final String fingerprint;
  int count;
  bool fatal;

  Map<String, Object?> toJson() => {
        'k': kind,
        't': type,
        'm': message,
        's': stackTrace,
        'at': occurredAt.toUtc().millisecondsSinceEpoch,
        'v': appVersion,
        'f': fingerprint,
        'n': count,
        if (fatal) 'x': true,
      };

  static QueuedError? fromJson(Object? j) {
    if (j is! Map) return null;
    final k = j['k'], t = j['t'], m = j['m'], s = j['s'], at = j['at'];
    final v = j['v'], f = j['f'], n = j['n'];
    if (k is! String ||
        t is! String ||
        m is! String ||
        s is! String ||
        at is! int ||
        v is! String ||
        f is! String ||
        n is! int) {
      return null;
    }
    // Re-applies the size limits (defensive: the store is not trusted).
    return QueuedError(
      kind: k,
      type: sanitizeTypeName(t),
      message: truncateMessage(m),
      stackTrace: truncateStackTrace(s),
      occurredAt: DateTime.fromMillisecondsSinceEpoch(at, isUtc: true),
      appVersion: v.length > 64 ? '' : v,
      fingerprint: f.length > 64 ? f.substring(0, 64) : f,
      count: n < 1 ? 1 : n,
      fatal: j['x'] == true,
    );
  }
}

class ErrorQueue {
  ErrorQueue({this.maxEntries = 30});

  /// Distinct errors kept; the oldest are dropped beyond.
  final int maxEntries;
  final _items = <QueuedError>[];

  static const _maxCount = 0xFFFFFFFF;

  List<QueuedError> get items => List.unmodifiable(_items);
  int get length => _items.length;
  bool get isEmpty => _items.isEmpty;

  /// Adds [e] or increments the count of the entry with its fingerprint
  /// (keeping the first `occurredAt`).
  void add(QueuedError e) {
    for (final x in _items) {
      if (x.fingerprint == e.fingerprint) {
        x.count = (x.count + e.count).clamp(1, _maxCount);
        x.fatal = x.fatal || e.fatal;
        return;
      }
    }
    _items.add(e);
    while (_items.length > maxEntries) {
      _items.removeAt(0);
    }
  }

  /// Copies of the first [n] entries (with their current counts).
  List<QueuedError> peek(int n) => [
        for (final x in _items.take(n))
          QueuedError(
              kind: x.kind,
              type: x.type,
              message: x.message,
              stackTrace: x.stackTrace,
              occurredAt: x.occurredAt,
              appVersion: x.appVersion,
              fingerprint: x.fingerprint,
              count: x.count,
              fatal: x.fatal),
      ];

  /// Removes what [sent] reported: entries whose count did not grow in the
  /// meantime go; others keep the extra occurrences.
  void ack(List<QueuedError> sent) {
    for (final s in sent) {
      final i = _items.indexWhere((x) => x.fingerprint == s.fingerprint);
      if (i < 0) continue;
      final x = _items[i];
      if (x.count <= s.count) {
        _items.removeAt(i);
      } else {
        x.count -= s.count;
      }
    }
  }

  void clear() => _items.clear();

  String encode() => jsonEncode([for (final x in _items) x.toJson()]);

  /// Adds the persisted entries in [json] (invalid ones are skipped).
  void decodeInto(String json) {
    Object? list;
    try {
      list = jsonDecode(json);
    } on FormatException {
      return;
    }
    if (list is! List) return;
    final restored = [
      for (final j in list) ?QueuedError.fromJson(j),
    ];
    // Persisted entries are older than anything recorded since start.
    final current = List.of(_items);
    _items.clear();
    for (final e in [...restored, ...current]) {
      add(e);
    }
  }
}
