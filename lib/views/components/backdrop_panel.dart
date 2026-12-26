import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;

import '../../models/canvas_framing.dart';
import '../../services/storage_service.dart';
import '../../utils/constants.dart';
import '../../utils/snip_theme.dart';
import '../dialogs/color_picker_dialog.dart';

class BackdropPanel extends StatefulWidget {
  final CanvasFraming framing;
  final ValueChanged<CanvasFraming> onFramingChanged;
  final Color? autoEdgeColor;
  final List<FramingPreset> customPresets;
  final ValueChanged<String>? onSavePreset;
  final ValueChanged<String>? onDeletePreset;
  final bool applyDefaultToNewCaptures;
  final ValueChanged<bool>? onToggleDefaultForNewCaptures;
  final bool backdropImageMissing;

  const BackdropPanel({
    super.key,
    required this.framing,
    required this.onFramingChanged,
    this.autoEdgeColor,
    this.customPresets = const [],
    this.onSavePreset,
    this.onDeletePreset,
    this.applyDefaultToNewCaptures = false,
    this.onToggleDefaultForNewCaptures,
    this.backdropImageMissing = false,
  });

  @override
  State<BackdropPanel> createState() => _BackdropPanelState();
}

class _BackdropPanelState extends State<BackdropPanel> {
  late final TextEditingController _windowTitleController;
  late final FocusNode _windowTitleFocusNode;
  final TextEditingController _presetNameController = TextEditingController();
  bool _isAddingPreset = false;

  @override
  void initState() {
    super.initState();
    _windowTitleController = TextEditingController(
      text: widget.framing.windowTitle,
    );
    _windowTitleFocusNode = FocusNode();
  }

  @override
  void didUpdateWidget(covariant BackdropPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    final incoming = widget.framing.windowTitle;
    if (incoming != _windowTitleController.text &&
        (!_windowTitleFocusNode.hasFocus ||
            incoming != oldWidget.framing.windowTitle)) {
      _windowTitleController.value = TextEditingValue(
        text: incoming,
        selection: TextSelection.collapsed(offset: incoming.length),
      );
    }
  }

  @override
  void dispose() {
    _windowTitleController.dispose();
    _windowTitleFocusNode.dispose();
    _presetNameController.dispose();
    super.dispose();
  }

  Future<void> _pickBackdropImage() async {
    try {
      await StorageService.ensureFilePickerReady();
      final files = await FilePicker.pickFiles(
        type: FileType.image,
        dialogTitle: 'Choose Backdrop Image',
      );
      final pickedPath = files.isNotEmpty ? files.first.path : null;
      if (mounted && pickedPath != null && pickedPath.isNotEmpty) {
        widget.onFramingChanged(
          widget.framing.copyWith(backgroundImagePath: pickedPath),
        );
      }
    } catch (e) {
      debugPrint('SnipSnap pick backdrop image error: $e');
    }
  }

  void _openSolidColorPicker(BuildContext context) {
    showSnipColorPicker(
      context: context,
      title: 'Pick Backdrop Color',
      initialColor: widget.framing.solidColor,
      onColorChanged: (color) {
        widget.onFramingChanged(widget.framing.copyWith(solidColor: color));
      },
    );
  }

