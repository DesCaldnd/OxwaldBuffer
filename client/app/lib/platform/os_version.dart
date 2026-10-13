/// Coarse OS version for telemetry (≤ 64 chars) from
/// `Platform.operatingSystemVersion`, without build strings, dates or host
/// details:
///
/// * macOS / iOS `Version 14.5 (Build 23F79)` → `14.5`;
/// * Windows `"Windows 10 Pro" 10.0 (Build 22631)` → `10.0.22631`;
/// * Linux / Android `Linux 6.5.0-27-generic #28-Ubuntu SMP …` →
///   `Linux 6.5.0-27-generic`.
String coarseOsVersion(String raw) {
  final s = raw.trim();
  final apple = RegExp(r'Version (\d+(?:\.\d+)*)').firstMatch(s);
  if (apple != null) return _cap(apple.group(1)!);
  final win = RegExp(r'(\d+\.\d+) \(Build (\d+)\)').firstMatch(s);
  if (win != null) return _cap('${win.group(1)}.${win.group(2)}');
  final linux = RegExp(r'^(\w+) (\S+)').firstMatch(s);
  if (linux != null) return _cap('${linux.group(1)} ${linux.group(2)}');
  final hash = s.indexOf('#');
  return _cap((hash >= 0 ? s.substring(0, hash) : s).trim());
}

String _cap(String s) => s.length <= 64 ? s : s.substring(0, 64);
