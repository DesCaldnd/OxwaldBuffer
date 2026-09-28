import 'package:buffer_app/text/text_actions.dart';
import 'package:buffer_app/ui/widgets/text_action_chips.dart';
import 'package:flutter_test/flutter_test.dart';

List<String> _of(String text, TextActionKind kind) => [
      for (final a in detectTextActions(text))
        if (a.kind == kind) a.value
    ];

List<String> urls(String t) => _of(t, TextActionKind.url);
List<String> phones(String t) => _of(t, TextActionKind.phone);
List<String> codes(String t) => _of(t, TextActionKind.code);

void main() {
  group('links', () {
    final positive = {
      'https://github.com/acme/buffer/pull/42/files':
          'https://github.com/acme/buffer/pull/42/files',
      'see http://example.com.': 'http://example.com',
      'HTTPS://EXAMPLE.COM/A': 'HTTPS://EXAMPLE.COM/A',
      'go to www.example.org/path?q=1&x=2, ok':
          'https://www.example.org/path?q=1&x=2',
      '(https://en.wikipedia.org/wiki/Foo_(bar))':
          'https://en.wikipedia.org/wiki/Foo_(bar)',
      '(см. https://ya.ru)': 'https://ya.ru',
      'https://пример.рф/путь': 'https://пример.рф/путь',
      'http://192.168.1.20:8080/admin': 'http://192.168.1.20:8080/admin',
      'http://localhost:3000/': 'http://localhost:3000/',
      '«https://ya.ru/search»': 'https://ya.ru/search',
      'https://example.com/a#frag!': 'https://example.com/a#frag',
    };
    positive.forEach((text, url) {
      test('finds $url in «$text»', () => expect(urls(text), [url]));
    });

    final negative = [
      'plain text without links',
      'www.',
      'http://',
      'https://nodot',
      'ftp://example.com/file',
      'mailto:someone@example.com',
      'javascript:alert(1)',
      'foo.www.example.com',
      'xhttps://example.com',
      'user@www.example.com',
      'file.txt and version 1.2.3',
      'https://1.2.3',
    ];
    for (final text in negative) {
      test('no link in «$text»', () => expect(urls(text), isEmpty));
    }

    test('several links, deduplicated and limited', () {
      expect(
          urls('https://a.io https://b.io https://a.io https://c.io '
              'https://d.io'),
          ['https://a.io', 'https://b.io', 'https://c.io']);
    });

    test('range covers the link without trailing punctuation', () {
      final a = detectTextActions('Link: https://ya.ru.').single;
      expect((a.start, a.end), (6, 19));
    });
  });

  group('phones', () {
    final positive = {
      '+7 916 123-45-67': '+79161234567',
      '+7 (916) 123-45-67': '+79161234567',
      '+79161234567': '+79161234567',
      '8 (916) 123-45-67': '89161234567',
      '8-800-555-35-35': '88005553535',
      '8 800 555 35 35': '88005553535',
      '89161234567': '89161234567',
      '+1 (555) 123-4567': '+15551234567',
      '+44 20 7946 0958': '+442079460958',
      '+49 30 12345678': '+493012345678',
      '+375 29 123-45-67': '+375291234567',
      'Звоните: +7 916 123-45-67.': '+79161234567',
      'call +44 20 7946 0958, thanks': '+442079460958',
      'тел. 8 (495) 123-45-67 (офис)': '84951234567',
    };
    positive.forEach((text, phone) {
      test('finds $phone in «$text»', () => expect(phones(text), [phone]));
    });

    final negative = [
      // dates / times
      '2026-09-28', '28.09.2026', '28/09/2026 14:30', '2026-09-28T14:30:00Z',
      // prices
      r'$1,299.99', '1 299 000 ₽', '8 900 руб.', '12 345,67 €', '+15%',
      // card-like numbers
      '4111 1111 1111 1111', '4111-1111-1111-1111', '4111111111111111',
      '5500 0000 0000 0004',
      // IPs and versions
      '192.168.1.1', '8.8.8.8', '10.0.0.254:8080', 'v8.12.345.67',
      // too short / too long / other shapes
      '+7 916', '+12345', '+1234567890123456789', '123-45-67',
      '(916) 123-45-67 without prefix', '8 916 123', '81234567890',
      // part of longer tokens
      'order #89161234567', 'id=89161234567', 'ab89161234567',
      '189161234567', '89161234567890', '1 8 916 123-45-67',
      'x+79161234567', '+7 916 123-45-67-89',
      // math
      '2+2=4', '1 + 79161234567',
    ];
    for (final text in negative) {
      test('no phone in «$text»', () => expect(phones(text), isEmpty));
    }

    test('two different numbers', () {
      expect(phones('Иван +7 916 123-45-67, офис 8 (495) 765-43-21'),
          ['+79161234567', '84957654321']);
    });

    test('same number twice is reported once', () {
      expect(phones('+79161234567 / +7 916 123-45-67'), ['+79161234567']);
    });

    test('tel: URI', () {
      final a = detectTextActions('8 (916) 123-45-67').single;
      expect(a.telUri.toString(), 'tel:89161234567');
    });

    test('numbers inside links are not phones', () {
      expect(phones('https://example.com/+79161234567'), isEmpty);
      expect(phones('https://example.com/call/89161234567'), isEmpty);
    });
  });

  group('codes', () {
    final positive = {
      '482913': '482913',
      ' 4829 ': '4829',
      '48291375': '48291375',
      '482 913': '482913',
      '482-913': '482913',
      'Код: 4829': '4829',
      'Код подтверждения: 482 913': '482913',
      'Ваш код для входа 5521. Никому не сообщайте его.': '5521',
      'Никому не говорите код 123456! Его спрашивают только мошенники.':
          '123456',
      'Код подтверждения 7310 для оплаты 1 299 ₽ в магазине': '7310',
      'Your verification code is 830 215': '830215',
      'G-482913 is your Google verification code.': '482913',
      '482913 is your OTP. Valid for 10 minutes.': '482913',
      'Use 7731 as your one-time passcode': '7731',
      'Your Telegram code: 51922': '51922',
      'Одноразовый пароль: 88341276': '88341276',
      'PIN: 0000': '0000',
      'Сбербанк Онлайн. Код 29361. Никому его не сообщайте.': '29361',
    };
    positive.forEach((text, code) {
      test('finds $code in «$text»', () => expect(codes(text), [code]));
    });

    final negative = [
      // too short / too long
      '123', '123456789', 'Код 12',
      // dates, times, years
      'Код в 28.09.2026', 'code 14:30', 'Встреча 2026-09-28',
      'Код от 2026 года', 'released in 2026',
      // prices
      'Код товара: цена 1299 ₽', r'code price $4999', 'code 1299 руб.',
      'Код 1500р.', 'code: 25%',
      // cards, IPs, phones
      'code 4111 1111 1111 1111', 'code 192.168.1.1',
      'Код +7 916 123-45-67', 'code 3.14159',
      // ordinary text with numbers but no keyword
      'Список покупок: 1000 грамм муки',
      'Встреча в 1830 в переговорке',
      'Квартира 1234, подъезд 5, этаж 9',
      'Order 482913 shipped',
      // keyword far away
      'Код ${'слово ' * 10}4829',
      // attached to letters / symbols
      'code ab1234', 'code 1234px', 'code #1234', 'code №1234',
      'code v1234', 'code A-1234',
      // not a code shape
      'code 12 34 56', 'code 1-2-3-4',
    ];
    for (final text in negative) {
      test('no code in «$text»', () => expect(codes(text), isEmpty));
    }

    // Generic English words next to ordinary numbers are not OTP codes.
    final englishNegative = [
      'The code has 3000 lines',
      'This code was written in 2024 by me',
      'Zip code 90210',
      'Area code: 4155',
      'Error code 4040 again',
      'Promo code 2025 gives 10% off',
      'Status code 5003',
      'Please verify 4500 items',
      'Verify the invoice total 1299 today',
      'Pin the tab at 1500',
      'Don\'t forget to pin 2 posts, then 4471 comments',
      'We need to review the code before 1800',
      'codes of conduct, rule 1234',
      'code review 2024-10-01',
      'verification of 2345 records took long',
    ];
    for (final text in englishNegative) {
      test('no code in «$text»', () => expect(codes(text), isEmpty));
    }

    test('generic English keywords still work directly before a code', () {
      expect(codes('Your code is 482913'), ['482913']);
      expect(codes('Login code: 5521'), ['5521']);
      expect(codes('PIN is 7788'), ['7788']);
      expect(codes('Security code 3104, valid 5 minutes'), ['3104']);
      expect(codes('Enter 7731 — your sign-in code'), ['7731']);
    });

    test('scanning is linear in the text length', () {
      // Many code-shaped numbers: the old scanner copied the text prefix
      // and suffix for every candidate (quadratic).
      const unit = 'x 1234 x 5678 y code 4321 ';
      const parts = 32;
      final big = unit * (textActionsScanLimit ~/ unit.length);
      final small = unit * (big.length ~/ unit.length ~/ parts);
      int time(String t, int times) {
        final sw = Stopwatch()..start();
        for (var i = 0; i < times; i++) {
          detectTextActions(t);
        }
        return sw.elapsedMicroseconds;
      }

      time(big, 1); // warm up
      // The same number of characters scanned: 32 small texts vs 1 big.
      final tSmall = time(small, parts);
      final tBig = time(big, 1);
      // Linear: tBig ≈ tSmall (old quadratic scanner: ≈ 8× tSmall).
      expect(tBig, lessThan(4 * tSmall + 5000),
          reason: 'small ×$parts: $tSmall µs, big: $tBig µs');
    });

    test('nearest candidate to the keyword wins', () {
      expect(codes('Заказ 5512 оформлен. Код подтверждения: 7781'), ['7781']);
    });

    test('only one code is reported', () {
      expect(codes('code 1111 or code 2222'), hasLength(1));
    });

    test('code inside a link or a phone is not a code', () {
      expect(codes('code https://example.com/123456'), isEmpty);
      expect(codes('Код 8 800 555 35 35'), isEmpty);
    });
  });

  group('combined', () {
    test('link, phone and code in one message', () {
      final a = detectTextActions(
          'Код 4829. Вопросы: +7 916 123-45-67, https://bank.ru/help');
      expect([for (final x in a) (x.kind, x.value)], [
        (TextActionKind.url, 'https://bank.ru/help'),
        (TextActionKind.phone, '+79161234567'),
        (TextActionKind.code, '4829'),
      ]);
    });

    test('empty and whitespace', () {
      expect(detectTextActions(''), isEmpty);
      expect(detectTextActions('  \n\t'), isEmpty);
    });

    test('huge text is scanned only up to the limit', () {
      final text = '${'a ' * textActionsScanLimit}https://late.example.com';
      expect(detectTextActions(text), isEmpty);
    });

    test('value equality', () {
      const a = TextAction(TextActionKind.code, '1234', 0, 4);
      expect(a, const TextAction(TextActionKind.code, '1234', 0, 4));
      expect(a.hashCode,
          const TextAction(TextActionKind.code, '1234', 0, 4).hashCode);
      expect(a.telUri, isNull);
      expect(a.toString(), contains('code'));
    });
  });

  group('malformed percent-encoded hosts', () {
    test('never throw; not links', () {
      expect(detectTextActions('https://%ff.com'), isEmpty);
      expect(detectTextActions('https://a%C3.com x'), isEmpty);
      expect(
          detectTextActions('see https://%ff.com and https://ok.io')
              .map((a) => a.value),
          ['https://ok.io']);
    });

    test('cached detection does not keep the previous clip\'s actions', () {
      expect(cachedTextActions('https://prev.io').single.value,
          'https://prev.io');
      expect(cachedTextActions('https://%ff.com'), isEmpty);
    });
  });
}
