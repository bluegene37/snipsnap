import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';

import 'ocr_engine.dart';

enum PiiCategory {
  email,
  secretKey,
  creditCard,
  phone,
  ipAddress,
  urlSecret,
  custom;

  String get label => switch (this) {
    PiiCategory.email => 'Emails',
    PiiCategory.secretKey => 'API Keys & Secrets',
    PiiCategory.creditCard => 'Credit Cards',
    PiiCategory.phone => 'Phone Numbers',
    PiiCategory.ipAddress => 'IP Addresses',
    PiiCategory.urlSecret => 'Credential URLs',
    PiiCategory.custom => 'Custom Match',
  };

  int get priority => switch (this) {
    PiiCategory.secretKey => 7,
    PiiCategory.creditCard => 6,
    PiiCategory.urlSecret => 5,
    PiiCategory.email => 4,
    PiiCategory.ipAddress => 3,
    PiiCategory.phone => 2,
    PiiCategory.custom => 1,
  };
}

@immutable
class PiiMatch {
  final String id;
  final PiiCategory category;
  final String rawText;
  final String maskedPreview;
  final Rect boundsPx;

  const PiiMatch({
    required this.id,
    required this.category,
    required this.rawText,
    required this.maskedPreview,
    required this.boundsPx,
  });

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is PiiMatch &&
          other.id == id &&
          other.category == category &&
          other.rawText == rawText &&
          other.maskedPreview == maskedPreview &&
          other.boundsPx == boundsPx;

  @override
  int get hashCode =>
      Object.hash(id, category, rawText, maskedPreview, boundsPx);
}

@immutable
class PiiScanResult {
  final List<PiiMatch> matches;
  final String? customPatternError;

  const PiiScanResult({required this.matches, this.customPatternError});

  bool get isEmpty => matches.isEmpty;

  Map<PiiCategory, List<PiiMatch>> get groupedByCategory {
    final grouped = <PiiCategory, List<PiiMatch>>{};
    for (final match in matches) {
      (grouped[match.category] ??= []).add(match);
    }
    return grouped;
  }
}

class _CandidateMatch {
  final PiiCategory category;
  final String rawText;
  final Rect boundsPx;
  final int lineIndex;
  final int start;
  final int end;

  const _CandidateMatch({
    required this.category,
    required this.rawText,
    required this.boundsPx,
    required this.lineIndex,
    required this.start,
    required this.end,
  });

  double get area => boundsPx.width * boundsPx.height;
}

class PiiRedactor {
  const PiiRedactor._();

  static final RegExp _emailRegex = RegExp(
    r'\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}\b',
  );

  static final List<RegExp> _tokenSecretRegexes = [
    RegExp(r'\bAKIA[0-9A-Z]{16}\b'),
    RegExp(
      r'\b(?:ghp|gho|ghu|ghs|ghr)_[A-Za-z0-9_]{20,}\b|\bgithub_pat_[A-Za-z0-9_]{20,}\b',
    ),
    RegExp(r'\b(?:sk|pk|rk)_(?:live|test)_[A-Za-z0-9]{16,}\b'),
    RegExp(r'\bxox[baprs]-[A-Za-z0-9-]{10,}\b'),
    RegExp(r'\bsk-[A-Za-z0-9_-]{20,}\b'),
    RegExp(r'\bAIza[0-9A-Za-z_-]{30,}\b'),
    RegExp(
      r'\beyJ[A-Za-z0-9_-]{8,}\.eyJ[A-Za-z0-9_-]{8,}\.[A-Za-z0-9_-]{8,}\b',
    ),
  ];

  static final RegExp _labeledSecretRegex = RegExp(
    r'(?:api[_-]?key|secret|access[_-]?token|auth[_-]?token|token|password|passwd|bearer)\s*[:=]\s*["\x27]?([^\s"\x27,;]{8,})',
    caseSensitive: false,
  );

  static final RegExp _bearerRegex = RegExp(
    r'\bBearer\s+([A-Za-z0-9._~+/=-]{12,})',
    caseSensitive: false,
  );

  static final RegExp _creditCardRegex = RegExp(
    r'(?<!\d)\d(?:[ -]?\d){12,18}(?!\d)',
  );

  static final RegExp _phoneRegex = RegExp(
    r'(?<!\d)(?:\+?\d{1,3}[\s.-]?)?(?:\(\d{2,4}\)|\d{2,4})[\s.-]\d{3,4}[\s.-]\d{3,4}(?!\d)',
  );

  static final RegExp _isoDateRegex = RegExp(r'^\d{4}-\d{2}-\d{2}$');
  static final RegExp _dottedVersionRegex = RegExp(r'^\d+\.\d+\.\d+$');

