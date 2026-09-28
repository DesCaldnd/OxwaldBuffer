/// Detection of actionable fragments in text clips: links, phone numbers
/// and one-time (2FA / OTP) codes. Pure Dart (no Flutter), so it is
/// unit-tested exhaustively in `test/text/text_actions_test.dart`.
///
/// The detector is deliberately conservative: a missed phone number is
/// harmless, while a «Позвонить» chip on a price, a date, an IP address or
/// a card number looks broken. Every candidate must pass explicit checks.
library;

enum TextActionKind {
  /// http(s) link or a bare `www.` host; [TextAction.value] is the URL to
  /// open (`https://` is added to `www.` links).
  url,

  /// Phone number; [TextAction.value] is the dialable form (`+79161234567`,
  /// `88005553535`) used for `tel:` and «Скопировать номер».
  phone,

  /// One-time code; [TextAction.value] is just the digits (`482913`).
  code,
}

/// One detected fragment.
class TextAction {
  const TextAction(this.kind, this.value, this.start, this.end);

  final TextActionKind kind;

  /// Normalized value (see [TextActionKind]).
  final String value;

  /// Range of the fragment in the source text (`[start, end)`).
  final int start, end;

  /// `tel:` URI for [TextActionKind.phone].
  Uri? get telUri =>
      kind == TextActionKind.phone ? Uri(scheme: 'tel', path: value) : null;

  @override
  bool operator ==(Object other) =>
      other is TextAction &&
      other.kind == kind &&
      other.value == value &&
      other.start == start &&
      other.end == end;

  @override
  int get hashCode => Object.hash(kind, value, start, end);

  @override
  String toString() => 'TextAction(${kind.name}, $value, $start..$end)';
}

/// Only the beginning of huge clips is scanned (chips are a convenience).
const textActionsScanLimit = 64 * 1024;

/// Finds links, phone numbers and one-time codes in [text], in order of
/// appearance per kind: links first, then phones, then at most one code.
/// At most [maxPerKind] links / phones are returned; equal values are
/// reported once.
List<TextAction> detectTextActions(String text, {int maxPerKind = 3}) {
  if (text.length > textActionsScanLimit) {
    text = text.substring(0, textActionsScanLimit);
  }
  final urls = _urls(text, maxPerKind);
  final taken = [for (final u in urls) (u.start, u.end)];
  final phones = _phones(text, taken, maxPerKind);
  taken.addAll([for (final p in phones) (p.start, p.end)]);
  final code = _code(text, taken);
  return [...urls, ...phones, ?code];
}

bool _overlaps(List<(int, int)> taken, int s, int e) =>
    taken.any((r) => s < r.$2 && e > r.$1);

// ---------------------------------------------------------------- links

final _urlRe = RegExp(r'(?:https?://|www\.)[^\s<>"`{}|\\^]+',
    caseSensitive: false);

/// Trailing characters that end a sentence rather than the URL.
const _urlTrailing = '.,;:!?\'"»”’…';

List<TextAction> _urls(String text, int max) {
  final out = <TextAction>[];
  final seen = <String>{};
  for (final m in _urlRe.allMatches(text)) {
    if (out.length >= max) break;
    // Part of a longer token («foo.www.bar», «xhttps://»).
    if (m.start > 0 && RegExp(r'[\p{L}\p{N}_.@/-]', unicode: true)
        .hasMatch(text[m.start - 1])) {
      continue;
    }
    var raw = m[0]!;
    // Strip sentence punctuation and unbalanced closing brackets.
    while (raw.isNotEmpty) {
      final last = raw[raw.length - 1];
      if (_urlTrailing.contains(last)) {
        raw = raw.substring(0, raw.length - 1);
        continue;
      }
      final open = switch (last) { ')' => '(', ']' => '[', _ => null };
      if (open != null &&
          open.allMatches(raw).length < last.allMatches(raw).length) {
        raw = raw.substring(0, raw.length - 1);
        continue;
      }
      break;
    }
    final href = raw.toLowerCase().startsWith('www.') ? 'https://$raw' : raw;
    final uri = Uri.tryParse(href);
    if (uri == null ||
        !(uri.scheme.toLowerCase() == 'http' ||
            uri.scheme.toLowerCase() == 'https') ||
        !_validHost(_decodedHost(uri.host))) {
      continue;
    }
    if (!seen.add(href)) continue;
    out.add(TextAction(TextActionKind.url, href, m.start, m.start + raw.length));
  }
  return out;
}

/// Percent-decoded [host]; empty (not a link) when the escapes are not
/// valid UTF-8 (`https://%ff.com` would otherwise throw).
String _decodedHost(String host) {
  try {
    return Uri.decodeComponent(host);
  } on FormatException {
    return '';
  } on ArgumentError {
    return '';
  }
}

/// A host with a dot and no empty labels (`www.` alone is not a link),
/// `localhost`, or a bracketed IPv6 literal.
bool _validHost(String host) {
  if (host.isEmpty) return false;
  if (host == 'localhost' || host.contains(':') || _isIPv4(host)) return true;
  final labels = host.split('.');
  return labels.length >= 2 &&
      labels.every((l) => l.isNotEmpty) &&
      RegExp(r'^(?:\p{L}{2,}|xn--[a-z0-9-]+)$', unicode: true)
          .hasMatch(labels.last);
}

