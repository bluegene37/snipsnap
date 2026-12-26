import 'package:material_ui/material_ui.dart';

import '../../services/ocr/ocr_engine.dart';
import '../../services/ocr/pii_redactor.dart';
import '../../utils/constants.dart';
import '../../utils/snip_theme.dart';

@immutable
class AutoRedactSelection {
  final List<PiiMatch> matches;
  final BlurType blurType;

  const AutoRedactSelection({required this.matches, required this.blurType});
}

class AutoRedactDialog extends StatefulWidget {
  final OcrResult ocrResult;
  final BlurType initialBlurType;
  final ValueChanged<AutoRedactSelection> onApply;

  const AutoRedactDialog({
    super.key,
    required this.ocrResult,
    this.initialBlurType = BlurType.pixelate,
    required this.onApply,
  });

  @override
  State<AutoRedactDialog> createState() => _AutoRedactDialogState();
}

class _AutoRedactDialogState extends State<AutoRedactDialog> {
  static const List<PiiCategory> _builtInCategories = [
    PiiCategory.email,
    PiiCategory.secretKey,
    PiiCategory.creditCard,
    PiiCategory.phone,
    PiiCategory.ipAddress,
    PiiCategory.urlSecret,
  ];

  late final TextEditingController _customController;
  late PiiScanResult _scanResult;
  late Set<PiiCategory> _selectedCategories;
  late BlurType _blurType;
  bool _customIsRegex = false;

  @override
  void initState() {
    super.initState();
    _customController = TextEditingController();
    _blurType = widget.initialBlurType;
    _scanResult = PiiRedactor.scan(widget.ocrResult);
    final grouped = _scanResult.groupedByCategory;
    _selectedCategories = {
      for (final cat in _builtInCategories)
        if ((grouped[cat]?.length ?? 0) > 0) cat,
    };
  }

  @override
  void dispose() {
    _customController.dispose();
    super.dispose();
  }

  void _rescan() {
    setState(() {
      _scanResult = PiiRedactor.scan(
        widget.ocrResult,
        customPattern: _customController.text,
        customIsRegex: _customIsRegex,
      );
    });
  }

  List<PiiMatch> get _activeMatches {
    final hasCustom = _customController.text.trim().isNotEmpty;
    return _scanResult.matches.where((m) {
      if (m.category == PiiCategory.custom) return hasCustom;
      return _selectedCategories.contains(m.category);
    }).toList();
  }

