// Gene - Dec, 26, 2026: helper methods for normalizing, storing, and ranking capture tags
class CaptureTags {
  const CaptureTags._();

  static const int maxTagLength = 32;

  static final RegExp _leadingHashes = RegExp(r'^#+');
  static final RegExp _whitespaceRun = RegExp(r'\s+');

  /// Normalizes a single tag string, returning null when nothing remains.
  static String? normalizeOne(String raw) {
    var value = raw.replaceAll(',', '').trim();
    while (value.startsWith('#')) {
      value = value.replaceFirst(_leadingHashes, '').trim();
    }
    value = value.replaceAll(_whitespaceRun, ' ').trim().toLowerCase();
    if (value.isEmpty) {
      return null;
    }
    if (value.length > maxTagLength) {
      value = value.substring(0, maxTagLength).trimRight();
    }
    return value.isEmpty ? null : value;
  }

  /// Normalizes each tag and drops duplicates while keeping first-seen order.
  static List<String> normalizeAll(Iterable<String> rawTags) {
    final seen = <String>{};
    final result = <String>[];
    for (final raw in rawTags) {
      final normalized = normalizeOne(raw);
      if (normalized != null && seen.add(normalized)) {
        result.add(normalized);
      }
    }
    return result;
  }

  /// Parses a comma-separated tag column value into normalized unique tags.
  static List<String> parse(String? stored) {
    if (stored == null || stored.trim().isEmpty) {
      return const <String>[];
    }
    return normalizeAll(stored.split(','));
  }

  /// Serializes tags into a comma-separated string, or null when empty.
  static String? serialize(Iterable<String> tags) {
    final normalized = normalizeAll(tags);
    if (normalized.isEmpty) {
      return null;
    }
    return normalized.join(',');
  }

  /// Ranks library tags by frequency descending, breaking ties alphabetically.
  static List<String> rankSuggestions(
    Iterable<List<String>> libraryTagLists, {
    String filter = '',
    Set<String> exclude = const <String>{},
  }) {
    final counts = <String, int>{};
    for (final tagList in libraryTagLists) {
      for (final raw in tagList) {
        final tag = normalizeOne(raw);
        if (tag != null) {
          counts[tag] = (counts[tag] ?? 0) + 1;
        }
      }
    }

    final excluded = normalizeAll(exclude).toSet();
    var normalizedFilter = filter.trim();
    while (normalizedFilter.startsWith('#')) {
      normalizedFilter = normalizedFilter
          .replaceFirst(_leadingHashes, '')
          .trim();
    }
    normalizedFilter = normalizedFilter
        .replaceAll(_whitespaceRun, ' ')
        .toLowerCase();

    final candidates = counts.keys.where((tag) {
      if (excluded.contains(tag)) {
        return false;
      }
      if (normalizedFilter.isNotEmpty && !tag.contains(normalizedFilter)) {
        return false;
      }
      return true;
    }).toList();

    candidates.sort((a, b) {
      final countDiff = (counts[b] ?? 0).compareTo(counts[a] ?? 0);
      if (countDiff != 0) {
        return countDiff;
      }
      return a.compareTo(b);
    });
    return candidates;
  }
}