  void _submitPresetName() {
    final name = _presetNameController.text.trim();
    if (name.isEmpty) return;
    widget.onSavePreset?.call(name);
    _presetNameController.clear();
    setState(() => _isAddingPreset = false);
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final f = widget.framing;
    final sliderTheme = SliderThemeData(
      activeTrackColor: t.ink,
      inactiveTrackColor: t.border,
      thumbColor: t.ink,
      trackHeight: 3,
    );

    return ColoredBox(
      color: t.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            _buildHeaderRow(t, f),
            const SizedBox(height: 12),
            Divider(color: t.border, height: 1),
            const SizedBox(height: 12),
            _buildPresetsSection(t, f),
            const SizedBox(height: 14),
            _buildBackdropSourceSection(t, f),
            const SizedBox(height: 14),
            _buildLayoutSection(t, f, sliderTheme),
            const SizedBox(height: 14),
            _buildCardAndChromeSection(t, f, sliderTheme),
            const SizedBox(height: 12),
            Divider(color: t.border, height: 1),
            const SizedBox(height: 10),
            _buildFooterRow(t),
          ],
        ),
      ),
    );
  }

  Widget _buildHeaderRow(SnipTheme t, CanvasFraming f) {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Enable Backdrop',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: t.ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Switch(
          value: f.enabled,
          activeTrackColor: t.activeFill,
          onChanged: (val) => widget.onFramingChanged(f.copyWith(enabled: val)),
        ),
        const SizedBox(width: 2),
        Tooltip(
          message: 'Reset Backdrop',
          child: IconButton(
            icon: Icon(Icons.restart_alt_rounded, size: 18, color: t.inkMuted),
            padding: EdgeInsets.zero,
            constraints: const BoxConstraints(minWidth: 28, minHeight: 28),
            onPressed: () =>
                widget.onFramingChanged(CanvasFraming(enabled: f.enabled)),
          ),
        ),
      ],
    );
  }

  Widget _buildPresetsSection(SnipTheme t, CanvasFraming f) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            _sectionLabel(t, 'PRESETS'),
            const Spacer(),
            if (widget.onSavePreset != null)
              InkWell(
                borderRadius: BorderRadius.circular(t.radius),
                onTap: () => setState(() => _isAddingPreset = !_isAddingPreset),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: t.controlDecoration(
                    active: _isAddingPreset,
                    exclusive: false,
                  ),
                  child: Text(
                    '+ Save',
                    style: TextStyle(
                      color: t.controlForeground(
                        active: _isAddingPreset,
                        exclusive: false,
                      ),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
          ],
        ),
        if (_isAddingPreset) ...[
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: TextField(
                  key: const ValueKey('backdrop_preset_name_field'),
                  controller: _presetNameController,
                  autofocus: true,
                  style: TextStyle(color: t.ink, fontSize: 12),
                  onSubmitted: (_) => _submitPresetName(),
                  decoration: InputDecoration(
                    hintText: 'Preset name',
                    hintStyle: TextStyle(color: t.inkFaint, fontSize: 12),
                    isDense: true,
                    filled: true,
                    fillColor: t.surfaceRaised,
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 8,
                      vertical: 7,
                    ),
                    enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(t.radius),
                      borderSide: BorderSide(color: t.border),
                    ),
                    focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(t.radius),
                      borderSide: BorderSide(color: t.borderStrong, width: 1.5),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              IconButton(
                key: const ValueKey('backdrop_preset_confirm'),
                icon: Icon(Icons.check_rounded, size: 16, color: t.ink),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                tooltip: 'Save Preset',
                onPressed: _submitPresetName,
              ),
              IconButton(
                icon: Icon(Icons.close_rounded, size: 16, color: t.inkMuted),
                padding: EdgeInsets.zero,
                constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
                tooltip: 'Cancel',
                onPressed: () {
                  _presetNameController.clear();
                  setState(() => _isAddingPreset = false);
                },
              ),
            ],
          ),
        ],
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final preset in kBuiltInFramingPresets)
              _buildPresetChip(t, f, preset, isCustom: false),
            for (final preset in widget.customPresets)
              _buildPresetChip(t, f, preset, isCustom: true),
          ],
        ),
      ],
    );
  }

  Widget _buildPresetChip(
    SnipTheme t,
    CanvasFraming current,
    FramingPreset preset, {
    required bool isCustom,
  }) {
    final isSelected = current == preset.framing.copyWith(enabled: true);
    final fg = t.controlForeground(active: isSelected, exclusive: false);

    // Gene - Dec, 26, 2026: cap preset chip width and ellipsize long names so they fit inside the 250px drawer
    // return Container(
    //   decoration: t.controlDecoration(active: isSelected, exclusive: false),
    //   child: Row(
    //     mainAxisSize: MainAxisSize.min,
    //     children: [
    //       InkWell(
    //         borderRadius: BorderRadius.circular(t.radius),
    //         onTap: () =>
    //             widget.onFramingChanged(preset.framing.copyWith(enabled: true)),
    //         child: Padding(
    //           padding: EdgeInsets.fromLTRB(8, 5, isCustom ? 4 : 8, 5),
    //           child: Text(
    //             preset.name,
    //             style: TextStyle(
    //               color: fg,
    //               fontSize: 11,
    //               fontWeight: FontWeight.w600,
    //             ),
    //           ),
    //         ),
    //       ),
    return Container(
      constraints: const BoxConstraints(maxWidth: 214),
      decoration: t.controlDecoration(active: isSelected, exclusive: false),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Flexible(
            child: InkWell(
              borderRadius: BorderRadius.circular(t.radius),
              onTap: () => widget.onFramingChanged(
                preset.framing.copyWith(enabled: true),
              ),
              child: Padding(
                padding: EdgeInsets.fromLTRB(8, 5, isCustom ? 4 : 8, 5),
                child: ConstrainedBox(
                  constraints: BoxConstraints(maxWidth: isCustom ? 176 : 206),
                  child: Text(
                    preset.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: fg,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ),
            ),
          ),
          if (isCustom && widget.onDeletePreset != null)
            Tooltip(
              message: 'Delete ${preset.name}',
              child: InkWell(
                borderRadius: BorderRadius.circular(t.radius),
                onTap: () => widget.onDeletePreset!(preset.id),
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(2, 5, 6, 5),
                  child: Icon(Icons.close_rounded, size: 12, color: t.inkMuted),
                ),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildBackdropSourceSection(SnipTheme t, CanvasFraming f) {
    const kinds = <(FramingBackdropKind, String)>[
      (FramingBackdropKind.gradient, 'Gradient'),
      (FramingBackdropKind.mesh, 'Mesh'),
      (FramingBackdropKind.solid, 'Solid'),
      (FramingBackdropKind.image, 'Image'),
      (FramingBackdropKind.transparent, 'Clear'),
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(t, 'BACKDROP SOURCE'),
        const SizedBox(height: 8),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final entry in kinds)
              _buildChoiceButton(
                t: t,
                label: entry.$2,
                selected: f.backdropKind == entry.$1,
                onTap: () =>
                    widget.onFramingChanged(f.copyWith(backdropKind: entry.$1)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        if (f.backdropKind == FramingBackdropKind.gradient ||
            f.backdropKind == FramingBackdropKind.mesh)
          _buildBackdropSwatchGrid(t, f),
        if (f.backdropKind == FramingBackdropKind.solid)
          _buildSolidSection(t, f),
        if (f.backdropKind == FramingBackdropKind.image)
          _buildImageSection(t, f),
      ],
    );
  }

  Widget _buildBackdropSwatchGrid(SnipTheme t, CanvasFraming f) {
    return GridView.count(
      crossAxisCount: 4,
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      children: [
        for (final spec in kFramingBackdrops) _buildGradientSwatch(t, f, spec),
      ],
    );
  }

  Widget _buildGradientSwatch(
    SnipTheme t,
    CanvasFraming f,
    FramingBackdropSpec spec,
  ) {
    final isSelected = f.presetBackdropId == spec.id;
    final ring = t.ringOnGradient(spec.previewStops);

    return Tooltip(
      message: spec.name,
      child: GestureDetector(
        onTap: () =>
            widget.onFramingChanged(f.copyWith(presetBackdropId: spec.id)),
        child: Container(
          key: ValueKey('backdrop_swatch_${spec.id}'),
          decoration: BoxDecoration(
            color: f.backdropKind == FramingBackdropKind.mesh
                ? spec.meshBaseColor
                : null,
            gradient: f.backdropKind == FramingBackdropKind.mesh
                ? LinearGradient(
                    colors: spec.previewStops,
                    begin: Alignment.topRight,
                    end: Alignment.bottomLeft,
                  )
                : spec.linearGradient,
            borderRadius: BorderRadius.circular(t.radius),
            border: Border.all(
              color: isSelected ? ring : t.border,
              width: isSelected ? 2.0 : t.hairline,
            ),
          ),
          child: isSelected
              ? Icon(Icons.check_rounded, size: 16, color: ring)
              : null,
        ),
      ),
    );
  }

  Widget _buildSolidSection(SnipTheme t, CanvasFraming f) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          spacing: 7,
          runSpacing: 7,
          children: [
            for (final color in AppColors.palette)
              _buildSolidSwatch(
                t: t,
                color: color,
                isSelected: f.solidColor.toARGB32() == color.toARGB32(),
                onTap: () =>
                    widget.onFramingChanged(f.copyWith(solidColor: color)),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            if (widget.autoEdgeColor != null)
              _buildChoiceButton(
                t: t,
                label: 'Auto',
                selected:
                    f.solidColor.toARGB32() == widget.autoEdgeColor!.toARGB32(),
                onTap: () => widget.onFramingChanged(
                  f.copyWith(solidColor: widget.autoEdgeColor!),
                ),
              ),
            Tooltip(
              message: 'Custom Backdrop Color',
              child: InkWell(
                borderRadius: BorderRadius.circular(t.radius),
                onTap: () => _openSolidColorPicker(context),
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 5,
                  ),
                  decoration: t.controlDecoration(active: false),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(
                        width: 12,
                        height: 12,
                        decoration: BoxDecoration(
                          color: f.solidColor,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: t.border,
                            width: t.hairline,
                          ),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Text(
                        'Custom',
                        style: TextStyle(
                          color: t.ink,
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildSolidSwatch({
    required SnipTheme t,
    required Color color,
    required bool isSelected,
    required VoidCallback onTap,
  }) {
    final ring = t.ringOn(color, backdrop: t.surface);
    return GestureDetector(
      onTap: onTap,
      child: Container(
        width: 26,
        height: 26,
        decoration: BoxDecoration(
          color: color,
          shape: BoxShape.circle,
          border: Border.all(
            color: isSelected ? ring : t.border,
            width: isSelected ? 2.0 : t.hairline,
          ),
        ),
        child: isSelected
            ? Icon(Icons.check_rounded, size: 14, color: ring)
            : null,
      ),
    );
  }

  Widget _buildImageSection(SnipTheme t, CanvasFraming f) {
    final hasPath =
        f.backgroundImagePath != null && f.backgroundImagePath!.isNotEmpty;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: double.infinity,
          child: OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: t.ink,
              side: BorderSide(color: t.border),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(t.radius),
              ),
            ),
            onPressed: _pickBackdropImage,
            icon: Icon(Icons.image_outlined, size: 16, color: t.ink),
            label: const Text(
              'Choose Image…',
              style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600),
            ),
          ),
        ),
        if (hasPath) ...[
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
            decoration: BoxDecoration(
              color: t.surfaceRaised,
              borderRadius: BorderRadius.circular(t.radius),
              border: Border.all(color: t.border),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    p.basename(f.backgroundImagePath!),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: t.ink, fontSize: 11),
                  ),
                ),
                const SizedBox(width: 4),
                InkWell(
                  key: const ValueKey('backdrop_clear_image'),
                  borderRadius: BorderRadius.circular(t.radius),
                  onTap: () => widget.onFramingChanged(
                    f.copyWith(backgroundImagePath: null),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 4,
                      vertical: 2,
                    ),
                    child: Text(
                      'Clear',
                      style: TextStyle(
                        color: t.inkMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
        if (widget.backdropImageMissing) ...[
          const SizedBox(height: 6),
          Text(
            'Image not found; using fallback gradient',
            style: TextStyle(color: t.inkMuted, fontSize: 11),
          ),
        ],
      ],
    );
  }

  Widget _buildLayoutSection(
    SnipTheme t,
    CanvasFraming f,
    SliderThemeData sliderTheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(t, 'LAYOUT'),
        const SizedBox(height: 8),
        Text(
          'Aspect Ratio',
          style: TextStyle(
            color: t.inkMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final ratio in FramingAspectRatio.values)
              _buildChoiceButton(
                t: t,
                label: ratio.label,
                selected: f.aspectRatio == ratio,
                onTap: () =>
                    widget.onFramingChanged(f.copyWith(aspectRatio: ratio)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _sliderHeader(t, 'Padding', '${f.padding.round()}px'),
        SliderTheme(
          data: sliderTheme,
          child: Slider(
            value: f.padding,
            min: CanvasFraming.minPadding,
            max: CanvasFraming.maxPadding,
            onChanged: (v) => widget.onFramingChanged(f.copyWith(padding: v)),
          ),
        ),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final val in const [0.0, 32.0, 64.0, 96.0])
              _buildChoiceButton(
                t: t,
                label: '${val.round()}',
                selected: (f.padding - val).abs() < 0.5,
                onTap: () => widget.onFramingChanged(f.copyWith(padding: val)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _sliderHeader(t, 'Inset', '${f.inset.round()}px'),
        SliderTheme(
          data: sliderTheme,
          child: Slider(
            value: f.inset,
            min: CanvasFraming.minInset,
            max: CanvasFraming.maxInset,
            onChanged: (v) => widget.onFramingChanged(f.copyWith(inset: v)),
          ),
        ),
      ],
    );
  }

  Widget _buildCardAndChromeSection(
    SnipTheme t,
    CanvasFraming f,
    SliderThemeData sliderTheme,
  ) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        _sectionLabel(t, 'CARD & CHROME'),
        const SizedBox(height: 8),
        _sliderHeader(t, 'Corner Radius', '${f.cornerRadius.round()}px'),
        SliderTheme(
          data: sliderTheme,
          child: Slider(
            value: f.cornerRadius,
            min: CanvasFraming.minCornerRadius,
            max: CanvasFraming.maxCornerRadius,
            onChanged: (v) =>
                widget.onFramingChanged(f.copyWith(cornerRadius: v)),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Shadow',
          style: TextStyle(
            color: t.inkMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final preset in FramingShadowPreset.values)
              _buildChoiceButton(
                t: t,
                label: preset.label,
                selected: f.shadowPreset == preset,
                onTap: () =>
                    widget.onFramingChanged(f.copyWith(shadowPreset: preset)),
              ),
          ],
        ),
        const SizedBox(height: 10),
        _sliderHeader(
          t,
          'Rim Border',
          '${f.rimBorderWidth.toStringAsFixed(1)}px',
        ),
        SliderTheme(
          data: sliderTheme,
          child: Slider(
            value: f.rimBorderWidth,
            min: CanvasFraming.minRimBorderWidth,
            max: CanvasFraming.maxRimBorderWidth,
            divisions: 4,
            onChanged: (v) =>
                widget.onFramingChanged(f.copyWith(rimBorderWidth: v)),
          ),
        ),
        const SizedBox(height: 6),
        Text(
          'Window Chrome',
          style: TextStyle(
            color: t.inkMuted,
            fontSize: 11,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 6),
        Wrap(
          spacing: 5,
          runSpacing: 5,
          children: [
            for (final chrome in FramingWindowChrome.values)
              _buildChoiceButton(
                t: t,
                label: chrome.label,
                selected: f.windowChrome == chrome,
                onTap: () =>
                    widget.onFramingChanged(f.copyWith(windowChrome: chrome)),
              ),
          ],
        ),
        if (f.windowChrome.isVisible) ...[
          const SizedBox(height: 10),
          Text(
            'Window Title',
            style: TextStyle(
              color: t.inkMuted,
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 6),
          TextField(
            key: const ValueKey('backdrop_window_title_field'),
            controller: _windowTitleController,
            focusNode: _windowTitleFocusNode,
            style: TextStyle(color: t.ink, fontSize: 12),
            onChanged: (val) =>
                widget.onFramingChanged(f.copyWith(windowTitle: val)),
            decoration: InputDecoration(
              hintText: 'Optional title',
              hintStyle: TextStyle(color: t.inkFaint, fontSize: 12),
              isDense: true,
              filled: true,
              fillColor: t.surfaceRaised,
              contentPadding: const EdgeInsets.symmetric(
                horizontal: 8,
                vertical: 8,
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(t.radius),
                borderSide: BorderSide(color: t.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(t.radius),
                borderSide: BorderSide(color: t.borderStrong, width: 1.5),
              ),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFooterRow(SnipTheme t) {
    return Row(
      children: [
        Expanded(
          child: Text(
            'Apply to new captures',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: t.ink,
              fontSize: 12,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Switch(
          key: const ValueKey('backdrop_apply_default_switch'),
          value: widget.applyDefaultToNewCaptures,
          activeTrackColor: t.activeFill,
          onChanged: widget.onToggleDefaultForNewCaptures,
        ),
      ],
    );
  }

  Widget _sectionLabel(SnipTheme t, String text) {
    return Text(
      text,
      style: TextStyle(
        color: t.inkMuted,
        fontSize: 11,
        fontWeight: FontWeight.bold,
        letterSpacing: 0.8,
      ),
    );
  }

  Widget _sliderHeader(SnipTheme t, String label, String valueText) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: TextStyle(
            color: t.ink,
            fontSize: 12,
            fontWeight: FontWeight.w600,
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
          decoration: BoxDecoration(
            color: t.surfaceRaised,
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: t.border),
          ),
          child: Text(
            valueText,
            style: TextStyle(
              color: t.ink,
              fontSize: 11,
              fontWeight: FontWeight.bold,
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildChoiceButton({
    required SnipTheme t,
    required String label,
    required bool selected,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(t.radius),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: t.controlDecoration(active: selected, exclusive: true),
          child: Text(
            label,
            style: TextStyle(
              color: t.controlForeground(active: selected, exclusive: true),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
