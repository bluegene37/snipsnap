import 'package:material_ui/material_ui.dart';

import '../../utils/capture_tags.dart';
import '../../utils/snip_theme.dart';

@immutable
class BatchTagDelta {
  final List<String> addTags;
  final List<String> removeTags;

  const BatchTagDelta({
    this.addTags = const <String>[],
    this.removeTags = const <String>[],
  });
}

class TagEditorDialog extends StatefulWidget {
  final bool isBatch;
  final String? title;
  final List<String> initialTags;
  final int itemCount;
  final List<String> existingTags;
  final List<String> suggestions;
  final ValueChanged<List<String>>? onSave;
  final ValueChanged<BatchTagDelta>? onApply;

  const TagEditorDialog.single({
    super.key,
    required String this.title,
    required this.initialTags,
    required this.suggestions,
    required ValueChanged<List<String>> this.onSave,
  }) : isBatch = false,
       itemCount = 1,
       existingTags = const <String>[],
       onApply = null;

  const TagEditorDialog.batch({
    super.key,
    required this.itemCount,
    required this.existingTags,
    required this.suggestions,
    required ValueChanged<BatchTagDelta> this.onApply,
  }) : isBatch = true,
       title = null,
       initialTags = const <String>[],
       onSave = null;

  @override
  State<TagEditorDialog> createState() => _TagEditorDialogState();
}

class _TagEditorDialogState extends State<TagEditorDialog> {
  late final TextEditingController _inputController;
  late final FocusNode _inputFocusNode;
  late final List<String> _tags;
  late final List<String> _existingTags;
  final Set<String> _removeTags = <String>{};

  @override
  void initState() {
    super.initState();
    _inputController = TextEditingController();
    _inputFocusNode = FocusNode();
    _tags = List<String>.from(CaptureTags.normalizeAll(widget.initialTags));
    _existingTags = CaptureTags.normalizeAll(widget.existingTags);
  }

