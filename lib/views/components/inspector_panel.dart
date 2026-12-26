import 'package:material_ui/material_ui.dart';

import '../../utils/snip_theme.dart';

enum InspectorTab { style, backdrop }

class InspectorPanel extends StatelessWidget {
  final InspectorTab activeTab;
  final ValueChanged<InspectorTab> onTabChanged;
  final bool isBackdropEnabled;
  final Widget styleChild;
  final Widget backdropChild;
  final VoidCallback? onCloseDrawer;

  const InspectorPanel({
    super.key,
    required this.activeTab,
    required this.onTabChanged,
    this.isBackdropEnabled = false,
    required this.styleChild,
    required this.backdropChild,
    this.onCloseDrawer,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);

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
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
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
                            isSelected: activeTab == InspectorTab.style,
                            showDot: false,
                            onTap: () => onTabChanged(InspectorTab.style),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          child: _SegmentedTabButton(
                            label: 'Backdrop',
                            isSelected: activeTab == InspectorTab.backdrop,
                            showDot: isBackdropEnabled,
                            dotKey: const ValueKey('inspector_backdrop_dot'),
                            onTap: () => onTabChanged(InspectorTab.backdrop),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (onCloseDrawer != null) ...[
                  const SizedBox(width: 6),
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
          Expanded(
            child: activeTab == InspectorTab.style ? styleChild : backdropChild,
          ),
        ],
      ),
    );
  }
}

class _SegmentedTabButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final bool showDot;
  final Key? dotKey;
  final VoidCallback onTap;

  const _SegmentedTabButton({
    required this.label,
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
                    fontSize: 12,
                    fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
                  ),
                ),
              ),
              if (showDot) ...[
                const SizedBox(width: 5),
                Container(
                  key: dotKey,
                  width: 6,
                  height: 6,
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
