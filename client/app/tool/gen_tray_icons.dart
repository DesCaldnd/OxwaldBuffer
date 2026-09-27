// Generates the monochrome tray icons in assets/tray/ (S14).
//
//   dart run tool/gen_tray_icons.dart
//
// * macOS: black template PNGs (the menu bar tints them), 36 px = 18 pt @2x;
// * Linux: white PNGs (`*_light.png`) for dark panels;
// * Windows: white `.ico` (16 + 32 px, 32-bit BMP entries).
// States: normal, paused (struck through), error (dot bottom-right).
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

typedef Shape = bool Function(double x, double y);

bool _rrect(double x, double y, double l, double t, double r, double b, double rad) {
  if (x < l || x > r || y < t || y > b) return false;
  final cx = x < l + rad ? l + rad : (x > r - rad ? r - rad : x);
  final cy = y < t + rad ? t + rad : (y > b - rad ? b - rad : y);
  final dx = x - cx, dy = y - cy;
  return dx * dx + dy * dy <= rad * rad;
}

double _segDist(double x, double y, double ax, double ay, double bx, double by) {
  final vx = bx - ax, vy = by - ay;
  final t = (((x - ax) * vx + (y - ay) * vy) / (vx * vx + vy * vy)).clamp(0.0, 1.0);
  final dx = x - (ax + t * vx), dy = y - (ay + t * vy);
  return math.sqrt(dx * dx + dy * dy);
}

/// Clipboard glyph in a 36×36 design space.
bool _clipboard(double x, double y) {
  final board = _rrect(x, y, 6, 6, 30, 33, 3.5) && !_rrect(x, y, 8.6, 8.6, 27.4, 30.4, 1.5);
  final clip = _rrect(x, y, 12, 2.5, 24, 10, 2);
  final lines = _rrect(x, y, 12, 15.5, 24, 17.9, 1.2) || _rrect(x, y, 12, 21.5, 21, 23.9, 1.2);
  return board || clip || lines;
}

bool _paused(double x, double y) {
  final d = _segDist(x, y, 4, 4, 32, 32);
  if (d <= 1.4) return true;
  if (d <= 3.4) return false;
  return _clipboard(x, y);
}

bool _error(double x, double y) {
  final dx = x - 28.5, dy = y - 28.5;
  final r2 = dx * dx + dy * dy;
  if (r2 <= 5.5 * 5.5) return true;
  if (r2 <= 8 * 8) return false;
  return _clipboard(x, y);
}

/// Coverage (0..255) with 4×4 supersampling.
Uint8List _alpha(Shape s, int size) {
  final out = Uint8List(size * size);
  final k = 36 / size;
  for (var py = 0; py < size; py++) {
    for (var px = 0; px < size; px++) {
      var hit = 0;
      for (var sy = 0; sy < 4; sy++) {
        for (var sx = 0; sx < 4; sx++) {
          if (s((px + (sx + .5) / 4) * k, (py + (sy + .5) / 4) * k)) hit++;
        }
      }
      out[py * size + px] = (hit * 255 / 16).round();
    }
  }
  return out;
}

// ---------------------------------------------------------------- PNG

final _crcTable = List<int>.generate(256, (n) {
  var c = n;
  for (var k = 0; k < 8; k++) {
    c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1;
  }
  return c;
});

int _crc(List<int> data) {
  var c = 0xFFFFFFFF;
  for (final b in data) {
    c = _crcTable[(c ^ b) & 0xFF] ^ (c >> 8);
  }
  return c ^ 0xFFFFFFFF;
}

List<int> _u32(int v) => [(v >> 24) & 255, (v >> 16) & 255, (v >> 8) & 255, v & 255];

List<int> _chunk(String type, List<int> data) {
  final td = [...type.codeUnits, ...data];
  return [..._u32(data.length), ...td, ..._u32(_crc(td))];
}

Uint8List _png(Uint8List alpha, int size, int gray) {
  final raw = BytesBuilder();
  for (var y = 0; y < size; y++) {
    raw.addByte(0);
    for (var x = 0; x < size; x++) {
      raw.add([gray, gray, gray, alpha[y * size + x]]);
    }
  }
  return Uint8List.fromList([
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    ..._chunk('IHDR', [..._u32(size), ..._u32(size), 8, 6, 0, 0, 0]),
    ..._chunk('IDAT', ZLibCodec(level: 9).encode(raw.takeBytes())),
    ..._chunk('IEND', const []),
  ]);
}

// ---------------------------------------------------------------- ICO

List<int> _le32(int v) => [v & 255, (v >> 8) & 255, (v >> 16) & 255, (v >> 24) & 255];
List<int> _le16(int v) => [v & 255, (v >> 8) & 255];

List<int> _dib(Uint8List alpha, int size, int gray) {
  final maskRow = ((size + 31) ~/ 32) * 4;
  return [
    ..._le32(40), ..._le32(size), ..._le32(size * 2), ..._le16(1), ..._le16(32),
    ..._le32(0), ..._le32(0), ..._le32(0), ..._le32(0), ..._le32(0), ..._le32(0),
    for (var y = size - 1; y >= 0; y--)
      for (var x = 0; x < size; x++) ...[gray, gray, gray, alpha[y * size + x]],
    ...List<int>.filled(maskRow * size, 0),
  ];
}

Uint8List _ico(Shape s, int gray) {
  const sizes = [16, 32];
  final images = [for (final z in sizes) _dib(_alpha(s, z), z, gray)];
  final out = <int>[..._le16(0), ..._le16(1), ..._le16(sizes.length)];
  var offset = 6 + 16 * sizes.length;
  for (var i = 0; i < sizes.length; i++) {
    out.addAll([sizes[i], sizes[i], 0, 0, ..._le16(1), ..._le16(32),
      ..._le32(images[i].length), ..._le32(offset)]);
    offset += images[i].length;
  }
  for (final img in images) {
    out.addAll(img);
  }
  return Uint8List.fromList(out);
}

void main() {
  final dir = Directory('assets/tray')..createSync(recursive: true);
  void write(String name, List<int> bytes) =>
      File('${dir.path}/$name').writeAsBytesSync(bytes);

  write('tray.png', _png(_alpha(_clipboard, 18), 18, 0));
  const states = {'': _clipboard, '_paused': _paused, '_error': _error};
  for (final e in states.entries) {
    final base = e.key.isEmpty ? 'tray@2x' : 'tray${e.key}';
    write('$base.png', _png(_alpha(e.value, 36), 36, 0));
    write('tray${e.key}_light.png', _png(_alpha(e.value, 36), 36, 255));
    write('tray${e.key}.ico', _ico(e.value, 255));
  }
  stdout.writeln('tray icons written to ${dir.path}');
}