bool _isIPv4(String host) {
  final p = host.split('.');
  return p.length == 4 &&
      p.every((x) => RegExp(r'^\d{1,3}$').hasMatch(x) && int.parse(x) <= 255);
}

// --------------------------------------------------------------- phones

/// International: `+` country code, digits with single spaces / dashes and
/// at most one pair of parentheses. RU domestic: `8 (916) 123-45-67`,
/// `8-800-555-35-35`, `89161234567`.
final _intlRe = RegExp(r'\+\d(?:[ \-]?\(?\d+\)?)+');
final _ruRe = RegExp(
    r'8(?:[ \-]?\(\d{3}\)[ \-]?|[ \-]?\d{3}[ \-]?)\d{3}[ \-]?\d{2}[ \-]?\d{2}');

/// Characters that may not touch a phone number (it would be part of a
/// longer token: an account number, an IP, a decimal, a word).
final _phoneNeighbour = RegExp(r'[\p{L}\p{N}_+./,:#$€£₽@=%*&]', unicode: true);

final _digitSep = RegExp(r'^\d[ \-]$');
final _sepDigit = RegExp(r'[ \-]\d');
final _sentencePunct = RegExp(r'[.,:]');
final _alnum = RegExp(r'[\p{L}\p{N}]', unicode: true);

List<TextAction> _phones(String text, List<(int, int)> taken, int max) {
  final found = <TextAction>[];
  final seen = <String>{};

  void consider(int s, int e, String value) {
    if (found.length >= max || _overlaps(taken, s, e)) return;
    if (found.any((f) => s < f.end && e > f.start)) return;
    if (s > 0 && _phoneNeighbour.hasMatch(text[s - 1])) return;
    // «-» or a digit group right before/after: a longer number.
    if (s > 1 && _digitSep.hasMatch(text.substring(s - 2, s))) return;
    if (e < text.length) {
      final next = text[e];
      if (_phoneNeighbour.hasMatch(next) &&
          !(_sentencePunct.hasMatch(next) &&
              (e + 1 >= text.length || !_alnum.hasMatch(text[e + 1])))) {
        return;
      }
      // Anchored at e: no copy of the rest of the text (linear scan).
      if (_sepDigit.matchAsPrefix(text, e) != null) return;
    }
    if (!seen.add(value)) return;
    found.add(TextAction(TextActionKind.phone, value, s, e));
  }

  for (final m in _intlRe.allMatches(text)) {
    final raw = m[0]!;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length < 9 || digits.length > 15) continue;
    final open = '('.allMatches(raw).length;
    final close = ')'.allMatches(raw).length;
    if (open != close || open > 1) continue;
    if (open == 1 && raw.indexOf('(') > raw.indexOf(')')) continue;
    // Groups of one digit look like a list of numbers, not a phone.
    final groups = raw
        .substring(1)
        .split(RegExp(r'[ \-()]+'))
        .where((g) => g.isNotEmpty)
        .skip(1);
    if (groups.any((g) => g.length == 1)) continue;
    // NANP (+1) and Russia/Kazakhstan (+7) have fixed lengths.
    if ((digits.startsWith('1') || digits.startsWith('7')) &&
        digits.length != 11) {
      continue;
    }
    consider(m.start, m.end, '+$digits');
  }
  for (final m in _ruRe.allMatches(text)) {
    final raw = m[0]!;
    final digits = raw.replaceAll(RegExp(r'\D'), '');
    if (digits.length != 11) continue;
    // Unformatted «8XXXXXXXXXX» only for RU area codes (3xx/4xx/8xx/9xx).
    if (!raw.contains(RegExp(r'[ \-()]')) && !'3489'.contains(digits[1])) {
      continue;
    }
    consider(m.start, m.end, digits);
  }
  found.sort((a, b) => a.start.compareTo(b.start));
  return found;
}

// ----------------------------------------------------------------- codes

/// Words that announce a one-time code on their own (stems,
/// case-insensitive): the code may be anywhere within
/// [_codeKeywordDistance] characters, before or after.
final _strongKeyword = RegExp(
    r'(?<![\p{L}\p{N}])(?:otp|passcode|pass code|2fa|mfa|one[- ]time|'
    r'(?:verification|security|confirmation|login|log-in|sign-in|signin|'
    r'access|auth|authentication|authorization) (?:code|pin)|'
    r'код\p{L}*|парол\p{L}*|подтвержд\p{L}*|проверочн\p{L}*|одноразов\p{L}*|'
    r'авторизац\p{L}*|верификац\p{L}*|пин)(?![\p{L}])',
    caseSensitive: false,
    unicode: true);