  static final RegExp _ipv4Regex = RegExp(
    r'(?<!\d)(\d{1,3})\.(\d{1,3})\.(\d{1,3})\.(\d{1,3})(?!\d)',
  );

  static final RegExp _ipv6Regex = RegExp(
    r'\b(?:[0-9a-fA-F]{1,4}:){2,7}[0-9a-fA-F]{1,4}\b',
  );

  static final RegExp _urlRegex = RegExp(
    r'https?://[^\s"\x27<>]+',
    caseSensitive: false,
  );

  static final RegExp _urlUserInfoRegex = RegExp(
    r'^https?://[^/\s?#]+:[^/\s?#]+@',
    caseSensitive: false,
  );

  static final RegExp _urlSensitiveQueryRegex = RegExp(
    r'[?&](?:token|key|api_key|secret|auth|session|password|signature)=',
    caseSensitive: false,
  );

  static const Set<PiiCategory> _builtInCategories = {
    PiiCategory.email,
    PiiCategory.secretKey,
    PiiCategory.creditCard,
    PiiCategory.phone,
    PiiCategory.ipAddress,
    PiiCategory.urlSecret,
  };

  static bool isValidLuhn(String digits) {
    final cleaned = digits.replaceAll(RegExp(r'\D'), '');
    if (cleaned.length < 13 || cleaned.length > 19) return false;
    if (cleaned.split('').toSet().length <= 1) return false;

    var sum = 0;
    var doubleDigit = false;
    for (var i = cleaned.length - 1; i >= 0; i--) {
      var digit = cleaned.codeUnitAt(i) - 48;
      if (doubleDigit) {
        digit *= 2;
        if (digit > 9) digit -= 9;
      }
      sum += digit;
      doubleDigit = !doubleDigit;
    }
    return sum % 10 == 0;
  }

  static String maskPreview(String raw, PiiCategory category) {
    if (raw.length <= 4) return '***';

    switch (category) {
      case PiiCategory.email:
        final atIndex = raw.indexOf('@');
        if (atIndex > 0) {
          final local = raw.substring(0, atIndex);
          final domain = raw.substring(atIndex + 1);
          final visible = local.length > 2
              ? local.substring(0, 2)
              : local.substring(0, 1);
          return '$visible***@$domain';
        }
        return _maskEnds(raw);
      case PiiCategory.creditCard:
        final digits = raw.replaceAll(RegExp(r'\D'), '');
        if (digits.length >= 8) {
          return '${digits.substring(0, 4)} *** ${digits.substring(digits.length - 4)}';
        }
        return _maskEnds(raw);
      case PiiCategory.ipAddress:
        final parts = raw.split('.');
        if (parts.length == 4) {
          return '${parts[0]}.***.***.${parts[3]}';
        }
        return _maskEnds(raw);
      case PiiCategory.urlSecret:
        final uri = Uri.tryParse(raw);
        if (uri != null && uri.hasScheme && uri.host.isNotEmpty) {
          final auth = uri.userInfo.isNotEmpty ? '***@' : '';
          final query = uri.hasQuery ? '?***' : '';
          final path = uri.path.isNotEmpty && uri.path != '/' ? '/...' : '';
          return '${uri.scheme}://$auth${uri.host}$path$query';
        }
        return _maskEnds(raw);
      case PiiCategory.secretKey:
      case PiiCategory.phone:
      case PiiCategory.custom:
        return _maskEnds(raw);
    }
  }

  static String _maskEnds(String raw) {
    if (raw.length <= 4) return '***';
    if (raw.length <= 8) {
      return '${raw.substring(0, 2)}***${raw.substring(raw.length - 2)}';
    }
    return '${raw.substring(0, 4)}***${raw.substring(raw.length - 4)}';
  }

