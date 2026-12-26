import 'package:material_ui/material_ui.dart';

import '../../utils/snip_theme.dart';

// Gene - Dec, 26, 2026: add layers tab to InspectorPanel
// enum InspectorTab { style, backdrop }
enum InspectorTab { style, backdrop, layers }

class InspectorPanel extends StatelessWidget {
  final InspectorTab activeTab;
  final ValueChanged<InspectorTab> onTabChanged;
  final bool isBackdropEnabled;
  final Widget styleChild;
  final Widget backdropChild;
  final Widget? layersChild;
  final int layerCount;
  final VoidCallback? onCloseDrawer;

  // Old:
  // const InspectorPanel({
  //   super.key,
  //   required this.activeTab,
  //   required this.onTabChanged,
  //   this.isBackdropEnabled = false,
  //   required this.styleChild,
  //   required this.backdropChild,
  //   this.onCloseDrawer,
  // });
  const InspectorPanel({
    super.key,
    required this.activeTab,
    required this.onTabChanged,
    this.isBackdropEnabled = false,
    required this.styleChild,
    required this.backdropChild,
    this.layersChild,
    this.layerCount = 0,
    this.onCloseDrawer,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final hasLayersTab = layersChild != null;
    final tabFontSize = hasLayersTab ? 10.5 : 12.0;

    return Container(
      width: 250,
      height: double.infinity,
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(left: BorderSide(color: t.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(
              hasLayersTab ? 10 : 12,
              10,
              hasLayersTab ? 10 : 12,
              10,
            ),
            child: Row(
              children: [
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: BoxDecoration(
                      color: t.surface,
                      borderRadius: BorderRadius.circular(t.radius),
                      border: Border.all(color: t.border, width: t.hairline),
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: _SegmentedTabButton(
                            label: 'Style',
                            fontSize: tabFontSize,
                            isSelected: activeTab == InspectorTab.style,
                            showDot: false,
                            onTap: () => onTabChanged(InspectorTab.style),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: _SegmentedTabButton(
                            label: 'Backdrop',
                            fontSize: tabFontSize,
                            dotGap: hasLayersTab ? 3 : 5,
                            dotSize: hasLayersTab ? 5 : 6,
                            isSelected: activeTab == InspectorTab.backdrop,
                            showDot: isBackdropEnabled,
                            dotKey: const ValueKey('inspector_backdrop_dot'),
                            onTap: () => onTabChanged(InspectorTab.backdrop),
                          ),
                        ),
                        if (hasLayersTab) ...[
                          const SizedBox(width: 2),
                          Expanded(
                            child: _SegmentedTabButton(
                              label: layerCount > 0
                                  ? 'Layers ($layerCount)'
                                  : 'Layers',
                              fontSize: tabFontSize,
                              isSelected: activeTab == InspectorTab.layers,
                              showDot: false,
                              onTap: () => onTabChanged(InspectorTab.layers),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
                if (onCloseDrawer != null) ...[
                  SizedBox(width: hasLayersTab ? 4 : 6),
                  IconButton(
                    icon: Icon(
                      Icons.chevron_right_rounded,
                      color: t.inkMuted,
                      size: 20,
                    ),
                    tooltip: 'Hide Properties Drawer',
                    onPressed: onCloseDrawer,
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                  ),
                ],
              ],
            ),
          ),
          Divider(color: t.border, height: 1),
          // Gene - Dec, 26, 2026: route activeTab to style, backdrop, or layers body
          // Old:
          // Expanded(
          //   child: activeTab == InspectorTab.style ? styleChild : backdropChild,
          // ),
          Expanded(
            child: switch (activeTab) {
              InspectorTab.style => styleChild,
              InspectorTab.backdrop => backdropChild,
              InspectorTab.layers => layersChild ?? styleChild,
            },
          ),
        ],
      ),
    );
  }
}

class _SegmentedTabButton extends StatelessWidget {
  final String label;
  final double fontSize;
  final double dotGap;
  final double dotSize;
  final bool isSelected;
  final bool showDot;
  final Key? dotKey;
  final VoidCallback onTap;

  const _SegmentedTabButton({
    required this.label,
    this.fontSize = 12,
    this.dotGap = 5,
    this.dotSize = 6,
    required this.isSelected,
    required this.showDot,
    this.dotKey,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final fg = isSelected ? t.onActive : t.inkMuted;

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(t.radius - 2),
        child: Container(
          height: 28,
          padding: const EdgeInsets.symmetric(horizontal: 2),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: isSelected ? t.activeFill : Colors.transparent,
            borderRadius: BorderRadius.circular(t.radius - 2),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: fontSize,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
              if (showDot) ...[
                SizedBox(width: dotGap),
                Container(
                  key: dotKey,
                  width: dotSize,
                  height: dotSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: isSelected ? t.onActive : t.ink,
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
