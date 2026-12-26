import 'package:material_ui/material_ui.dart';

import '../../models/canvas_framing.dart';
import '../../models/video_studio_config.dart';
import '../../utils/snip_theme.dart';
import 'backdrop_panel.dart';
import 'video_zoom_track.dart';

// Gene - Dec, 26, 2026: add cam tab and hasWebcamTrack prop to VideoStudioPanel
// enum _VideoStudioTab { backdrop, zoom, keys }
enum _VideoStudioTab { backdrop, zoom, keys, cam }

/// Monochrome right inspector panel for Video Studio Backdrop, Zoom, Keys, and Cam.
class VideoStudioPanel extends StatefulWidget {
  final double width;
  final CanvasFraming framing;
  final ValueChanged<CanvasFraming> onFramingChanged;
  final List<FramingPreset> customPresets;
  final ValueChanged<String>? onSavePreset;
  final ValueChanged<String>? onDeletePreset;
  final bool backdropImageMissing;
  final bool hasWebcamTrack;
  final VideoStudioConfig studioConfig;
  final ValueChanged<VideoStudioConfig> onStudioConfigChanged;
  final int durationMs;
  final int positionMs;
  final String? selectedZoomSegmentId;
  final ValueChanged<String?> onSelectZoomSegment;
  final VoidCallback? onClose;

  // const VideoStudioPanel({
  //   super.key,
  //   this.width = 250.0,
  //   required this.framing,
  //   required this.onFramingChanged,
  //   this.customPresets = const <FramingPreset>[],
  //   this.onSavePreset,
  //   this.onDeletePreset,
  //   this.backdropImageMissing = false,
  //   required this.studioConfig,
  //   required this.onStudioConfigChanged,
  //   required this.durationMs,
  //   required this.positionMs,
  //   required this.selectedZoomSegmentId,
  //   required this.onSelectZoomSegment,
  //   this.onClose,
  // });
  const VideoStudioPanel({
    super.key,
    this.width = 250.0,
    required this.framing,
    required this.onFramingChanged,
    this.customPresets = const <FramingPreset>[],
    this.onSavePreset,
    this.onDeletePreset,
    this.backdropImageMissing = false,
    this.hasWebcamTrack = false,
    required this.studioConfig,
    required this.onStudioConfigChanged,
    required this.durationMs,
    required this.positionMs,
    required this.selectedZoomSegmentId,
    required this.onSelectZoomSegment,
    this.onClose,
  });

  @override
  State<VideoStudioPanel> createState() => _VideoStudioPanelState();
}

class _VideoStudioPanelState extends State<VideoStudioPanel> {
  _VideoStudioTab _activeTab = _VideoStudioTab.backdrop;

  VideoZoomSegment? _selectedSegment() {
    final id = widget.selectedZoomSegmentId;
    if (id == null) return null;
    for (final seg in widget.studioConfig.zoomSegments) {
      if (seg.id == id) return seg;
    }
    return null;
  }

  void _updateSegment(VideoZoomSegment updated) {
    final nextSegments = widget.studioConfig.zoomSegments
        .map((s) => s.id == updated.id ? updated : s)
        .toList(growable: false);
    widget.onStudioConfigChanged(
      widget.studioConfig.copyWith(
        zoomSegments: List<VideoZoomSegment>.unmodifiable(nextSegments),
      ),
    );
  }

  void _deleteSegment(String id) {
    final nextSegments = widget.studioConfig.zoomSegments
        .where((s) => s.id != id)
        .toList(growable: false);
    widget.onStudioConfigChanged(
      widget.studioConfig.copyWith(
        zoomSegments: List<VideoZoomSegment>.unmodifiable(nextSegments),
      ),
    );
    widget.onSelectZoomSegment(null);
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);