  static PiiScanResult scan(
    OcrResult result, {
    Set<PiiCategory>? categories,
    String customPattern = '',
    bool customIsRegex = false,
    double paddingPx = 4.0,
  }) {
    final trimmedCustom = customPattern.trim();
    final activeCategories =
        categories ??
        {
          ..._builtInCategories,
          if (trimmedCustom.isNotEmpty) PiiCategory.custom,
        };

    RegExp? customRegex;
    String? customPatternError;
    if (activeCategories.contains(PiiCategory.custom) &&
        trimmedCustom.isNotEmpty) {
      if (customIsRegex) {
        try {
          customRegex = RegExp(trimmedCustom, caseSensitive: false);
        } on FormatException {
          customPatternError = 'Invalid regular expression';
        }
      } else {
        customRegex = RegExp(
          RegExp.escape(trimmedCustom),
          caseSensitive: false,
        );
      }
    }

    if (result.lines.isEmpty) {
      return PiiScanResult(
        matches: const [],
        customPatternError: customPatternError,
      );
    }

    final candidates = <_CandidateMatch>[];
    for (var lineIndex = 0; lineIndex < result.lines.length; lineIndex++) {
      final line = result.lines[lineIndex];
      final text = line.text;
      if (text.isEmpty) continue;

      void addCandidate(PiiCategory category, int start, int end) {
        if (start < 0 || end <= start || end > text.length) return;
        final bounds = _resolveSpanBounds(
          line,
          start,
          end,
          result.imageSize,
          paddingPx,
        );
        candidates.add(
          _CandidateMatch(
            category: category,
            rawText: text.substring(start, end),
            boundsPx: bounds,
            lineIndex: lineIndex,
            start: start,
            end: end,
          ),
        );
      }

      if (activeCategories.contains(PiiCategory.email)) {
        for (final m in _emailRegex.allMatches(text)) {
          addCandidate(PiiCategory.email, m.start, m.end);
        }
      }

      if (activeCategories.contains(PiiCategory.secretKey)) {
        for (final regex in _tokenSecretRegexes) {
          for (final m in regex.allMatches(text)) {
            addCandidate(PiiCategory.secretKey, m.start, m.end);
          }
        }
        for (final m in _labeledSecretRegex.allMatches(text)) {
          final groupText = m.group(1);
          if (groupText != null && groupText.isNotEmpty) {
            // Gene - Dec, 26, 2026: anchor span from m.end so values matching the key name don't hit the label
            // final gStart = m.start + m.group(0)!.indexOf(groupText);
            // addCandidate(
            //   PiiCategory.secretKey,
            //   gStart,
            //   gStart + groupText.length,
            // );
            final gStart = m.end - groupText.length;
            addCandidate(PiiCategory.secretKey, gStart, m.end);
          }
        }
        for (final m in _bearerRegex.allMatches(text)) {
          final groupText = m.group(1);
          if (groupText != null && groupText.isNotEmpty) {
            // Gene - Dec, 26, 2026: anchor span from m.end so values containing Bearer don't hit the prefix
            // final gStart = m.start + m.group(0)!.indexOf(groupText);
            // addCandidate(
            //   PiiCategory.secretKey,
            //   gStart,
            //   gStart + groupText.length,
            // );
            final gStart = m.end - groupText.length;
            addCandidate(PiiCategory.secretKey, gStart, m.end);
          }
        }
      }

      if (activeCategories.contains(PiiCategory.creditCard)) {
        for (final m in _creditCardRegex.allMatches(text)) {
          final raw = m.group(0)!;
          if (isValidLuhn(raw)) {
            addCandidate(PiiCategory.creditCard, m.start, m.end);
          }
        }
      }

      if (activeCategories.contains(PiiCategory.phone)) {
        for (final m in _phoneRegex.allMatches(text)) {
          final raw = m.group(0)!;
          final digitCount = raw.replaceAll(RegExp(r'\D'), '').length;
          if (digitCount < 10 || digitCount > 15) continue;
          if (_isoDateRegex.hasMatch(raw)) continue;
          if (_dottedVersionRegex.hasMatch(raw)) continue;
          if (_isValidIpv4String(raw)) continue;
          addCandidate(PiiCategory.phone, m.start, m.end);
        }
      }

      if (activeCategories.contains(PiiCategory.ipAddress)) {
        for (final m in _ipv4Regex.allMatches(text)) {
          if (m.start > 0) {
            final prev = text[m.start - 1];
            if (prev == 'v' || prev == 'V') continue;
          }
          if (_hasValidOctets(m)) {
            addCandidate(PiiCategory.ipAddress, m.start, m.end);
          }
        }
        for (final m in _ipv6Regex.allMatches(text)) {
          addCandidate(PiiCategory.ipAddress, m.start, m.end);
        }
      }

      if (activeCategories.contains(PiiCategory.urlSecret)) {
        for (final m in _urlRegex.allMatches(text)) {
          final raw = m.group(0)!;
          if (_urlUserInfoRegex.hasMatch(raw) ||
              _urlSensitiveQueryRegex.hasMatch(raw)) {
            addCandidate(PiiCategory.urlSecret, m.start, m.end);
          }
        }
      }

      if (customRegex != null) {
        for (final m in customRegex.allMatches(text)) {
          if (m.end > m.start) {
            addCandidate(PiiCategory.custom, m.start, m.end);
          }
        }
      }
    }

    final deduplicated = _deduplicate(candidates);
    final matches = deduplicated
        .map(
          (c) => PiiMatch(
            id: '${c.category.name}_${c.lineIndex}_${c.start}_${c.end}',
            category: c.category,
            rawText: c.rawText,
            maskedPreview: maskPreview(c.rawText, c.category),
            boundsPx: c.boundsPx,
          ),
        )
        .toList();

    return PiiScanResult(
      matches: matches,
      customPatternError: customPatternError,
    );
  }