  void _apply(List<PiiMatch> activeMatches) {
    Navigator.pop(context);
    widget.onApply(
      AutoRedactSelection(matches: activeMatches, blurType: _blurType),
    );
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final grouped = _scanResult.groupedByCategory;
    final totalDetected = _scanResult.matches.length;
    final activeMatches = _activeMatches;
    final selectedCount = activeMatches.length;
    final customMatches = grouped[PiiCategory.custom] ?? const <PiiMatch>[];
    final hasCustomText = _customController.text.trim().isNotEmpty;

    return AlertDialog(
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: 460,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Header
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 14),
                child: Row(
                  children: [
                    Icon(Icons.shield_outlined, color: t.ink, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Smart Auto-Redact',
                            style: TextStyle(
                              color: t.ink,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            totalDetected == 0
                                ? 'No sensitive items detected'
                                : '$totalDetected ${totalDetected == 1 ? 'item' : 'items'} detected',
                            style: TextStyle(color: t.inkMuted, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: t.border),

              // Built-in category checklist
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final category in _builtInCategories)
                      _CategoryRow(
                        category: category,
                        matches: grouped[category] ?? const <PiiMatch>[],
                        checked: _selectedCategories.contains(category),
                        onChanged: (checked) {
                          setState(() {
                            if (checked) {
                              _selectedCategories.add(category);
                            } else {
                              _selectedCategories.remove(category);
                            }
                          });
                        },
                      ),
                  ],
                ),
              ),
              Divider(height: 1, color: t.border),

              // Custom match section
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _customController,
                            style: TextStyle(color: t.ink, fontSize: 13),
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: t.surfaceRaised,
                              hintText: 'Custom word or regex to redact...',
                              hintStyle: TextStyle(
                                color: t.inkFaint,
                                fontSize: 12,
                              ),
                              contentPadding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 9,
                              ),
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(color: t.border),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(6),
                                borderSide: BorderSide(
                                  color: t.borderStrong,
                                  width: 1.5,
                                ),
                              ),
                            ),
                            onChanged: (_) => _rescan(),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FilterChip(
                          label: Text(
                            'Regex',
                            style: TextStyle(
                              fontSize: 12,
                              color: t.controlForeground(
                                active: _customIsRegex,
                                exclusive: true,
                              ),
                            ),
                          ),
                          selected: _customIsRegex,
                          selectedColor: t.activeFill,
                          checkmarkColor: t.onActive,
                          backgroundColor: Colors.transparent,
                          side: BorderSide(
                            color: _customIsRegex ? t.activeFill : t.border,
                          ),
                          onSelected: (selected) {
                            _customIsRegex = selected;
                            _rescan();
                          },
                        ),
                      ],
                    ),
                    if (hasCustomText) ...[
                      const SizedBox(height: 8),
                      if (_scanResult.customPatternError != null)
                        Text(
                          _scanResult.customPatternError!,
                          style: TextStyle(color: t.danger, fontSize: 11),
                        )
                      else
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: t.surfaceRaised,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: t.border),
                          ),
                          child: Text(
                            '${customMatches.length} ${customMatches.length == 1 ? 'match' : 'matches'}',
                            style: TextStyle(color: t.inkMuted, fontSize: 11),
                          ),
                        ),
                    ],
                  ],
                ),
              ),
              Divider(height: 1, color: t.border),

              // Redaction style selector
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Redaction Style:',
                      style: TextStyle(
                        color: t.inkMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      children:
                          [
                            (BlurType.pixelate, 'Pixelate'),
                            (BlurType.gaussian, 'Gaussian'),
                            (BlurType.solid, 'Solid'),
                          ].map((entry) {
                            final isSelected = _blurType == entry.$1;
                            return ChoiceChip(
                              label: Text(
                                entry.$2,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: t.controlForeground(
                                    active: isSelected,
                                    exclusive: true,
                                  ),
                                ),
                              ),
                              selected: isSelected,
                              selectedColor: t.activeFill,
                              backgroundColor: Colors.transparent,
                              side: BorderSide(
                                color: isSelected ? t.activeFill : t.border,
                              ),
                              showCheckmark: false,
                              onSelected: (selected) {
                                if (selected) {
                                  setState(() => _blurType = entry.$1);
                                }
                              },
                            );
                          }).toList(),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: t.border),

              // Footer
              Padding(
                padding: const EdgeInsets.symmetric(
                  horizontal: 20,
                  vertical: 14,
                ),
                child: Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: [
                    OutlinedButton(
                      style: OutlinedButton.styleFrom(
                        foregroundColor: t.ink,
                        side: BorderSide(color: t.border),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 16,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                      ),
                      onPressed: () => Navigator.pop(context),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(fontSize: 13),
                      ),
                    ),
                    const SizedBox(width: 10),
                    ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: t.activeFill,
                        foregroundColor: t.onActive,
                        disabledBackgroundColor: t.selectedFill,
                        disabledForegroundColor: t.inkFaint,
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        elevation: 0,
                      ),
                      onPressed: selectedCount > 0
                          ? () => _apply(activeMatches)
                          : null,
                      child: Text(
                        selectedCount == 1
                            ? 'Redact 1 Item'
                            : 'Redact $selectedCount Items',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CategoryRow extends StatelessWidget {
  final PiiCategory category;
  final List<PiiMatch> matches;
  final bool checked;
  final ValueChanged<bool> onChanged;

  const _CategoryRow({
    required this.category,
    required this.matches,
    required this.checked,
    required this.onChanged,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final hasMatches = matches.isNotEmpty;
    final previewText = matches.take(2).map((m) => m.maskedPreview).join(', ');

    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: hasMatches ? () => onChanged(!checked) : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4),
        child: Row(
          children: [
            SizedBox(
              width: 24,
              height: 24,
              child: Checkbox(
                value: hasMatches && checked,
                onChanged: hasMatches ? (v) => onChanged(v ?? false) : null,
                activeColor: t.activeFill,
                checkColor: t.onActive,
                side: BorderSide(
                  color: hasMatches ? t.borderStrong : t.border,
                  width: 1.5,
                ),
              ),
            ),
            const SizedBox(width: 8),
            Text(
              category.label,
              style: TextStyle(
                color: hasMatches ? t.ink : t.inkFaint,
                fontSize: 13,
                fontWeight: FontWeight.w500,
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 1),
              decoration: BoxDecoration(
                color: t.surfaceRaised,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: t.border),
              ),
              child: Text(
                '${matches.length}',
                style: TextStyle(
                  color: hasMatches ? t.ink : t.inkFaint,
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 8),
            if (previewText.isNotEmpty)
              Expanded(
                child: Text(
                  previewText,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.end,
                  style: TextStyle(color: t.inkMuted, fontSize: 11),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