    return Container(
      width: widget.width,
      height: double.infinity,
      decoration: BoxDecoration(
        color: t.surface,
        border: Border(left: BorderSide(color: t.border)),
      ),
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(10, 10, 10, 10),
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
                    // Gene - Dec, 26, 2026: expand tab bar to 4 compact tabs (Backdrop, Zoom, Keys, Cam)
                    // child: Row(
                    //   children: [
                    //     Expanded(
                    //       child: _StudioTabButton(
                    //         key: const Key('video-studio-tab-backdrop'),
                    //         label: 'Backdrop',
                    //         isSelected: _activeTab == _VideoStudioTab.backdrop,
                    //         onTap: () => setState(
                    //           () => _activeTab = _VideoStudioTab.backdrop,
                    //         ),
                    //       ),
                    //     ),
                    //     const SizedBox(width: 2),
                    //     Expanded(
                    //       child: _StudioTabButton(
                    //         key: const Key('video-studio-tab-zoom'),
                    //         label: 'Zoom',
                    //         isSelected: _activeTab == _VideoStudioTab.zoom,
                    //         onTap: () => setState(
                    //           () => _activeTab = _VideoStudioTab.zoom,
                    //         ),
                    //       ),
                    //     ),
                    //     const SizedBox(width: 2),
                    //     Expanded(
                    //       child: _StudioTabButton(
                    //         key: const Key('video-studio-tab-keys'),
                    //         label: 'Keys',
                    //         isSelected: _activeTab == _VideoStudioTab.keys,
                    //         onTap: () => setState(
                    //           () => _activeTab = _VideoStudioTab.keys,
                    //         ),
                    //       ),
                    //     ),
                    //   ],
                    // ),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 4,
                          child: _StudioTabButton(
                            key: const Key('video-studio-tab-backdrop'),
                            label: 'Backdrop',
                            isSelected: _activeTab == _VideoStudioTab.backdrop,
                            onTap: () => setState(
                              () => _activeTab = _VideoStudioTab.backdrop,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          flex: 3,
                          child: _StudioTabButton(
                            key: const Key('video-studio-tab-zoom'),
                            label: 'Zoom',
                            isSelected: _activeTab == _VideoStudioTab.zoom,
                            onTap: () => setState(
                              () => _activeTab = _VideoStudioTab.zoom,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          flex: 3,
                          child: _StudioTabButton(
                            key: const Key('video-studio-tab-keys'),
                            label: 'Keys',
                            isSelected: _activeTab == _VideoStudioTab.keys,
                            onTap: () => setState(
                              () => _activeTab = _VideoStudioTab.keys,
                            ),
                          ),
                        ),
                        const SizedBox(width: 2),
                        Expanded(
                          flex: 3,
                          child: _StudioTabButton(
                            key: const Key('video-studio-tab-cam'),
                            label: 'Cam',
                            isSelected: _activeTab == _VideoStudioTab.cam,
                            onTap: () => setState(
                              () => _activeTab = _VideoStudioTab.cam,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                if (widget.onClose != null) ...[
                  const SizedBox(width: 4),
                  IconButton(
                    icon: Icon(
                      Icons.chevron_right_rounded,
                      color: t.inkMuted,
                      size: 20,
                    ),
                    tooltip: 'Hide Video Studio',
                    onPressed: widget.onClose,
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
            child: switch (_activeTab) {
              _VideoStudioTab.backdrop => BackdropPanel(
                framing: widget.framing,
                onFramingChanged: widget.onFramingChanged,
                customPresets: widget.customPresets,
                onSavePreset: widget.onSavePreset,
                onDeletePreset: widget.onDeletePreset,
                backdropImageMissing: widget.backdropImageMissing,
              ),
              _VideoStudioTab.zoom => _buildZoomTab(t),
              _VideoStudioTab.keys => _buildKeysTab(t),
              _VideoStudioTab.cam => _buildCamTab(t),
            },
          ),
        ],
      ),
    );
  }

  Widget _buildZoomTab(SnipTheme t) {
    final config = widget.studioConfig;
    final selected = _selectedSegment();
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
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Auto-Zoom',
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
                  key: const Key('video-studio-auto-zoom-toggle'),
                  value: config.autoZoomEnabled,
                  activeTrackColor: t.activeFill,
                  onChanged: (val) => widget.onStudioConfigChanged(
                    config.copyWith(autoZoomEnabled: val),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(color: t.border, height: 1),
            const SizedBox(height: 12),
            _sliderHeader(
              t,
              'Default Zoom',
              '${config.defaultZoomScale.toStringAsFixed(2)}x',
            ),
            SliderTheme(
              data: sliderTheme,
              child: Slider(
                value: config.defaultZoomScale.clamp(
                  VideoZoomSegment.minZoomScale,
                  VideoZoomSegment.maxZoomScale,
                ),
                min: VideoZoomSegment.minZoomScale,
                max: VideoZoomSegment.maxZoomScale,
                onChanged: (val) => widget.onStudioConfigChanged(
                  config.copyWith(defaultZoomScale: val),
                ),
              ),
            ),
            if (selected != null) ...[
              const SizedBox(height: 10),
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: t.surfaceRaised,
                  borderRadius: BorderRadius.circular(t.radius),
                  border: Border.all(color: t.border, width: t.hairline),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            'Selected Segment',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: t.ink,
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                        Text(
                          '${_formatTimestamp(selected.startMs)} - ${_formatTimestamp(selected.endMs)}',
                          style: TextStyle(
                            color: t.inkMuted,
                            fontSize: 11,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    _sliderHeader(
                      t,
                      'Segment Zoom',
                      '${selected.zoomScale.toStringAsFixed(2)}x',
                    ),
                    SliderTheme(
                      data: sliderTheme,
                      child: Slider(
                        value: selected.zoomScale.clamp(
                          VideoZoomSegment.minZoomScale,
                          VideoZoomSegment.maxZoomScale,
                        ),
                        min: VideoZoomSegment.minZoomScale,
                        max: VideoZoomSegment.maxZoomScale,
                        onChanged: (val) =>
                            _updateSegment(selected.copyWith(zoomScale: val)),
                      ),
                    ),
                    Text(
                      'Click video to move focus',
                      style: TextStyle(color: t.inkMuted, fontSize: 11),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        _ActionChipButton(
                          label: 'Center Focus',
                          theme: t,
                          onTap: () => _updateSegment(
                            selected.copyWith(focusX: 0.5, focusY: 0.5),
                          ),
                        ),
                        _ActionChipButton(
                          key: const Key('video-studio-delete-segment'),
                          label: 'Delete Segment',
                          theme: t,
                          tone: SnipControlTone.danger,
                          onTap: () => _deleteSegment(selected.id),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),
            Wrap(
              spacing: 6,
              runSpacing: 6,
              children: [
                _ActionChipButton(
                  key: const Key('video-studio-add-zoom'),
                  label: '+ Add Zoom',
                  theme: t,
                  onTap: widget.durationMs > 0
                      ? () {
                          final res = VideoZoomTrack.addManualSegment(
                            config,
                            positionMs: widget.positionMs,
                            durationMs: widget.durationMs,
                          );
                          if (res.addedId == null) return;
                          widget.onStudioConfigChanged(res.config);
                          widget.onSelectZoomSegment(res.addedId);
                        }
                      : null,
                ),
                if (config.clickEvents.isNotEmpty)
                  _ActionChipButton(
                    label: 'Regenerate',
                    theme: t,
                    onTap: widget.durationMs > 0
                        ? () {
                            final res = VideoZoomTrack.regenerateAutoSegments(
                              config,
                              durationMs: widget.durationMs,
                            );
                            widget.onStudioConfigChanged(res.config);
                            widget.onSelectZoomSegment(res.firstId);
                          }
                        : null,
                  ),
                if (config.zoomSegments.isNotEmpty)
                  _ActionChipButton(
                    label: 'Clear All',
                    theme: t,
                    onTap: () {
                      widget.onStudioConfigChanged(
                        config.copyWith(
                          zoomSegments: const <VideoZoomSegment>[],
                        ),
                      );
                      widget.onSelectZoomSegment(null);
                    },
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildKeysTab(SnipTheme t) {
    final config = widget.studioConfig;
    final events = config.keystrokeEvents;

    return ColoredBox(
      color: t.surface,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(14),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    'Keystroke HUD',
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
                  key: const Key('video-studio-keys-toggle'),
                  value: config.keystrokeHudEnabled,
                  activeTrackColor: t.activeFill,
                  onChanged: (val) => widget.onStudioConfigChanged(
                    config.copyWith(keystrokeHudEnabled: val),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Divider(color: t.border, height: 1),
            const SizedBox(height: 12),
            Text(
              'HUD POSITION',
              style: TextStyle(
                color: t.inkMuted,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(t.radius),
                border: Border.all(color: t.border, width: t.hairline),
              ),
              child: Row(
                children: [
                  for (final entry in const <(KeystrokeHudPosition, String)>[
                    (KeystrokeHudPosition.bottomLeft, 'Left'),
                    (KeystrokeHudPosition.bottomCenter, 'Center'),
                    (KeystrokeHudPosition.bottomRight, 'Right'),
                  ])
                    Expanded(
                      child: _StudioTabButton(
                        label: entry.$2,
                        isSelected: config.keystrokeHudPosition == entry.$1,
                        onTap: () => widget.onStudioConfigChanged(
                          config.copyWith(keystrokeHudPosition: entry.$1),
                        ),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Text(
              '${events.length} shortcuts recorded',
              style: TextStyle(
                color: t.inkMuted,
                fontSize: 11,
                fontWeight: FontWeight.w600,
              ),
            ),
            const SizedBox(height: 8),
            for (var index = 0; index < events.length; index++) ...[
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                decoration: BoxDecoration(
                  color: t.surfaceRaised,
                  borderRadius: BorderRadius.circular(t.radius),
                  border: Border.all(color: t.border, width: t.hairline),
                ),
                child: Row(
                  children: [
                    Text(
                      _formatTimestamp(events[index].timestampMs),
                      style: TextStyle(
                        color: t.inkMuted,
                        fontSize: 11,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Text(
                        events[index].displayLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: t.ink,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                    IconButton(
                      key: Key('video-studio-delete-key-$index'),
                      icon: Icon(
                        Icons.close_rounded,
                        size: 15,
                        color: t.inkMuted,
                      ),
                      tooltip: 'Remove keystroke',
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(
                        minWidth: 24,
                        minHeight: 24,
                      ),
                      onPressed: () {
                        final next = List<VideoKeystrokeEvent>.from(events)
                          ..removeAt(index);
                        widget.onStudioConfigChanged(
                          config.copyWith(
                            keystrokeEvents:
                                List<VideoKeystrokeEvent>.unmodifiable(next),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  // Gene - Dec, 26, 2026: implement Cam inspector tab for webcam bubble controls
  Widget _buildCamTab(SnipTheme t) {
    if (!widget.hasWebcamTrack) {
      return ColoredBox(
        color: t.surface,
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(14),
          child: Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: t.surfaceRaised,
              borderRadius: BorderRadius.circular(t.radius),
              border: Border.all(color: t.border, width: t.hairline),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.videocam_off_outlined, size: 20, color: t.inkMuted),
                const SizedBox(height: 8),
                Text(
                  'No webcam track on this recording. Enable Webcam PiP before recording to add one.',
                  style: TextStyle(
                    color: t.inkMuted,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ),
      );
    }

    final config = widget.studioConfig;
    final webcam = config.webcam;
    void updateWebcam(WebcamPipConfig nextWebcam) {
      widget.onStudioConfigChanged(config.copyWith(webcam: nextWebcam));
    }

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
          children: [
            _buildToggleRow(
              t,
              switchKey: const Key('video-studio-cam-toggle'),
              label: 'Show Webcam',
              value: webcam.enabled,
              onChanged: (val) => updateWebcam(webcam.copyWith(enabled: val)),
            ),
            const SizedBox(height: 12),
            Divider(color: t.border, height: 1),
            const SizedBox(height: 12),
            Text(
              'SHAPE',
              style: TextStyle(
                color: t.inkMuted,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(t.radius),
                border: Border.all(color: t.border, width: t.hairline),
              ),
              child: Row(
                children: [
                  for (final entry in const <(WebcamShape, String)>[
                    (WebcamShape.circle, 'Circle'),
                    (WebcamShape.roundedRect, 'Rounded'),
                    (WebcamShape.square, 'Square'),
                  ])
                    Expanded(
                      child: _StudioTabButton(
                        key: Key('video-studio-cam-shape-${entry.$1.name}'),
                        label: entry.$2,
                        isSelected: webcam.shape == entry.$1,
                        onTap: () =>
                            updateWebcam(webcam.copyWith(shape: entry.$1)),
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              'CORNER',
              style: TextStyle(
                color: t.inkMuted,
                fontSize: 11,
                fontWeight: FontWeight.bold,
                letterSpacing: 0.8,
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(2),
              decoration: BoxDecoration(
                color: t.surface,
                borderRadius: BorderRadius.circular(t.radius),
                border: Border.all(color: t.border, width: t.hairline),
              ),
              child: Column(
                children: [
                  for (final row in const <List<(WebcamCorner, String)>>[
                    [
                      (WebcamCorner.topLeft, 'Top Left'),
                      (WebcamCorner.topRight, 'Top Right'),
                    ],
                    [
                      (WebcamCorner.bottomLeft, 'Bottom Left'),
                      (WebcamCorner.bottomRight, 'Bottom Right'),
                    ],
                  ]) ...[
                    if (row.first.$1 == WebcamCorner.bottomLeft)
                      const SizedBox(height: 2),
                    Row(
                      children: [
                        for (var i = 0; i < row.length; i++) ...[
                          if (i > 0) const SizedBox(width: 2),
                          Expanded(
                            child: _StudioTabButton(
                              key: Key(
                                'video-studio-cam-corner-${row[i].$1.name}',
                              ),
                              label: row[i].$2,
                              isSelected: webcam.corner == row[i].$1,
                              onTap: () => updateWebcam(
                                webcam.copyWith(corner: row[i].$1),
                              ),
                            ),
                          ),
                        ],
                      ],
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 12),
            _sliderHeader(t, 'Size', '${(webcam.sizeRatio * 100).round()}%'),
            SliderTheme(
              data: sliderTheme,
              child: Slider(
                key: const Key('video-studio-cam-size-slider'),
                value: webcam.sizeRatio.clamp(
                  WebcamPipConfig.minSizeRatio,
                  WebcamPipConfig.maxSizeRatio,
                ),
                min: WebcamPipConfig.minSizeRatio,
                max: WebcamPipConfig.maxSizeRatio,
                onChanged: (val) =>
                    updateWebcam(webcam.copyWith(sizeRatio: val)),
              ),
            ),
            const SizedBox(height: 8),
            Divider(color: t.border, height: 1),
            const SizedBox(height: 8),
            _buildToggleRow(
              t,
              switchKey: const Key('video-studio-cam-mirror'),
              label: 'Mirror Horizontal',
              value: webcam.mirrored,
              onChanged: (val) => updateWebcam(webcam.copyWith(mirrored: val)),
            ),
            _buildToggleRow(
              t,
              switchKey: const Key('video-studio-cam-border'),
              label: 'Border',
              value: webcam.showBorder,
              onChanged: (val) =>
                  updateWebcam(webcam.copyWith(showBorder: val)),
            ),
            _buildToggleRow(
              t,
              switchKey: const Key('video-studio-cam-shrink'),
              label: 'Shrink During Zoom',
              value: webcam.shrinkDuringZoom,
              onChanged: (val) =>
                  updateWebcam(webcam.copyWith(shrinkDuringZoom: val)),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildToggleRow(
    SnipTheme t, {
    required Key switchKey,
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: t.ink,
              fontSize: 12.5,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        Switch(
          key: switchKey,
          value: value,
          activeTrackColor: t.activeFill,
          onChanged: onChanged,
        ),
      ],
    );
  }

  Widget _sliderHeader(SnipTheme t, String label, String valueText) {
    return Row(
      children: [
        Expanded(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: t.ink,
              fontSize: 12,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
        const SizedBox(width: 6),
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

  static String _formatTimestamp(int ms) {
    final totalSeconds = (ms / 1000).floor().clamp(0, 1 << 30);
    final minutes = totalSeconds ~/ 60;
    final seconds = totalSeconds % 60;
    return '$minutes:${seconds.toString().padLeft(2, '0')}';
  }
}

class _StudioTabButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _StudioTabButton({
    super.key,
    required this.label,
    required this.isSelected,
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
          // Gene - Dec, 26, 2026: scale down long tab labels instead of truncating at 250px width
          // child: Text(
          //   label,
          //   maxLines: 1,
          //   overflow: TextOverflow.ellipsis,
          //   style: TextStyle(
          //     color: fg,
          //     fontSize: 10.5,
          //     fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
          //   ),
          // ),
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Text(
              label,
              maxLines: 1,
              style: TextStyle(
                color: fg,
                fontSize: 10.5,
                fontWeight: isSelected ? FontWeight.w700 : FontWeight.w600,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ActionChipButton extends StatelessWidget {
  final String label;
  final SnipTheme theme;
  final SnipControlTone tone;
  final VoidCallback? onTap;

  const _ActionChipButton({
    super.key,
    required this.label,
    required this.theme,
    this.tone = SnipControlTone.neutral,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null;
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(theme.radius),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
          decoration: theme.controlDecoration(
            active: false,
            enabled: enabled,
            tone: tone,
          ),
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: theme.controlForeground(
                active: false,
                enabled: enabled,
                tone: tone,
              ),
              fontSize: 11,
              fontWeight: FontWeight.w600,
            ),
          ),
        ),
      ),
    );
  }
}
