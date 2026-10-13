import 'dart:convert';
import 'dart:isolate';

import 'package:buffer_core/src/telemetry/redaction.dart';
import 'package:test/test.dart';

String msg(String m, [String type = 'StateError']) => redactMessage(type, m);

void main() {
  group('messages: paths', () {
    test('unix absolute paths → <path> (user file names never kept)', () {
      expect(msg('failed to open /Users/john/Documents/secret plan.pdf now'),
          'failed to open <path> now');
      expect(msg('failed to open /Users/John Doe/Documents/secret plan.txt'),
          'failed to open <path>');
      expect(msg('see ~/notes/todo.md'), 'see <path>');
      expect(msg('at /var/mobile/Containers/Data/x'), 'at <path>');
    });

    test('windows and UNC paths', () {
      expect(msg(r'cannot read C:\Users\me\Desktop\taxes 2024.xlsx'), 'cannot read <path>');
      expect(msg(r'cannot read \\server\share\x\y.docx'), 'cannot read <path>');
    });

    test('file:// URIs → basename of source files, <path> otherwise', () {
      expect(msg('loaded file:///Users/me/proj/lib/main.dart:12:3 ok'),
          'loaded main.dart:12:3 ok');
      expect(msg('open file:///Users/me/Secret%20Stuff/diary.txt'), 'open <path>');
      expect(msg('lib /data/app/x/lib/arm64/libapp.so'), 'lib libapp.so');
    });

    test('relative paths with directories; "I/O" stays', () {
      expect(msg('I/O error, read/write failed, a/b/c here, dir/x.txt'),
          'I/O error, read/write failed, <path>, <path>');
    });

    test('bare document file names', () {
      expect(msg('cannot share Passwords.KDBX or IMG_0001.heic'),
          'cannot share <file> or <file>');
      expect(msg('Null check in SyncEngine.start'), 'Null check in SyncEngine.start');
    });
  });

  group('messages: identifiers and secrets', () {
    test('URLs incl. buffer:// links', () {
      expect(msg('GET https://example.com/a?b=c failed'), 'GET <url> failed');
      expect(msg('link buffer://10.0.0.1:8443/family#fp=abcdef0123456789'), 'link <url>');
      expect(msg('img data:image/png;base64,iVBORw0KGgo='), 'img <url>');
    });

    test('e-mail addresses', () {
      expect(msg('mail me at john.doe+x@example.co.uk please'), 'mail me at <email> please');
    });

    test('quoted strings (all quote styles); apostrophes are not quotes', () {
      expect(msg("can't parse 'hello world' or \"secret\" or “smart” «x» ‘y’"),
          "can't parse <str> or <str> or <str> <str> <str>");
    });

    test('TypeError keeps runtime type names in quotes only', () {
      expect(msg("type 'String' is not a subtype of type 'int' in type cast", '_TypeError'),
          "type 'String' is not a subtype of type 'int' in type cast");
      expect(
          msg("type 'List<dynamic>' is not a subtype of type 'Map<String, Object?>?'",
              '_TypeError'),
          "type 'List<dynamic>' is not a subtype of type 'Map<String, Object?>?'");
      expect(msg("type 'hello world' is wrong", '_TypeError'), 'type <str> is wrong');
      expect(msg("value 'String'"), 'value <str>');
    });

    test('JWT, hex and base64 tokens', () {
      expect(msg('token eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0In0.abc_DEF-123 end'),
          'token <token> end');
      expect(msg('hex 0123456789abcdef0123456789abcdef and b64 QUJDREVGR0hJSktMTU5PUFFSU1RVVldY== end'),
          'hex <token> and b64 <token> end');
      expect(msg('veryLongIdentifierNameWithoutDigitsAnywhere is fine'),
          'veryLongIdentifierNameWithoutDigitsAnywhere is fine');
      expect(msg('ERROR_REASON_RATE_LIMITED: too many'), 'ERROR_REASON_RATE_LIMITED: too many');
    });

    test('UUIDs', () {
      expect(msg('clip 0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b gone'), 'clip <id> gone');
    });

    test('IPv4 (with port) / IPv6 addresses', () {
      expect(msg('connect 192.168.1.20:8443 and fe80::1 and 2001:db8:0:0:0:0:2:1 failed'),
          'connect <ip> and <ip> and <ip> failed');
      expect(msg('version 10.0.22631 ok'), 'version 10.0.22631 ok');
    });

    test('long digit runs', () {
      expect(msg('card 4111111111111111 phone 5551234567 count 42'),
          'card <n> phone <n> count 42');
    });

    test('control characters and whitespace', () {
      expect(msg('a\u0000b\tc  d'), 'a b c d');
    });
  });

  group('messages: dropped types and truncation', () {
    test('types that embed their input lose the message', () {
      for (final t in [
        'FormatException',
        'ArgumentError',
        'JsonUnsupportedObjectError',
        'PathNotFoundException',
        'FileSystemException',
        'PathAccessException',
        'HttpException',
        'java.lang.NumberFormatException',
      ]) {
        expect(msg('Unexpected character secret text', t), '', reason: t);
      }
      expect(redactErrorMessage(const FormatException('secret clip text', 'x', 1)), '');
      expect(redactErrorMessage(ArgumentError.value('secret', 'name')), '');
    });

    test('the text of such an error inside another one is dropped too', () {
      // The isolate error listener sees only the error's text
      // (RemoteError), wrappers quote their cause.
      final remote = RemoteError(
          const FormatException('Unexpected character', 'secret clip text', 3)
              .toString(),
          '');
      expect(redactErrorMessage(remote), '');
      expect(msg('FileIoException(FileSystemException: Cannot open, x)',
              'FileIoException'),
          '');
      expect(msg('wrapped: dart.core.FormatException: clip text', 'RemoteError'),
          '');
      // Ordinary "Label: value" text is kept.
      expect(msg('Bad state: no session, phase: login'),
          'Bad state: no session, phase: login');
    });

    test('type prefix is stripped, the rest scrubbed', () {
      expect(msg('Exception: boom at /tmp/x', '_Exception'), 'boom at <path>');
      expect(redactErrorMessage(StateError('no session for user@example.com')),
          'Bad state: no session for <email>');
    });

    test('truncated to 256 chars', () {
      final m = msg('x ' * 400);
      expect(m.length, lessThanOrEqualTo(maxRedactedMessageLength));
      expect(m, endsWith('…'));
      // Never splits a surrogate pair.
      final e = msg('😀' * 300);
      expect(e.length, lessThanOrEqualTo(maxRedactedMessageLength));
      expect(() => utf8.encode(e), returnsNormally);
      expect(e.runes.every((r) => r == 0x1F600 || r == 0x2026), isTrue);
    });

    test('type names', () {
      expect(errorTypeName(StateError('x')), 'StateError');
      expect(errorTypeName(<String>[]), startsWith('List<String>'));
      expect(sanitizeTypeName('a\nb"c'), 'a_b_c');
      expect(sanitizeTypeName('X' * 200).length, 128);
    });
  });

  group('stack traces', () {
    const st = '''#0      SyncEngine.push (package:buffer_core/src/sync/sync_engine.dart:1148:7)
#1      main.<anonymous closure> (file:///Users/john/dev/buffer/client/app/lib/main.dart:42:13)
<asynchronous suspension>
#2      _RootZone.runUnary (dart:async/zone.dart:1658:54)
#3      foo (file:///C:/Users/john/app/lib/x.dart:3:1)''';

    test('frames kept, absolute paths reduced to the file name', () {
      final r = redactStackTrace(st);
      expect(r, contains('package:buffer_core/src/sync/sync_engine.dart:1148:7'));
      expect(r, contains('(main.dart:42:13)'));
      expect(r, contains('dart:async/zone.dart:1658:54'));
      expect(r, contains('foo (x.dart:3:1)'));
      expect(r, contains('<asynchronous suspension>'));
      expect(r, isNot(contains('john')));
    });

    test('secrets in traces are scrubbed', () {
      final r = redactStackTrace(
          '#0 f (package:a/b.dart:1:2)\nuser@example.com https://h/x 0190a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b "clip"');
      expect(r, '#0 f (package:a/b.dart:1:2)\n<email> <url> <id> <str>');
    });

    test('truncated to 16 KiB at a line boundary', () {
      final big = List.generate(2000, (i) => '#$i      f$i (package:a/b.dart:$i:1)').join('\n');
      final r = redactStackTrace(big);
      expect(utf8.encode(r).length, lessThanOrEqualTo(maxStackTraceBytes));
      final lines = r.split('\n');
      expect(lines.last, '…truncated');
      expect(lines[lines.length - 2], matches(RegExp(r'^#\d+ +f\d+ \(package:a/b\.dart:\d+:1\)$')));
      expect(utf8.encode(truncateStackTrace('x' * 40000)).length,
          lessThanOrEqualTo(maxStackTraceBytes));
    });

    test('native Java trace: messages scrubbed, dropped types emptied', () {
      const java = '''java.lang.IllegalStateException: Bad value 'secret' for user@x.com
\tat com.example.buffer.MainActivity.onCreate(MainActivity.kt:42)
Caused by: java.io.FileNotFoundException: /sdcard/Download/secret.pdf (No such file)
\t... 5 more''';
      expect(redactNativeTrace(java), '''java.lang.IllegalStateException: Bad value <str> for <email>
\tat com.example.buffer.MainActivity.onCreate(MainActivity.kt:42)
Caused by: java.io.FileNotFoundException: <dropped>
\t... 5 more''');
    });

    test('tombstone: paths → library names, abort message scrubbed', () {
      const tomb = '''Abort message: 'Check failed: secret value 12345678'
      #00 pc 000000000004e2b8  /apex/com.android.runtime/lib64/bionic/libc.so (abort+164) (BuildId: 0123456789abcdef0123456789abcdef01234567)
      #01 pc 0000000000abc123  /data/app/~~Xyz==/com.example.buffer-AbC==/lib/arm64/libapp.so''';
      final r = redactNativeTrace(tomb);
      expect(r, contains('Abort message: <str>'));
      expect(r, contains('libc.so (abort+164) (BuildId: <token>)'));
      expect(r, contains('pc 0000000000abc123  libapp.so'));
      expect(r, isNot(contains('/data/app')));
    });

    test('MetricKit JSON: structure and build ids kept, texts scrubbed', () {
      final r = redactNativeTrace(jsonEncode({
        'callStackTree': {
          'callStacks': [
            {
              'callStackRootFrames': [
                {
                  'binaryUUID': '0190A1B2-C3D4-7E5F-8A9B-0C1D2E3F4A5B',
                  'offsetIntoBinaryTextSegment': 123,
                  'binaryName': 'Runner',
                  'address': 4342,
                }
              ]
            }
          ]
        },
        'diagnosticMetaData': {
          'terminationReason': 'file /var/mobile/x.txt by a@b.cc',
          'signal': 11,
        },
      }));
      final j = jsonDecode(r) as Map<String, Object?>;
      final frame = ((((j['callStackTree'] as Map)['callStacks'] as List).first
              as Map)['callStackRootFrames'] as List)
          .first as Map;
      expect(frame['binaryUUID'], '0190A1B2-C3D4-7E5F-8A9B-0C1D2E3F4A5B');
      expect(frame['binaryName'], 'Runner');
      expect(frame['address'], 4342);
      expect((j['diagnosticMetaData'] as Map)['terminationReason'], 'file <path> by <email>');
    });
  });

  group('fingerprint', () {
    const a = '''#0      SyncEngine.push (package:buffer_core/src/sync/sync_engine.dart:1148:7)
#1      BufferClient.push (package:buffer_core/src/client/buffer_client.dart:500:3)
<asynchronous suspension>''';
    const b = '''#0      SyncEngine.push (package:buffer_core/src/sync/sync_engine.dart:1160:9)
#1      BufferClient.push (package:buffer_core/src/client/buffer_client.dart:512:3)''';

    test('stable across line/column changes, 16 hex chars', () {
      final fa = errorFingerprint('dartException', 'StateError', a);
      expect(fa, matches(RegExp(r'^[0-9a-f]{16}$')));
      expect(errorFingerprint('dartException', 'StateError', b), fa);
    });

    test('differs by kind, type and frames', () {
      final fa = errorFingerprint('dartException', 'StateError', a);
      expect(errorFingerprint('flutterError', 'StateError', a), isNot(fa));
      expect(errorFingerprint('dartException', 'RangeError', a), isNot(fa));
      expect(
          errorFingerprint('dartException', 'StateError',
              '#0 other (package:x/y.dart:1:1)'),
          isNot(fa));
    });

    test('only the top 5 frames count', () {
      final base = List.generate(5, (i) => '#$i f$i (package:a/b.dart:$i:1)');
      final x = [...base, '#5 g (package:a/c.dart:1:1)'].join('\n');
      final y = [...base, '#5 h (package:a/d.dart:9:9)'].join('\n');
      expect(errorFingerprint('k', 'T', x), errorFingerprint('k', 'T', y));
    });

    test('native frames: addresses and offsets ignored', () {
      expect(
          normalizedFrames('#00 pc 000000000004e2b8  libc.so (abort+164)\n'
              '\tat com.x.A.b(A.kt:42)'),
          ['pc libc.so (abort)', 'com.x.A.b A.kt']);
    });

    test('no frames: the redacted message tells errors apart', () {
      expect(errorFingerprint('k', 'T', '', message: 'a'),
          isNot(errorFingerprint('k', 'T', '', message: 'b')));
    });
  });
}
