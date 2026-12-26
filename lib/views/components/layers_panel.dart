import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../../models/annotation.dart';
import '../../utils/annotation_alignment.dart';
import '../../utils/constants.dart';
import '../../utils/snip_theme.dart';

/// Displays canvas annotations as a front-to-back layer stack with reorder,
/// visibility, lock, delete, and multi-selection alignment controls.
class LayersPanel extends StatelessWidget {
  final List<Annotation> annotations;
  final Set<String> selectedIds;
  final void Function(String id, {bool additive}) onSelectLayer;
  final void Function(int oldBackToFront, int newBackToFront) onReorderLayers;
  final ValueChanged<String> onToggleVisibility;
  final ValueChanged<String> onToggleLock;
  final ValueChanged<String> onDeleteLayer;
  final VoidCallback? onDuplicateSelected;
  final VoidCallback? onDeleteSelected;
  final ValueChanged<AlignmentAxis>? onAlignSelected;
  final ValueChanged<DistributeAxis>? onDistributeSelected;
  final VoidCallback? onClearAll;

  const LayersPanel({
    super.key,
    required this.annotations,
    required this.selectedIds,
    required this.onSelectLayer,
    required this.onReorderLayers,
    required this.onToggleVisibility,
    required this.onToggleLock,
    required this.onDeleteLayer,
    this.onDuplicateSelected,
    this.onDeleteSelected,
    this.onAlignSelected,
    this.onDistributeSelected,
    this.onClearAll,
  });

  /// Converts a front-to-back `ReorderableListView` move into back-to-front
  /// list indices suitable for `removeAt(oldIndex)` + `insert(newIndex, item)`.
  ///
  /// When [alreadyAdjusted] is true (as provided by `onReorderItem`),
  /// [uiNewIndex] is already the post-removal insertion index.
  static ({int oldIndex, int newIndex}) mapUiReorderToBackToFront(
    int length,
    int uiOldIndex,
    int uiNewIndex, {
    bool alreadyAdjusted = false,
  }) {
    var adjustedUiNew = uiNewIndex;
    if (!alreadyAdjusted && adjustedUiNew > uiOldIndex) {
      adjustedUiNew -= 1;
    }
    return (
      oldIndex: length - 1 - uiOldIndex,
      newIndex: length - 1 - adjustedUiNew,
    );
  }

  /// Builds a concise single-line label describing [ann] in the layer list.
  static String labelFor(Annotation ann) {
    switch (ann.tool) {
      case CanvasTool.text:
        final clean = (ann.text ?? '').replaceAll('\n', ' ').trim();
        return clean.isEmpty ? 'Text' : 'Text "$clean"';
      case CanvasTool.stepMarker:
        return 'Step #${ann.stepNumber ?? 1}';
      case CanvasTool.spotlight:
        return 'Spotlight';
      case CanvasTool.magnifier:
        return 'Magnifier ${ann.magnification.toStringAsFixed(1)}x';
      case CanvasTool.blur:
        final mode = switch (ann.blurType) {
          BlurType.gaussian => 'Gaussian',
          BlurType.pixelate => 'Pixelate',
          BlurType.solid => 'Blackout',
        };
        return 'Blur ($mode)';
      case CanvasTool.arrow:
        return 'Arrow';
      case CanvasTool.line:
        return 'Line';
      case CanvasTool.pen:
        return 'Pen';
      case CanvasTool.highlight:
        return 'Highlight';
      case CanvasTool.ruler:
        return 'Ruler';
      case CanvasTool.shape:
        return 'Shape';
      case CanvasTool.imagePatch:
        return 'Cut Patch';
      case CanvasTool.select:
      case CanvasTool.crop:
      case CanvasTool.fill:
      case CanvasTool.colorPicker:
      case CanvasTool.ocr:
        return ann.tool.name;
    }
  }

