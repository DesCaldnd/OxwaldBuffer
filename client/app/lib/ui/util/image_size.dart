import 'dart:typed_data';

/// Pixel size of a PNG / JPEG / GIF / WebP from its header, or null.
(int, int)? imageSizeOf(Uint8List b) {
  int u16be(int o) => (b[o] << 8) | b[o + 1];
  int u32be(int o) => (b[o] << 24) | (b[o + 1] << 16) | (b[o + 2] << 8) | b[o + 3];
  int u16le(int o) => b[o] | (b[o + 1] << 8);
  if (b.length >= 24 && b[0] == 0x89 && b[1] == 0x50 && b[2] == 0x4E) {
    return (u32be(16), u32be(20));
  }
  if (b.length >= 10 && b[0] == 0x47 && b[1] == 0x49 && b[2] == 0x46) {
    return (u16le(6), u16le(8));
  }
  if (b.length >= 30 && b[0] == 0x52 && b[8] == 0x57 && b[12] == 0x56) {
    // RIFF....WEBPVP8?
    if (b[15] == 0x58) {
      final w = 1 + (b[24] | (b[25] << 8) | (b[26] << 16));
      final h = 1 + (b[27] | (b[28] << 8) | (b[29] << 16));
      return (w, h);
    }
    if (b[15] == 0x20) return (u16le(26) & 0x3fff, u16le(28) & 0x3fff);
    if (b[15] == 0x4C) {
      final v = b[21] | (b[22] << 8) | (b[23] << 16) | (b[24] << 24);
      return ((v & 0x3fff) + 1, ((v >> 14) & 0x3fff) + 1);
    }
  }
  if (b.length >= 4 && b[0] == 0xFF && b[1] == 0xD8) {
    var o = 2;
    while (o + 9 < b.length) {
      if (b[o] != 0xFF) return null;
      final m = b[o + 1];
      final len = u16be(o + 2);
      if (m >= 0xC0 && m <= 0xCF && m != 0xC4 && m != 0xC8 && m != 0xCC) {
        return (u16be(o + 7), u16be(o + 5));
      }
      o += 2 + len;
    }
  }
  return null;
}

/// `PNG` from `image/png`.
String imageFormatLabel(String mime) {
  final i = mime.indexOf('/');
  final s = i < 0 ? mime : mime.substring(i + 1);
  return s.split(';').first.toUpperCase();
}