/// Generic English words ("code", "PIN", "verification") count only when
/// the code follows right after them («code: 4829», «PIN is 0000»), and
/// never for the usual non-OTP codes («zip code 90210», «error code
/// 4040»).
final _weakKeyword = RegExp(
    r'(?<![\p{L}\p{N}])(?<!(?:zip|area|postal|post|country|source|promo|'
    r'promotional|discount|coupon|voucher|gift|error|status|exit|return|'
    r'product|item|tracking|order|dress|bar|qr|region|swift|sort|iso|http|'
    r'reference|ref|tax|color|colour|zip|access|security|verification|'
    r'confirmation|login|log-in|sign-in|signin|auth|authentication|'
    r'authorization)[ -])(?:code|codes|pin|verification)(?![\p{L}])',
    caseSensitive: false,
    unicode: true);

/// What may separate a generic keyword from its code: «code: », «code is »,
/// «PIN - », «code 1234».
final _weakGap =
    RegExp(r'[ \t]*(?:[:=\-–—][ \t]*)?(?:(?:is|was)[ \t]*:?[ \t]*)?');

/// Runs of digits joined by single separators: «482913», «482 913»,
/// «28.09.2026», «4111 1111 1111 1111», «1,299.99».
final _numberRun = RegExp(r'\d+(?:[ \-.,/:]\d+)*');

/// Max distance (characters) between a strong keyword and its code.
const _codeKeywordDistance = 48;

/// Shapes of a code: 4–8 digits, or «123 456» / «123-456» / «1234 5678».
final _codeShape = RegExp(r'^(?:\d{4,8}|\d{3}[ \-]\d{3}|\d{4}[ \-]\d{4})$');

// The neighbourhood checks below are anchored at the candidate
// (matchAsPrefix, lookbehind) so that no substring of the text is copied:
// scanning stays linear in the text length.

/// The candidate is glued to a word or a symbol («ab1234», «#1234»)...
final _codeBefore =
    RegExp(r'(?<=[\p{L}_+#$€£₽№@&*=/\\-])', unicode: true);

/// ...unless it is Google's «G-482913 is your verification code».
final _googlePrefix = RegExp(r'(?<=(?<![\p{L}])G-)', unicode: true);

/// A decimal / time / date continues with «.5», «:30»…
final _codeContinues = RegExp(r'[.,:/]\d');

final _codeAfter = RegExp(
    r'(?:[\p{L}_%$€£₽°@&*=/\\]|\s*(?:₽|руб|р\.|rub|usd|eur|€|\$|%|'
    r'года?|г\.|year|years|шт|pcs|km|км|kg|кг|mb|мб|gb|гб|px)(?![\p{L}]))',
    caseSensitive: false,
    unicode: true);

TextAction? _code(String text, List<(int, int)> taken) {
  final candidates = <RegExpMatch>[];
  for (final m in _numberRun.allMatches(text)) {
    if (_overlaps(taken, m.start, m.end)) continue;
    if (!_codeShape.hasMatch(m[0]!)) continue;
    if (_codeBefore.matchAsPrefix(text, m.start) != null &&
        _googlePrefix.matchAsPrefix(text, m.start) == null) {
      continue;
    }
    if (_codeContinues.matchAsPrefix(text, m.end) != null) continue;
    if (_codeAfter.matchAsPrefix(text, m.end) != null) continue;
    candidates.add(m);
  }
  if (candidates.isEmpty) return null;
  TextAction of(RegExpMatch m) => TextAction(TextActionKind.code,
      m[0]!.replaceAll(RegExp(r'\D'), ''), m.start, m.end);

  final strong = _strongKeyword.allMatches(text).toList();
  final weak = _weakKeyword.allMatches(text).toList();

  // The whole clip is (almost) just a code: «482913», «Код: 4829».
  if (candidates.length == 1) {
    final c = candidates.first;
    final rest = text
        .replaceRange(c.start, c.end, '')
        .replaceAll(_strongKeyword, '')
        .replaceAll(_weakKeyword, '')
        .replaceAll(RegExp(r'[\s\p{P}]', unicode: true), '');
    if (rest.isEmpty) return of(c);
  }

  // Otherwise the code must be near a keyword; the nearest one wins.
  // Candidates and keywords are both sorted by position: one merge pass.
  RegExpMatch? best;
  var bestDistance = _codeKeywordDistance + 1;
  var si = 0, wi = 0;
  for (final c in candidates) {
    // Strong keywords: the nearest one before and after the candidate.
    while (si < strong.length && strong[si].end <= c.start) {
      si++;
    }
    if (si > 0) {
      final d = c.start - strong[si - 1].end;
      if (d < bestDistance) (bestDistance, best) = (d, c);
    }
    if (si < strong.length && strong[si].start >= c.end) {
      final d = strong[si].start - c.end;
      if (d < bestDistance) (bestDistance, best) = (d, c);
    }
    // Generic keywords: only directly before the candidate.
    while (wi < weak.length && weak[wi].end <= c.start) {
      wi++;
    }
    if (wi > 0) {
      final k = weak[wi - 1];
      final gap = _weakGap.matchAsPrefix(text, k.end);
      if (gap != null && gap.end == c.start) {
        final d = c.start - k.end;
        if (d < bestDistance) (bestDistance, best) = (d, c);
      }
    }
  }
  return best == null ? null : of(best);
}
