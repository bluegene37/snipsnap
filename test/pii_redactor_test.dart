import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/services/ocr/ocr_engine.dart';
import 'package:snipsnap/services/ocr/pii_redactor.dart';

OcrResult _singleLineResult(
  String text, {
  Rect bounds = const Rect.fromLTWH(10, 20, 400, 24),
  List<OcrWord> words = const [],
  Size imageSize = const Size(800, 600),
}) {
  return OcrResult(
    imageSize: imageSize,
    lines: [
      OcrLine(text: text, boundsPx: bounds, confidence: 0.99, words: words),
    ],
  );
}

void main() {
  group('PiiCategory metadata', () {
    test('labels and priorities match spec', () {
      expect(PiiCategory.email.label, 'Emails');
      expect(PiiCategory.secretKey.label, 'API Keys & Secrets');
      expect(PiiCategory.creditCard.label, 'Credit Cards');
      expect(PiiCategory.phone.label, 'Phone Numbers');
      expect(PiiCategory.ipAddress.label, 'IP Addresses');
      expect(PiiCategory.urlSecret.label, 'Credential URLs');
      expect(PiiCategory.custom.label, 'Custom Match');

      expect(PiiCategory.secretKey.priority, 7);
      expect(PiiCategory.creditCard.priority, 6);
      expect(PiiCategory.urlSecret.priority, 5);
      expect(PiiCategory.email.priority, 4);
      expect(PiiCategory.ipAddress.priority, 3);
      expect(PiiCategory.phone.priority, 2);
      expect(PiiCategory.custom.priority, 1);
    });
  });

  group('Luhn and masking helpers', () {
    test('isValidLuhn validates card numbers and rejects invalid ones', () {
      expect(PiiRedactor.isValidLuhn('4532 0151 1283 0366'), isTrue);
      expect(PiiRedactor.isValidLuhn('4532-0151-1283-0366'), isTrue);
      expect(PiiRedactor.isValidLuhn('4532015112830367'), isFalse);
      // All identical digits pass naive mod-10 for 10 zeros, must be rejected.
      expect(PiiRedactor.isValidLuhn('0000 0000 0000 0000'), isFalse);
      expect(PiiRedactor.isValidLuhn('123456789012'), isFalse); // too short
    });

    test('maskPreview hides sensitive middle characters', () {
      expect(
        PiiRedactor.maskPreview('alice@example.com', PiiCategory.email),
        'al***@example.com',
      );
      expect(
        PiiRedactor.maskPreview(
          'ghp_1234567890abcdef1234',
          PiiCategory.secretKey,
        ),
        'ghp_***1234',
      );
      expect(
        PiiRedactor.maskPreview('4532 0151 1283 0366', PiiCategory.creditCard),
        '4532 *** 0366',
      );
      expect(PiiRedactor.maskPreview('abcd', PiiCategory.custom), '***');
    });
  });

  group('Category detection', () {
    test('detects emails', () {
      final result = PiiRedactor.scan(
        _singleLineResult('Contact alice@example.com or bob.s@sub.example.org'),
      );
      final emails = result.groupedByCategory[PiiCategory.email] ?? [];
      expect(emails.map((m) => m.rawText), [
        'alice@example.com',
        'bob.s@sub.example.org',
      ]);
    });

    test(
      'detects AWS, GitHub, Stripe, Slack, OpenAI, Google, and JWT secrets',
      () {
        const samples = [
          'AKIAIOSFODNN7EXAMPLE',
          'ghp_exampleToken1234567890abcdef',
          'github_pat_exampleToken1234567890abcdef',
          'sk_test_exampleKey1234567890ab',
          'xoxb-1234567890-1234567890-exampleToken',
          'sk-exampleOpenAiKey1234567890abcd',
          'AIzaSyExampleFakeGoogleApiKey123456789',
          'eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiJleGFtcGxlIn0.dGVzdF9zaWduYXR1cmVfMTIzNA',
        ];
        for (final sample in samples) {
          final scan = PiiRedactor.scan(_singleLineResult('val: $sample'));
          expect(
            scan.matches.any(
              (m) => m.category == PiiCategory.secretKey && m.rawText == sample,
            ),
            isTrue,
            reason: 'Expected secretKey match for $sample',
          );
        }
      },
    );

    test(
      'labeled key-value and Bearer secrets redact only the secret value span',
      () {
        final result = PiiRedactor.scan(
          const OcrResult(
            imageSize: Size(800, 600),
            lines: [
              OcrLine(
                text: 'password=examplePass1234',
                boundsPx: Rect.fromLTWH(0, 0, 240, 20),
                confidence: 1.0,
              ),
              OcrLine(
                text: 'Authorization: Bearer exampleBearerToken12345',
                boundsPx: Rect.fromLTWH(0, 30, 450, 20),
                confidence: 1.0,
              ),
            ],
          ),
          paddingPx: 0,
        );

        final secrets = result.groupedByCategory[PiiCategory.secretKey] ?? [];
        expect(secrets.length, 2);
        expect(secrets[0].rawText, 'examplePass1234');
        // 'password=' is 9 chars out of 24 -> left edge starts after label
        expect(secrets[0].boundsPx.left, closeTo(90.0, 0.5));
        expect(secrets[1].rawText, 'exampleBearerToken12345');
        // 'Authorization: Bearer ' is 22 chars out of 45 -> starts at 220
        expect(secrets[1].boundsPx.left, closeTo(220.0, 0.5));
      },
    );

    test(
      'labeled secret redacts right-hand value even when value matches key name',
      () {
        final result = PiiRedactor.scan(
          const OcrResult(
            imageSize: Size(800, 600),
            lines: [
              OcrLine(
                text: 'password=password',
                boundsPx: Rect.fromLTWH(0, 0, 170, 20),
                confidence: 1.0,
              ),
            ],
          ),
          paddingPx: 0,
        );

        final secrets = result.groupedByCategory[PiiCategory.secretKey] ?? [];
        expect(secrets.length, 1);
        expect(secrets.single.rawText, 'password');
        // 'password=' is 9 chars out of 17 -> left starts at 90, right at 170
        expect(secrets.single.boundsPx.left, closeTo(90.0, 0.5));
        expect(secrets.single.boundsPx.right, closeTo(170.0, 0.5));
      },
    );

    test('detects Luhn-valid credit cards and rejects invalid ones', () {
      final scan = PiiRedactor.scan(
        _singleLineResult(
          'Card1: 4532 0151 1283 0366 Card2: 4532 0151 1283 0367',
        ),
      );
      final cards = scan.groupedByCategory[PiiCategory.creditCard] ?? [];
      expect(cards.map((m) => m.rawText), ['4532 0151 1283 0366']);
    });

    test(
      'detects phone numbers while rejecting ISO dates, versions, and IPs',
      () {
        final scan = PiiRedactor.scan(
          _singleLineResult(
            'Call +1 555-234-5678 or (555) 234-5678, not 2026-12-26, 2026.100.1234, or 10.100.100.100',
          ),
        );
        final phones = scan.groupedByCategory[PiiCategory.phone] ?? [];
        expect(phones.map((m) => m.rawText), [
          '+1 555-234-5678',
          '(555) 234-5678',
        ]);
      },
    );

    test(
      'detects IPv4 and IPv6 while rejecting invalid octets and v-prefixed versions',
      () {
        final scan = PiiRedactor.scan(
          _singleLineResult(
            'host 192.0.2.42 v1.2.3.4 bad 999.0.0.1 v6 2001:0db8:85a3:0000:0000:8a2e:0370:7334',
          ),
        );
        final ips = scan.groupedByCategory[PiiCategory.ipAddress] ?? [];
        expect(ips.map((m) => m.rawText), [
          '192.0.2.42',
          '2001:0db8:85a3:0000:0000:8a2e:0370:7334',
        ]);
      },
    );

    test(
      'detects URLs with embedded credentials or sensitive query params only',
      () {
        final scan = PiiRedactor.scan(
          _singleLineResult(
            'https://example.com/docs https://demo:secret@example.com/db https://example.com/cb?token=exampleSecret123',
          ),
        );
        final urls = scan.groupedByCategory[PiiCategory.urlSecret] ?? [];
        expect(urls.map((m) => m.rawText), [
          'https://demo:secret@example.com/db',
          'https://example.com/cb?token=exampleSecret123',
        ]);
      },
    );

    test(
      'handles custom literal and regex patterns plus invalid regex error',
      () {
        final literalScan = PiiRedactor.scan(
          _singleLineResult('Project CodeName is SECRET_PROJECT'),
          customPattern: 'secret_project',
          customIsRegex: false,
        );
        expect(literalScan.customPatternError, isNull);
        expect(
          literalScan.groupedByCategory[PiiCategory.custom]?.map(
            (m) => m.rawText,
          ),
          ['SECRET_PROJECT'],
        );

        final regexScan = PiiRedactor.scan(
          _singleLineResult('Ticket INV-1042 and INV-9999'),
          customPattern: r'INV-\d{4}',
          customIsRegex: true,
        );
        expect(regexScan.customPatternError, isNull);
        expect(
          regexScan.groupedByCategory[PiiCategory.custom]?.map(
            (m) => m.rawText,
          ),
          ['INV-1042', 'INV-9999'],
        );

        final badRegexScan = PiiRedactor.scan(
          _singleLineResult('alice@example.com'),
          customPattern: '[unclosed',
          customIsRegex: true,
        );
        expect(badRegexScan.customPatternError, 'Invalid regular expression');
        expect(badRegexScan.groupedByCategory[PiiCategory.email]?.length, 1);
      },
    );
  });

  group('Span bounds and deduplication', () {
    test('slices sub-rect within a merged OcrWord and clamps to imageSize', () {
      // 'email:alice@example.com' is 23 chars; 'alice@example.com' starts at 6
      final scan = PiiRedactor.scan(
        _singleLineResult(
          'email:alice@example.com',
          bounds: const Rect.fromLTWH(0, 0, 230, 20),
          words: const [
            OcrWord(
              text: 'email:alice@example.com',
              boundsPx: Rect.fromLTWH(0, 0, 230, 20),
              confidence: 0.99,
            ),
          ],
          imageSize: const Size(230, 20),
        ),
        paddingPx: 4.0,
      );

      expect(scan.matches.length, 1);
      final b = scan.matches.single.boundsPx;
      // Start was 60.0 -> -4 = 56.0; top 0 - 4 clamped to 0.0; right/bottom clamped to 230, 20
      expect(b.left, closeTo(56.0, 0.01));
      expect(b.top, 0.0);
      expect(b.right, 230.0);
      expect(b.bottom, 20.0);
    });

    test('deduplicates overlapping matches keeping higher priority', () {
      // Embedded credential URL contains something matching email regex
      // ('secret@example.com' inside 'https://demo:secret@example.com/app').
      final scan = PiiRedactor.scan(
        _singleLineResult('https://demo:secret@example.com/app'),
      );
      expect(scan.matches.length, 1);
      expect(scan.matches.single.category, PiiCategory.urlSecret);
    });

    test('unions multiple OcrWord boxes when match spans words', () {
      final scan = PiiRedactor.scan(
        _singleLineResult(
          '4532 0151 1283 0366',
          bounds: const Rect.fromLTWH(0, 0, 200, 20),
          words: const [
            OcrWord(
              text: '4532',
              boundsPx: Rect.fromLTWH(0, 0, 40, 20),
              confidence: 0.99,
            ),
            OcrWord(
              text: '0151',
              boundsPx: Rect.fromLTWH(50, 0, 40, 20),
              confidence: 0.99,
            ),
            OcrWord(
              text: '1283',
              boundsPx: Rect.fromLTWH(100, 0, 40, 20),
              confidence: 0.99,
            ),
            OcrWord(
              text: '0366',
              boundsPx: Rect.fromLTWH(150, 0, 40, 20),
              confidence: 0.99,
            ),
          ],
          imageSize: const Size(400, 200),
        ),
        paddingPx: 2.0,
      );

      expect(scan.matches.length, 1);
      expect(scan.matches.single.boundsPx, const Rect.fromLTRB(0, 0, 192, 22));
    });

    test('PiiMatch supports value equality and PiiScanResult.isEmpty', () {
      const a = PiiMatch(
        id: 'email_0_0_17',
        category: PiiCategory.email,
        rawText: 'alice@example.com',
        maskedPreview: 'al***@example.com',
        boundsPx: Rect.fromLTWH(10, 10, 100, 20),
      );
      const b = PiiMatch(
        id: 'email_0_0_17',
        category: PiiCategory.email,
        rawText: 'alice@example.com',
        maskedPreview: 'al***@example.com',
        boundsPx: Rect.fromLTWH(10, 10, 100, 20),
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
      expect(PiiRedactor.scan(OcrResult.empty).isEmpty, isTrue);
    });
  });
}