  @override
  void dispose() {
    _inputController.dispose();
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _appendNormalized(String raw) {
    final normalized = CaptureTags.normalizeOne(raw);
    if (normalized != null && !_tags.contains(normalized)) {
      _tags.add(normalized);
    }
  }

  void _handleInputChanged(String value) {
    if (value.contains(',')) {
      final parts = value.split(',');
      for (final part in parts.sublist(0, parts.length - 1)) {
        _appendNormalized(part);
      }
      final trailing = parts.last.trimLeft();
      _inputController.value = TextEditingValue(
        text: trailing,
        selection: TextSelection.collapsed(offset: trailing.length),
      );
    }
    setState(() {});
  }

  void _commitPendingInput({bool keepFocus = false}) {
    final raw = _inputController.text;
    if (raw.trim().isNotEmpty) {
      for (final part in raw.split(',')) {
        _appendNormalized(part);
      }
      _inputController.clear();
      setState(() {});
    }
    if (keepFocus) {
      _inputFocusNode.requestFocus();
    }
  }

  void _addSuggestion(String tag) {
    if (!_tags.contains(tag)) {
      setState(() {
        _tags.add(tag);
        _inputController.clear();
      });
    }
    _inputFocusNode.requestFocus();
  }

  void _removeTag(String tag) {
    setState(() => _tags.remove(tag));
  }

  void _toggleRemoveExisting(String tag) {
    setState(() {
      if (_removeTags.contains(tag)) {
        _removeTags.remove(tag);
      } else {
        _removeTags.add(tag);
      }
    });
  }

  void _submitDialog() {
    _commitPendingInput();
    Navigator.pop(context);
    if (widget.isBatch) {
      final orderedRemovals = _existingTags
          .where(_removeTags.contains)
          .toList(growable: false);
      widget.onApply?.call(
        BatchTagDelta(
          addTags: List<String>.unmodifiable(_tags),
          removeTags: List<String>.unmodifiable(orderedRemovals),
        ),
      );
    } else {
      widget.onSave?.call(List<String>.unmodifiable(_tags));
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final rankedSuggestions = CaptureTags.rankSuggestions(
      <List<String>>[widget.suggestions],
      filter: _inputController.text,
      exclude: _tags.toSet(),
    );

    return AlertDialog(
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: t.border),
      ),
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: 400,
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
                    Icon(Icons.label_outline_rounded, color: t.ink, size: 20),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            widget.isBatch
                                ? 'Edit Tags (${widget.itemCount} items)'
                                : 'Edit Tags',
                            style: TextStyle(
                              color: t.ink,
                              fontSize: 16,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          if (!widget.isBatch &&
                              (widget.title?.isNotEmpty ?? false)) ...[
                            const SizedBox(height: 2),
                            Text(
                              widget.title!,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(color: t.inkMuted, fontSize: 12),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ],
                ),
              ),
              Divider(height: 1, color: t.border),

              // Input & active tags
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (widget.isBatch) ...[
                      Text(
                        'Add Tags',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 8),
                    ],
                    Row(
                      children: [
                        Expanded(
                          child: TextField(
                            controller: _inputController,
                            focusNode: _inputFocusNode,
                            style: TextStyle(color: t.ink, fontSize: 13),
                            textInputAction: TextInputAction.done,
                            decoration: InputDecoration(
                              isDense: true,
                              filled: true,
                              fillColor: t.surfaceRaised,
                              hintText: 'Add tag and press Enter...',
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
                            onChanged: _handleInputChanged,
                            onSubmitted: (_) =>
                                _commitPendingInput(keepFocus: true),
                          ),
                        ),
                        const SizedBox(width: 8),
                        OutlinedButton(
                          style: OutlinedButton.styleFrom(
                            foregroundColor: t.ink,
                            side: BorderSide(color: t.border),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(6),
                            ),
                          ),
                          onPressed: () => _commitPendingInput(keepFocus: true),
                          child: const Text(
                            'Add',
                            style: TextStyle(fontSize: 12),
                          ),
                        ),
                      ],
                    ),
                    if (_tags.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in _tags)
                            Container(
                              padding: const EdgeInsets.fromLTRB(9, 4, 6, 4),
                              decoration: BoxDecoration(
                                color: t.surfaceRaised,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(color: t.border),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Text(
                                    '#$tag',
                                    style: TextStyle(
                                      color: t.ink,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w500,
                                    ),
                                  ),
                                  const SizedBox(width: 4),
                                  InkWell(
                                    key: ValueKey('remove_tag_$tag'),
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => _removeTag(tag),
                                    child: Padding(
                                      padding: const EdgeInsets.all(2),
                                      child: Icon(
                                        Icons.close_rounded,
                                        size: 13,
                                        color: t.inkMuted,
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                            ),
                        ],
                      ),
                    ],
                    if (rankedSuggestions.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        'Suggestions',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 6),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final suggestion in rankedSuggestions)
                            InkWell(
                              borderRadius: BorderRadius.circular(14),
                              onTap: () => _addSuggestion(suggestion),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 9,
                                  vertical: 4,
                                ),
                                decoration: t.controlDecoration(
                                  active: false,
                                  radius: 14,
                                ),
                                child: Text(
                                  '+ #$suggestion',
                                  style: TextStyle(
                                    color: t.inkMuted,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              if (widget.isBatch && _existingTags.isNotEmpty) ...[
                Divider(height: 1, color: t.border),
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 14, 20, 16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Remove Existing Tags',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Tap a tag to mark it for removal',
                        style: TextStyle(color: t.inkFaint, fontSize: 11),
                      ),
                      const SizedBox(height: 8),
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [
                          for (final tag in _existingTags)
                            _buildRemovalChip(t, tag),
                        ],
                      ),
                    ],
                  ),
                ),
              ],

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
                        padding: const EdgeInsets.symmetric(
                          horizontal: 20,
                          vertical: 10,
                        ),
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(8),
                        ),
                        elevation: 0,
                      ),
                      onPressed: _submitDialog,
                      child: Text(
                        widget.isBatch ? 'Apply' : 'Save',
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

  Widget _buildRemovalChip(SnipTheme t, String tag) {
    final marked = _removeTags.contains(tag);
    final tone = marked ? SnipControlTone.danger : SnipControlTone.neutral;
    final textColor = t.controlForeground(
      active: marked,
      exclusive: false,
      tone: tone,
    );

    return InkWell(
      borderRadius: BorderRadius.circular(14),
      onTap: () => _toggleRemoveExisting(tag),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
        decoration: t.controlDecoration(
          active: marked,
          exclusive: false,
          tone: tone,
          radius: 14,
        ),
        child: Text(
          '#$tag',
          style: TextStyle(
            color: textColor,
            fontSize: 12,
            fontWeight: marked ? FontWeight.w600 : FontWeight.w500,
          ),
        ),
      ),
    );
  }
}
