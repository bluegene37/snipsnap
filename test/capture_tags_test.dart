import 'package:flutter_test/flutter_test.dart';
import 'package:snipsnap/models/capture_item.dart';
import 'package:snipsnap/utils/capture_tags.dart';

void main() {
  group('CaptureTags.normalizeOne', () {
    test(
      'trims whitespace, strips leading hashes, collapses spaces, lowercases',
      () {
        expect(CaptureTags.normalizeOne('  #Bug   Report  '), 'bug report');
        expect(CaptureTags.normalizeOne('###UI'), 'ui');
        expect(
          CaptureTags.normalizeOne(' # #  Design\t\nReview '),
          'design review',
        );
        expect(CaptureTags.normalizeOne('foo,bar'), 'foobar');
        expect(CaptureTags.normalizeOne('  , API , '), 'api');
      },
    );

    test('returns null when empty after normalization', () {
      expect(CaptureTags.normalizeOne(''), isNull);
      expect(CaptureTags.normalizeOne('   '), isNull);
      expect(CaptureTags.normalizeOne('###'), isNull);
      expect(CaptureTags.normalizeOne(' # # , '), isNull);
    });

    test('truncates to maxTagLength and trims trailing space', () {
      expect(CaptureTags.maxTagLength, 32);
      final longTag = 'a' * 40;
      expect(CaptureTags.normalizeOne(longTag), 'a' * 32);

      final boundarySpace = '${'a' * 31} bbb';
      expect(CaptureTags.normalizeOne(boundarySpace), 'a' * 31);
    });
  });

  group('CaptureTags.normalizeAll', () {
    test('normalizes, drops empties, and deduplicates preserving order', () {
      expect(
        CaptureTags.normalizeAll([
          ' #Bug ',
          '',
          'Design',
          'bug',
          '###',
          'API  Docs',
          'design',
        ]),
        ['bug', 'design', 'api docs'],
      );
    });
  });

  group('CaptureTags.parse and serialize', () {
    test('parse returns empty list for null or blank strings', () {
      expect(CaptureTags.parse(null), isEmpty);
      expect(CaptureTags.parse(''), isEmpty);
      expect(CaptureTags.parse('   '), isEmpty);
    });

    test('parse splits on commas and normalizes', () {
      expect(CaptureTags.parse(' #Bug , UI , bug , ,  Docs '), [
        'bug',
        'ui',
        'docs',
      ]);
    });

    test(
      'serialize returns null when empty and comma-joined string otherwise',
      () {
        expect(CaptureTags.serialize([]), isNull);
        expect(CaptureTags.serialize(['   ', '###']), isNull);
        expect(
          CaptureTags.serialize([' #Bug ', 'UI', 'bug', 'Docs']),
          'bug,ui,docs',
        );
      },
    );
  });

  group('CaptureTags.rankSuggestions', () {
    test('ranks by frequency descending and breaks ties alphabetically', () {
      final ranked = CaptureTags.rankSuggestions([
        ['ui', 'bug', 'api'],
        ['bug', 'docs'],
        ['ui', 'alpha'],
        ['#API'],
      ]);
      expect(ranked, ['api', 'bug', 'ui', 'alpha', 'docs']);
    });

    test('excludes normalized exclude set and filters case-insensitively', () {
      final ranked = CaptureTags.rankSuggestions(
        [
          ['ui', 'bug', 'build-log'],
          ['bug', 'billing'],
          ['ui', 'api'],
        ],
        filter: '  #BU ',
        exclude: {'#Bug'},
      );
      expect(ranked, ['build-log']);
    });

    test('treats hash-only or whitespace filter as no filter', () {
      final ranked = CaptureTags.rankSuggestions([
        ['zeta', 'alpha'],
      ], filter: '  ##  ');
      expect(ranked, ['alpha', 'zeta']);
    });
  });

  group('CaptureItem metadata (tags, isFavorite, ocrText)', () {
    test('defaults to empty tags, isFavorite false, ocrText null', () {
      final item = CaptureItem(
        id: 'c1',
        filePath: '/tmp/c1.png',
        title: 'Capture 1',
        createdAt: DateTime(2026, 12, 26),
      );
      expect(item.tags, isEmpty);
      expect(item.isFavorite, isFalse);
      expect(item.ocrText, isNull);
    });

    test('copyWith updates metadata and explicitly clears ocrText on null', () {
      final item = CaptureItem(
        id: 'c1',
        filePath: '/tmp/c1.png',
        title: 'Capture 1',
        createdAt: DateTime(2026, 12, 26),
        tags: const ['bug', 'ui'],
        isFavorite: true,
        ocrText: 'Login failed',
      );

      final kept = item.copyWith(title: 'Updated');
      expect(kept.tags, ['bug', 'ui']);
      expect(kept.isFavorite, isTrue);
      expect(kept.ocrText, 'Login failed');

      final cleared = item.copyWith(
        tags: const ['api'],
        isFavorite: false,
        ocrText: null,
      );
      expect(cleared.tags, ['api']);
      expect(cleared.isFavorite, isFalse);
      expect(cleared.ocrText, isNull);
    });

    test('toJson omits defaults and includes non-default metadata', () {
      final minimal = CaptureItem(
        id: 'c1',
        filePath: '/tmp/c1.png',
        title: 'Minimal',
        createdAt: DateTime(2026, 12, 26),
      );
      final minimalJson = minimal.toJson();
      expect(minimalJson.containsKey('tags'), isFalse);
      expect(minimalJson.containsKey('isFavorite'), isFalse);
      expect(minimalJson.containsKey('ocrText'), isFalse);

      final rich = minimal.copyWith(
        tags: const ['bug', 'ui'],
        isFavorite: true,
        ocrText: 'Error 500',
      );
      final richJson = rich.toJson();
      expect(richJson['tags'], ['bug', 'ui']);
      expect(richJson['isFavorite'], isTrue);
      expect(richJson['ocrText'], 'Error 500');

      final restored = CaptureItem.fromJson(richJson);
      expect(restored.tags, ['bug', 'ui']);
      expect(restored.isFavorite, isTrue);
      expect(restored.ocrText, 'Error 500');
    });

    test(
      'fromJson defensively parses list tags, string tags, and bad types',
      () {
        final base = {
          'id': 'c2',
          'filePath': '/tmp/c2.png',
          'title': 'Legacy',
          'createdAt': DateTime(2026, 12, 26).toIso8601String(),
        };

        final fromStringTags = CaptureItem.fromJson({
          ...base,
          'tags': ' #Bug , UI , bug ',
          'isFavorite': 'yes',
          'ocrText': 42,
        });
        expect(fromStringTags.tags, ['bug', 'ui']);
        expect(fromStringTags.isFavorite, isFalse);
        expect(fromStringTags.ocrText, isNull);

        final fromMixedList = CaptureItem.fromJson({
          ...base,
          'tags': ['#API', 123, 'api', ' Docs '],
          'isFavorite': true,
          'ocrText': 'Invoice #104',
        });
        expect(fromMixedList.tags, ['api', 'docs']);
        expect(fromMixedList.isFavorite, isTrue);
        expect(fromMixedList.ocrText, 'Invoice #104');
      },
    );
  });
}
