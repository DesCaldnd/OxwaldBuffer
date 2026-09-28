import 'package:flutter/material.dart' show DateUtils;
import 'package:flutter/widgets.dart';

import '../../l10n/gen/app_localizations.dart';

extension L10nX on BuildContext {
  AppLocalizations get l10n => AppLocalizations.of(this);
}

/// «только что» / «2 мин назад» / «3 ч назад» / «2 дн назад».
String relativeTime(AppLocalizations l, DateTime t, DateTime now) {
  final d = now.difference(t);
  if (d.inMinutes < 1) return l.timeNow;
  if (d.inHours < 1) return l.timeMinutes(d.inMinutes);
  if (d.inDays < 1) return l.timeHours(d.inHours);
  return l.timeDays(d.inDays);
}

/// `14:32`.
String clockTime(DateTime t) {
  final l = t.toLocal();
  return '${l.hour.toString().padLeft(2, '0')}:${l.minute.toString().padLeft(2, '0')}';
}

/// «312 Б», «2,4 МБ», «1,2 ГБ» (ru decimal comma, en dot).
String formatBytes(AppLocalizations l, int n) {
  String num(double v) {
    final s = v >= 10 ? v.round().toString() : v.toStringAsFixed(1);
    final t = s.endsWith('.0') ? s.substring(0, s.length - 2) : s;
    return l.localeName.startsWith('ru') ? t.replaceAll('.', ',') : t;
  }

  if (n < 1024) return l.bytesB('$n');
  // Promote when rounding would print «1024 МБ» (e.g. 4 GiB − 1 → «4 ГБ»).
  var v = n / 1024;
  var unit = 0;
  while (unit < 2 && v.round() >= 1024) {
    v /= 1024;
    unit++;
  }
  return switch (unit) {
    0 => l.bytesKB(num(v)),
    1 => l.bytesMB(num(v)),
    _ => l.bytesGB(num(v)),
  };
}

/// «30 с» / «1 мин» / «15 мин» (minutes rounded up from 60 s on).
String formatDurationShort(AppLocalizations l, int seconds) => seconds < 60
    ? l.durSeconds(seconds)
    : l.durMinutes((seconds + 59) ~/ 60);

/// `0:42` countdown.
String formatCountdown(int seconds) =>
    '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

/// History day group of [t] relative to [now].
enum DayGroup { today, yesterday, earlier }

DayGroup dayGroupOf(DateTime t, DateTime now) {
  final a = DateUtils.dateOnly(t.toLocal());
  final b = DateUtils.dateOnly(now);
  final diff = b.difference(a).inDays;
  return diff <= 0 ? DayGroup.today : (diff == 1 ? DayGroup.yesterday : DayGroup.earlier);
}