  static bool _hasValidOctets(Match m) {
    for (var i = 1; i <= 4; i++) {
      final octet = int.tryParse(m.group(i) ?? '');
      if (octet == null || octet < 0 || octet > 255) return false;
    }
    return true;
  }

  static bool _isValidIpv4String(String raw) {
    final m = _ipv4Regex.firstMatch(raw);
    if (m == null || m.start != 0 || m.end != raw.length) return false;
    return _hasValidOctets(m);
  }

  static Rect _resolveSpanBounds(
    OcrLine line,
    int start,
    int end,
    Size imageSize,
    double paddingPx,
  ) {
    Rect? unionRect;
    if (line.words.isNotEmpty) {
      var cursor = 0;
      for (final word in line.words) {
        if (word.text.isEmpty) continue;
        final wordStart = line.text.indexOf(word.text, cursor);
        if (wordStart < 0) continue;
        final wordEnd = wordStart + word.text.length;
        cursor = wordEnd;

        final overlapStart = math.max(wordStart, start);
        final overlapEnd = math.min(wordEnd, end);
        if (overlapStart < overlapEnd) {
          final len = word.text.length;
          final fracStart = (overlapStart - wordStart) / len;
          final fracEnd = (overlapEnd - wordStart) / len;
          final subRect = Rect.fromLTRB(
            word.boundsPx.left + word.boundsPx.width * fracStart,
            word.boundsPx.top,
            word.boundsPx.left + word.boundsPx.width * fracEnd,
            word.boundsPx.bottom,
          );
          unionRect = unionRect == null
              ? subRect
              : unionRect.expandToInclude(subRect);
        }
      }
    }

    if (unionRect == null) {
      final totalLen = line.text.length;
      final fracStart = (start / totalLen).clamp(0.0, 1.0);
      final fracEnd = (end / totalLen).clamp(0.0, 1.0);
      unionRect = Rect.fromLTRB(
        line.boundsPx.left + line.boundsPx.width * fracStart,
        line.boundsPx.top,
        line.boundsPx.left + line.boundsPx.width * fracEnd,
        line.boundsPx.bottom,
      );
    }

    var inflated = unionRect.inflate(paddingPx);
    if (!imageSize.isEmpty) {
      final left = inflated.left.clamp(0.0, imageSize.width);
      final top = inflated.top.clamp(0.0, imageSize.height);
      final right = inflated.right.clamp(left, imageSize.width);
      final bottom = inflated.bottom.clamp(top, imageSize.height);
      inflated = Rect.fromLTRB(left, top, right, bottom);
    }
    return inflated;
  }

  static List<_CandidateMatch> _deduplicate(List<_CandidateMatch> candidates) {
    final sorted = List<_CandidateMatch>.from(candidates)
      ..sort((a, b) {
        final byPriority = b.category.priority.compareTo(a.category.priority);
        if (byPriority != 0) return byPriority;
        return b.area.compareTo(a.area);
      });

    final kept = <_CandidateMatch>[];
    for (final candidate in sorted) {
      final duplicate = kept.any(
        (k) =>
            _containsRect(k.boundsPx, candidate.boundsPx) ||
            _iou(k.boundsPx, candidate.boundsPx) >= 0.7,
      );
      if (!duplicate) {
        kept.add(candidate);
      }
    }
    kept.sort((a, b) {
      final byLine = a.lineIndex.compareTo(b.lineIndex);
      if (byLine != 0) return byLine;
      final byStart = a.start.compareTo(b.start);
      if (byStart != 0) return byStart;
      return b.category.priority.compareTo(a.category.priority);
    });
    return kept;
  }

  static bool _containsRect(Rect outer, Rect inner) {
    const eps = 1e-3;
    return outer.left - eps <= inner.left &&
        outer.top - eps <= inner.top &&
        outer.right + eps >= inner.right &&
        outer.bottom + eps >= inner.bottom;
  }

  static double _iou(Rect a, Rect b) {
    final inter = a.intersect(b);
    if (inter.width <= 0 || inter.height <= 0) return 0.0;
    final interArea = inter.width * inter.height;
    final unionArea = (a.width * a.height) + (b.width * b.height) - interArea;
    if (unionArea <= 0) return 0.0;
    return interArea / unionArea;
  }
}