  /// Picks the icon representing [ann] in the layer list.
  static IconData iconFor(Annotation ann) {
    switch (ann.tool) {
      case CanvasTool.text:
        return Icons.text_fields_rounded;
      case CanvasTool.stepMarker:
        return Icons.pin_drop_rounded;
      case CanvasTool.spotlight:
        return Icons.highlight_rounded;
      case CanvasTool.magnifier:
        return Icons.zoom_in_rounded;
      case CanvasTool.blur:
        return Icons.blur_on_rounded;
      case CanvasTool.arrow:
        return Icons.north_east_rounded;
      case CanvasTool.line:
        return Icons.horizontal_rule_rounded;
      case CanvasTool.pen:
        return Icons.edit_rounded;
      case CanvasTool.highlight:
        return Icons.brush_rounded;
      case CanvasTool.ruler:
        return Icons.straighten_rounded;
      case CanvasTool.shape:
        return ann.shapeKind.icon;
      case CanvasTool.imagePatch:
        return Icons.content_cut_rounded;
      case CanvasTool.select:
      case CanvasTool.crop:
      case CanvasTool.fill:
      case CanvasTool.colorPicker:
      case CanvasTool.ocr:
        return Icons.layers_rounded;
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);

    if (annotations.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.layers_outlined, size: 30, color: t.inkFaint),
              const SizedBox(height: 10),
              Text(
                'No annotations yet',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: t.ink,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                'Draw on the canvas to manage layers, lock items, or reorder.',
                textAlign: TextAlign.center,
                style: TextStyle(color: t.inkMuted, fontSize: 11, height: 1.35),
              ),
            ],
          ),
        ),
      );
    }

    final showMultiSelectStrip = selectedIds.length >= 2;
    final canDistribute = selectedIds.length >= 3;

    return Column(
      children: [
        if (showMultiSelectStrip) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${selectedIds.length} selected',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: t.ink,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                    if (onDuplicateSelected != null)
                      _CompactIconButton(
                        icon: Icons.copy_rounded,
                        tooltip: 'Duplicate Selected',
                        color: t.ink,
                        onPressed: onDuplicateSelected,
                      ),
                    if (onDeleteSelected != null)
                      _CompactIconButton(
                        icon: Icons.delete_outline_rounded,
                        tooltip: 'Delete Selected',
                        color: t.danger,
                        onPressed: onDeleteSelected,
                      ),
                  ],
                ),
                if (onAlignSelected != null ||
                    onDistributeSelected != null) ...[
                  const SizedBox(height: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 3,
                    ),
                    decoration: BoxDecoration(
                      color: t.surfaceRaised,
                      borderRadius: BorderRadius.circular(t.radius),
                      border: Border.all(color: t.border, width: t.hairline),
                    ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        _CompactIconButton(
                          icon: Icons.align_horizontal_left_rounded,
                          tooltip: 'Align Left',
                          color: onAlignSelected != null ? t.ink : t.inkFaint,
                          onPressed: onAlignSelected == null
                              ? null
                              : () => onAlignSelected!(AlignmentAxis.left),
                        ),
                        _CompactIconButton(
                          icon: Icons.align_horizontal_center_rounded,
                          tooltip: 'Align Center Horizontally',
                          color: onAlignSelected != null ? t.ink : t.inkFaint,
                          onPressed: onAlignSelected == null
                              ? null
                              : () => onAlignSelected!(AlignmentAxis.centerH),
                        ),
                        _CompactIconButton(
                          icon: Icons.align_horizontal_right_rounded,
                          tooltip: 'Align Right',
                          color: onAlignSelected != null ? t.ink : t.inkFaint,
                          onPressed: onAlignSelected == null
                              ? null
                              : () => onAlignSelected!(AlignmentAxis.right),
                        ),
                        _CompactIconButton(
                          icon: Icons.align_vertical_top_rounded,
                          tooltip: 'Align Top',
                          color: onAlignSelected != null ? t.ink : t.inkFaint,
                          onPressed: onAlignSelected == null
                              ? null
                              : () => onAlignSelected!(AlignmentAxis.top),
                        ),
                        _CompactIconButton(
                          icon: Icons.align_vertical_center_rounded,
                          tooltip: 'Align Middle Vertically',
                          color: onAlignSelected != null ? t.ink : t.inkFaint,
                          onPressed: onAlignSelected == null
                              ? null
                              : () => onAlignSelected!(AlignmentAxis.middleV),
                        ),
                        _CompactIconButton(
                          icon: Icons.align_vertical_bottom_rounded,
                          tooltip: 'Align Bottom',
                          color: onAlignSelected != null ? t.ink : t.inkFaint,
                          onPressed: onAlignSelected == null
                              ? null
                              : () => onAlignSelected!(AlignmentAxis.bottom),
                        ),
                        Container(width: 1, height: 16, color: t.border),
                        _CompactIconButton(
                          icon: Icons.horizontal_distribute_rounded,
                          tooltip: 'Distribute Horizontally',
                          color: canDistribute && onDistributeSelected != null
                              ? t.ink
                              : t.inkFaint,
                          onPressed:
                              canDistribute && onDistributeSelected != null
                              ? () => onDistributeSelected!(
                                  DistributeAxis.horizontal,
                                )
                              : null,
                        ),
                        _CompactIconButton(
                          icon: Icons.vertical_distribute_rounded,
                          tooltip: 'Distribute Vertically',
                          color: canDistribute && onDistributeSelected != null
                              ? t.ink
                              : t.inkFaint,
                          onPressed:
                              canDistribute && onDistributeSelected != null
                              ? () => onDistributeSelected!(
                                  DistributeAxis.vertical,
                                )
                              : null,
                        ),
                      ],
                    ),
                  ),
                ],
              ],
            ),
          ),
          Divider(color: t.border, height: 1),
        ],
        Expanded(
          child: ReorderableListView.builder(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
            buildDefaultDragHandles: false,
            itemCount: annotations.length,
            onReorderItem: (uiOld, uiNew) {
              final mapped = mapUiReorderToBackToFront(
                annotations.length,
                uiOld,
                uiNew,
                alreadyAdjusted: true,
              );
              if (mapped.oldIndex != mapped.newIndex) {
                onReorderLayers(mapped.oldIndex, mapped.newIndex);
              }
            },
            itemBuilder: (context, index) {
              final ann = annotations[annotations.length - 1 - index];
              final isSelected = selectedIds.contains(ann.id);
              final label = labelFor(ann);

              return Padding(
                key: Key(ann.id),
                padding: const EdgeInsets.only(bottom: 4),
                child: Material(
                  color: Colors.transparent,
                  child: InkWell(
                    key: ValueKey('layer_row_${ann.id}'),
                    borderRadius: BorderRadius.circular(t.radius),
                    onTap: () {
                      final isShift = HardwareKeyboard.instance.isShiftPressed;
                      onSelectLayer(ann.id, additive: isShift);
                    },
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 4,
                        vertical: 4,
                      ),
                      decoration: t.controlDecoration(
                        active: isSelected,
                        exclusive: false,
                        bordered: isSelected,
                      ),
                      child: Row(
                        children: [
                          ReorderableDragStartListener(
                            index: index,
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 2,
                                vertical: 4,
                              ),
                              child: Icon(
                                Icons.drag_indicator_rounded,
                                size: 14,
                                color: t.inkFaint,
                              ),
                            ),
                          ),
                          Icon(
                            iconFor(ann),
                            size: 14,
                            color: ann.isHidden
                                ? t.inkFaint
                                : (isSelected ? t.ink : t.inkMuted),
                          ),
                          const SizedBox(width: 6),
                          Expanded(
                            child: Text(
                              label,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: ann.isHidden ? t.inkFaint : t.ink,
                                fontSize: 11.5,
                                fontWeight: isSelected
                                    ? FontWeight.w600
                                    : FontWeight.w500,
                                decoration: ann.isHidden
                                    ? TextDecoration.lineThrough
                                    : null,
                              ),
                            ),
                          ),
                          _CompactIconButton(
                            icon: ann.isHidden
                                ? Icons.visibility_off_outlined
                                : Icons.visibility_outlined,
                            tooltip: ann.isHidden ? 'Show Layer' : 'Hide Layer',
                            color: ann.isHidden ? t.inkFaint : t.inkMuted,
                            size: 14,
                            onPressed: () => onToggleVisibility(ann.id),
                          ),
                          _CompactIconButton(
                            icon: ann.isLocked
                                ? Icons.lock_rounded
                                : Icons.lock_open_rounded,
                            tooltip: ann.isLocked
                                ? 'Unlock Layer'
                                : 'Lock Layer',
                            color: ann.isLocked ? t.ink : t.inkMuted,
                            size: 14,
                            onPressed: () => onToggleLock(ann.id),
                          ),
                          _CompactIconButton(
                            icon: Icons.close_rounded,
                            tooltip: 'Delete Layer',
                            color: t.inkMuted,
                            size: 14,
                            onPressed: () => onDeleteLayer(ann.id),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
        ),
        if (onClearAll != null) ...[
          Divider(color: t.border, height: 1),
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 8, 10, 10),
            child: SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                icon: Icon(
                  Icons.delete_sweep_outlined,
                  size: 15,
                  color: t.inkMuted,
                ),
                label: Text(
                  'Clear All',
                  style: TextStyle(
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                    color: t.ink,
                  ),
                ),
                style: OutlinedButton.styleFrom(
                  side: BorderSide(color: t.border, width: t.hairline),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(t.radius),
                  ),
                  padding: const EdgeInsets.symmetric(vertical: 8),
                ),
                onPressed: onClearAll,
              ),
            ),
          ),
        ],
      ],
    );
  }
}

class _CompactIconButton extends StatelessWidget {
  final IconData icon;
  final String tooltip;
  final Color color;
  final double size;
  final VoidCallback? onPressed;

  const _CompactIconButton({
    required this.icon,
    required this.tooltip,
    required this.color,
    this.size = 15,
    this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: onPressed,
          borderRadius: BorderRadius.circular(4),
          child: SizedBox(
            width: 24,
            height: 24,
            child: Center(
              child: Icon(icon, size: size, color: color),
            ),
          ),
        ),
      ),
    );
  }
}
