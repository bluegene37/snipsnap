import 'dart:io';
import 'dart:math' as math;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../models/capture_item.dart';
import '../../services/batch_export_service.dart';
import '../../services/capture_service.dart';
import '../../services/storage_service.dart';
import '../../utils/snip_theme.dart';
import 'save_as_dialog.dart';

typedef BatchExportRunner =
    Future<BatchExportResult> Function({
      required List<CaptureItem> items,
      required BatchExportOptions options,
      required Size editorCanvasSize,
      void Function(int completed, int total)? onProgress,
      bool Function()? isCancelled,
    });

class BatchExportDialog extends StatefulWidget {
  final List<CaptureItem> items;
  final Size editorCanvasSize;
  final BatchExportMode initialMode;
  final ValueChanged<String>? onRevealPath;
  final String? initialOutputDirectory;
  final BatchExportRunner? exportRunner;

  const BatchExportDialog({
    super.key,
    required this.items,
    required this.editorCanvasSize,
    this.initialMode = BatchExportMode.multiPagePdf,
    this.onRevealPath,
    this.initialOutputDirectory,
    this.exportRunner,
  });

  @override
  State<BatchExportDialog> createState() => _BatchExportDialogState();
}

class _BatchExportDialogState extends State<BatchExportDialog> {
  late final TextEditingController _pdfNameController;
  late final FocusNode _pdfNameFocusNode;

  late BatchExportMode _mode;
  SaveFormat _folderFormat = SaveFormat.png;
  double _jpgQuality = 90;
  PdfPageSize _pdfPageSize = PdfPageSize.fitImage;
  PdfMargin _pdfMargin = PdfMargin.none;
  bool _includeAnnotations = true;
  bool _includeFraming = true;

  String _selectedLocationKey = 'downloads';
  String? _customFolderPath;
  String _customFolderDisplay = '';

  bool _isExporting = false;
  int _completed = 0;
  int _total = 0;
  bool _cancelled = false;
  BatchExportResult? _result;

  int get _exportableImageCount => widget.items.where((i) => !i.isVideo).length;
  int get _skippedVideosCount => widget.items.where((i) => i.isVideo).length;

  @override
  void initState() {
    super.initState();
    _mode = widget.initialMode;
    _pdfNameController = TextEditingController(text: 'snipsnap_export');
    _pdfNameFocusNode = FocusNode();

    final initialDir = widget.initialOutputDirectory;
    if (initialDir != null && initialDir.isNotEmpty) {
      _selectedLocationKey = 'custom';
      _customFolderPath = initialDir;
      final base = p.basename(initialDir);
      _customFolderDisplay = base.isNotEmpty ? base : initialDir;
    }
    _total = _exportableImageCount;
  }

  @override
  void dispose() {
    _pdfNameController.dispose();
    _pdfNameFocusNode.dispose();
    super.dispose();
  }

  Future<void> _pickCustomFolder() async {
    try {
      await StorageService.ensureFilePickerReady();
      final selectedUri = await FilePicker.pickDirectory(
        dialogTitle: 'Select Batch Export Folder',
      );
      final selectedDir = selectedUri?.toFilePath();
      if (mounted && selectedDir != null && selectedDir.isNotEmpty) {
        final base = p.basename(selectedDir);
        setState(() {
          _selectedLocationKey = 'custom';
          _customFolderPath = selectedDir;
          _customFolderDisplay = base.isNotEmpty ? base : selectedDir;
        });
      }
    } catch (e) {
      debugPrint('SnipSnap batch pick custom folder error: $e');
    }
  }

  Future<String> _resolveOutputDirectory() async {
    if (_selectedLocationKey == 'custom' &&
        _customFolderPath != null &&
        _customFolderPath!.isNotEmpty) {
      return _customFolderPath!;
    }

    if (_selectedLocationKey == 'desktop') {
      final knownDesktop = await CaptureService().getKnownDesktopPath();
      if (knownDesktop != null && knownDesktop.isNotEmpty) {
        return knownDesktop;
      }
      final home =
          Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
      if (home != null && home.isNotEmpty) {
        return p.join(home, 'Desktop');
      }
    } else if (_selectedLocationKey == 'pictures') {
      final home =
          Platform.environment['HOME'] ?? Platform.environment['USERPROFILE'];
      if (home != null && home.isNotEmpty) {
        return p.join(home, 'Pictures');
      }
    }

    final fallback =
        await getDownloadsDirectory() ??
        await getApplicationDocumentsDirectory();
    return fallback.path;
  }

  Future<void> _startExport() async {
    final imageCount = _exportableImageCount;
    if (_isExporting || imageCount == 0) return;

    setState(() {
      _isExporting = true;
      _cancelled = false;
      _result = null;
      _completed = 0;
      _total = imageCount;
    });

    // Gene - Dec, 26, 2026: catch errors from directory lookup or runner so the progress screen doesn't get stuck
    // Old implementation:
    // final outputDir = await _resolveOutputDirectory();
    // if (!mounted) return;
    //
    // final rawName = _pdfNameController.text.trim();
    // final pdfName = rawName.isEmpty ? 'snipsnap_export' : rawName;
    // final options = BatchExportOptions(
    //   mode: _mode,
    //   format: _folderFormat,
    //   jpgQuality: _jpgQuality.round(),
    //   includeAnnotations: _includeAnnotations,
    //   includeFraming: _includeFraming,
    //   pdfPageSize: _pdfPageSize,
    //   pdfMargin: _pdfMargin,
    //   outputDirectory: outputDir,
    //   pdfFileName: pdfName,
    // );
    //
    // final runner = widget.exportRunner ?? BatchExportService.exportCaptures;
    // final result = await runner(
    //   items: widget.items,
    //   options: options,
    //   editorCanvasSize: widget.editorCanvasSize,
    //   onProgress: (completed, total) {
    //     if (mounted) {
    //       setState(() {
    //         _completed = completed;
    //         _total = total;
    //       });
    //     }
    //   },
    //   isCancelled: () => _cancelled,
    // );
    //
    // if (!mounted) return;
    // setState(() {
    //   _isExporting = false;
    //   _result = result;
    // });
    try {
      final outputDir = await _resolveOutputDirectory();
      if (!mounted) return;

      final rawName = _pdfNameController.text.trim();
      final pdfName = rawName.isEmpty ? 'snipsnap_export' : rawName;
      final options = BatchExportOptions(
        mode: _mode,
        format: _folderFormat,
        jpgQuality: _jpgQuality.round(),
        includeAnnotations: _includeAnnotations,
        includeFraming: _includeFraming,
        pdfPageSize: _pdfPageSize,
        pdfMargin: _pdfMargin,
        outputDirectory: outputDir,
        pdfFileName: pdfName,
      );

      final runner = widget.exportRunner ?? BatchExportService.exportCaptures;
      final result = await runner(
        items: widget.items,
        options: options,
        editorCanvasSize: widget.editorCanvasSize,
        onProgress: (completed, total) {
          if (mounted) {
            setState(() {
              _completed = completed;
              _total = total;
            });
          }
        },
        isCancelled: () => _cancelled,
      );

      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _result = result;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isExporting = false;
        _result = BatchExportResult(
          exportedPaths: const [],
          skippedCount: _skippedVideosCount,
          cancelled: false,
          errorMessage: 'Export failed: $e',
        );
      });
    }
  }

  String _successSummary(BatchExportResult result) {
    final paths = result.exportedPaths;
    if (_mode == BatchExportMode.multiPagePdf && paths.isNotEmpty) {
      // Gene - Dec, 26, 2026: subtract skipped captures so PDF summary shows rendered page count
      // final pageCount = _total > 0 ? _total : _exportableImageCount;
      final pageCount = math.max(0, widget.items.length - result.skippedCount);
      final pageLabel = pageCount == 1 ? 'page' : 'pages';
      return 'Saved $pageCount $pageLabel to ${p.basename(paths.first)}';
    }
    final count = paths.length;
    final imageLabel = count == 1 ? 'image' : 'images';
    return 'Exported $count $imageLabel';
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final imageCount = _exportableImageCount;
    final skippedVideos = _skippedVideosCount;
    final result = _result;
    final isCompleteSuccess = result != null && result.isSuccess;

    return AlertDialog(
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: t.border),
      ),
      contentPadding: EdgeInsets.zero,
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            // Header
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
              child: Row(
                children: [
                  Icon(Icons.download_rounded, color: t.ink, size: 20),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Batch Export',
                          style: TextStyle(
                            color: t.ink,
                            fontSize: 16,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          imageCount == 1
                              ? '1 image selected'
                              : '$imageCount images selected',
                          style: TextStyle(color: t.inkMuted, fontSize: 12),
                        ),
                        if (skippedVideos > 0) ...[
                          const SizedBox(height: 2),
                          Text(
                            '$skippedVideos video(s) will be skipped',
                            style: TextStyle(color: t.inkFaint, fontSize: 11),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Divider(height: 1, color: t.border),

            Flexible(
              child: SingleChildScrollView(
                child: isCompleteSuccess
                    ? _buildSuccessBody(t, result)
                    : (_isExporting
                          ? _buildProgressBody(t)
                          : _buildOptionsBody(t, result)),
              ),
            ),

            Divider(height: 1, color: t.border),
            _buildFooter(t, imageCount: imageCount, result: result),
          ],
        ),
      ),
    );
  }

  Widget _buildProgressBody(SnipTheme t) {
    final progressValue = _total > 0
        ? (_completed / _total).clamp(0.0, 1.0)
        : null;
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Exporting $_completed / $_total...',
            style: TextStyle(
              color: t.ink,
              fontSize: 13,
              fontWeight: FontWeight.w600,
            ),
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: progressValue,
              color: t.ink,
              backgroundColor: t.border,
              minHeight: 6,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildSuccessBody(SnipTheme t, BatchExportResult result) {
    return Padding(
      padding: const EdgeInsets.all(20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.check_circle_outline_rounded, color: t.ink, size: 20),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  _successSummary(result),
                  style: TextStyle(
                    color: t.ink,
                    fontSize: 14,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
          if (result.exportedPaths.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text(
              result.exportedPaths.first,
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(color: t.inkMuted, fontSize: 11),
            ),
          ],
        ],
      ),
    );
  }

  Widget _buildOptionsBody(SnipTheme t, BatchExportResult? result) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (result != null) ...[
          Padding(
            padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                color: t.surfaceRaised,
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: result.cancelled ? t.border : t.danger,
                ),
              ),
              child: Text(
                result.cancelled
                    ? 'Export cancelled.'
                    : (result.errorMessage ?? 'Export failed.'),
                style: TextStyle(
                  color: result.cancelled ? t.inkMuted : t.danger,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
          ),
        ],

        // Mode & Destination
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: _ModeTile(
                      label: 'Multi-Page PDF',
                      subtitle: 'Single document',
                      isSelected: _mode == BatchExportMode.multiPagePdf,
                      onTap: () =>
                          setState(() => _mode = BatchExportMode.multiPagePdf),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: _ModeTile(
                      label: 'Export to Folder',
                      subtitle: 'Individual images',
                      isSelected: _mode == BatchExportMode.folderImages,
                      onTap: () =>
                          setState(() => _mode = BatchExportMode.folderImages),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Destination folder selector
              _buildFormRow(
                label: 'Where:',
                textColor: t.inkMuted,
                child: Row(
                  children: [
                    Expanded(
                      child: Container(
                        height: 34,
                        padding: const EdgeInsets.symmetric(horizontal: 10),
                        decoration: BoxDecoration(
                          color: t.surfaceRaised,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: t.border),
                        ),
                        child: DropdownButtonHideUnderline(
                          child: DropdownButton<String>(
                            value: _selectedLocationKey,
                            isExpanded: true,
                            icon: Icon(
                              Icons.unfold_more_rounded,
                              size: 16,
                              color: t.inkMuted,
                            ),
                            dropdownColor: t.surfaceRaised,
                            style: TextStyle(color: t.ink, fontSize: 13),
                            items: [
                              DropdownMenuItem(
                                value: 'downloads',
                                child: Text(
                                  'Downloads',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: t.ink),
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'desktop',
                                child: Text(
                                  'Desktop',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: t.ink),
                                ),
                              ),
                              DropdownMenuItem(
                                value: 'pictures',
                                child: Text(
                                  'Pictures',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: t.ink),
                                ),
                              ),
                              if (_customFolderPath != null)
                                DropdownMenuItem(
                                  value: 'custom',
                                  child: Text(
                                    _customFolderDisplay,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(color: t.ink),
                                  ),
                                ),
                              DropdownMenuItem(
                                value: 'pick_custom',
                                child: Text(
                                  'Custom...',
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(color: t.inkMuted),
                                ),
                              ),
                            ],
                            onChanged: (val) {
                              if (val == 'pick_custom') {
                                _pickCustomFolder();
                              } else if (val != null) {
                                setState(() => _selectedLocationKey = val);
                              }
                            },
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 6),
                    IconButton(
                      style: IconButton.styleFrom(
                        backgroundColor: t.surfaceRaised,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(6),
                          side: BorderSide(color: t.border),
                        ),
                        padding: const EdgeInsets.all(8),
                        minimumSize: const Size(34, 34),
                      ),
                      icon: Icon(
                        Icons.folder_open_rounded,
                        size: 16,
                        color: t.ink,
                      ),
                      tooltip: 'Custom...',
                      onPressed: _pickCustomFolder,
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 12),

              if (_mode == BatchExportMode.multiPagePdf) ...[
                _buildFormRow(
                  label: 'Filename:',
                  textColor: t.inkMuted,
                  child: TextField(
                    controller: _pdfNameController,
                    focusNode: _pdfNameFocusNode,
                    style: TextStyle(color: t.ink, fontSize: 13),
                    decoration: InputDecoration(
                      isDense: true,
                      filled: true,
                      fillColor: t.surfaceRaised,
                      suffixText: '.pdf',
                      suffixStyle: TextStyle(color: t.inkMuted, fontSize: 12),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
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
                  ),
                ),
                const SizedBox(height: 14),
                Row(
                  children: [
                    Text(
                      'Page Size:',
                      style: TextStyle(
                        color: t.inkMuted,
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: Wrap(
                          spacing: 6,
                          runSpacing: 4,
                          alignment: WrapAlignment.end,
                          children:
                              [
                                (PdfPageSize.fitImage, 'Match Image'),
                                (PdfPageSize.a4, 'A4 Paper'),
                                (PdfPageSize.letter, 'US Letter'),
                              ].map((entry) {
                                final isSelected = _pdfPageSize == entry.$1;
                                return ChoiceChip(
                                  label: Text(
                                    entry.$2,
                                    style: TextStyle(
                                      fontSize: 11,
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
                                  onSelected: (sel) {
                                    if (sel) {
                                      setState(() => _pdfPageSize = entry.$1);
                                    }
                                  },
                                );
                              }).toList(),
                        ),
                      ),
                    ),
                  ],
                ),
                if (_pdfPageSize != PdfPageSize.fitImage) ...[
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Text(
                        'Margins:',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: Wrap(
                            spacing: 6,
                            runSpacing: 4,
                            alignment: WrapAlignment.end,
                            children:
                                [
                                  (PdfMargin.none, 'None'),
                                  (PdfMargin.standard, 'Standard'),
                                ].map((entry) {
                                  final isSelected = _pdfMargin == entry.$1;
                                  return ChoiceChip(
                                    label: Text(
                                      entry.$2,
                                      style: TextStyle(
                                        fontSize: 11,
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
                                      color: isSelected
                                          ? t.activeFill
                                          : t.border,
                                    ),
                                    showCheckmark: false,
                                    onSelected: (sel) {
                                      if (sel) {
                                        setState(() => _pdfMargin = entry.$1);
                                      }
                                    },
                                  );
                                }).toList(),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ] else ...[
                Text(
                  'Image Format:',
                  style: TextStyle(
                    color: t.inkMuted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 8),
                Row(
                  children: [
                    Expanded(
                      child: _ModeTile(
                        label: 'PNG (.png)',
                        subtitle: 'Lossless quality',
                        isSelected: _folderFormat == SaveFormat.png,
                        onTap: () =>
                            setState(() => _folderFormat = SaveFormat.png),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: _ModeTile(
                        label: 'JPEG (.jpg)',
                        subtitle: 'Smaller file size',
                        isSelected: _folderFormat == SaveFormat.jpg,
                        onTap: () =>
                            setState(() => _folderFormat = SaveFormat.jpg),
                      ),
                    ),
                  ],
                ),
                if (_folderFormat == SaveFormat.jpg) ...[
                  const SizedBox(height: 14),
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(
                        'JPEG Quality:',
                        style: TextStyle(
                          color: t.inkMuted,
                          fontSize: 13,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      Text(
                        '${_jpgQuality.round()}%',
                        style: TextStyle(
                          color: t.ink,
                          fontWeight: FontWeight.bold,
                          fontSize: 13,
                        ),
                      ),
                    ],
                  ),
                  Slider(
                    value: _jpgQuality,
                    min: 30,
                    max: 100,
                    divisions: 14,
                    activeColor: t.ink,
                    inactiveColor: t.border,
                    onChanged: (val) => setState(() => _jpgQuality = val),
                  ),
                ],
              ],
            ],
          ),
        ),

        Divider(height: 1, color: t.border),

        // Shared switches
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 20, 6),
          child: Column(
            children: [
              _buildSwitchRow(
                t,
                label: 'Include Annotations',
                value: _includeAnnotations,
                onChanged: (v) => setState(() => _includeAnnotations = v),
              ),
              _buildSwitchRow(
                t,
                label: 'Include Live Backdrop',
                value: _includeFraming,
                onChanged: (v) => setState(() => _includeFraming = v),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildSwitchRow(
    SnipTheme t, {
    required String label,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return InkWell(
      borderRadius: BorderRadius.circular(6),
      onTap: () => onChanged(!value),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 1),
        child: Row(
          children: [
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: t.ink,
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                ),
              ),
            ),
            Switch(
              value: value,
              materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
              activeTrackColor: t.activeFill,
              onChanged: onChanged,
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildFooter(
    SnipTheme t, {
    required int imageCount,
    required BatchExportResult? result,
  }) {
    if (_isExporting) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            // Gene - Dec, 26, 2026: disable cancel button after first tap and show Cancelling...
            // Old implementation:
            // OutlinedButton(
            //   style: OutlinedButton.styleFrom(
            //     foregroundColor: t.ink,
            //     side: BorderSide(color: t.border),
            //     padding: const EdgeInsets.symmetric(
            //       horizontal: 16,
            //       vertical: 10,
            //     ),
            //     shape: RoundedRectangleBorder(
            //       borderRadius: BorderRadius.circular(8),
            //     ),
            //   ),
            //   onPressed: () => setState(() => _cancelled = true),
            //   child: const Text(
            //     'Cancel Export',
            //     style: TextStyle(fontSize: 13),
            //   ),
            // ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(
                foregroundColor: t.ink,
                disabledForegroundColor: t.inkFaint,
                side: BorderSide(color: t.border),
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 10,
                ),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              onPressed: _cancelled
                  ? null
                  : () => setState(() => _cancelled = true),
              child: Text(
                _cancelled ? 'Cancelling...' : 'Cancel Export',
                style: const TextStyle(fontSize: 13),
              ),
            ),
          ],
        ),
      );
    }

    if (result != null && result.isSuccess) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            if (result.exportedPaths.isNotEmpty) ...[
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
                onPressed: () =>
                    widget.onRevealPath?.call(result.exportedPaths.first),
                child: const Text(
                  'Reveal in Folder',
                  style: TextStyle(fontSize: 13),
                ),
              ),
              const SizedBox(width: 10),
            ],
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
              onPressed: () => Navigator.pop(context),
              child: const Text(
                'Done',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
              ),
            ),
          ],
        ),
      );
    }

    final primaryLabel = result != null ? 'Try Again' : 'Export';
    final closeLabel = result != null ? 'Close' : 'Cancel';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 14),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: t.ink,
              side: BorderSide(color: t.border),
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
            ),
            onPressed: () => Navigator.pop(context),
            child: Text(closeLabel, style: const TextStyle(fontSize: 13)),
          ),
          const SizedBox(width: 10),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: t.activeFill,
              foregroundColor: t.onActive,
              disabledBackgroundColor: t.selectedFill,
              disabledForegroundColor: t.inkFaint,
              padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(8),
              ),
              elevation: 0,
            ),
            onPressed: imageCount > 0 ? _startExport : null,
            child: Text(
              primaryLabel,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildFormRow({
    required String label,
    required Color textColor,
    required Widget child,
  }) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        SizedBox(
          width: 72,
          child: Text(
            label,
            style: TextStyle(
              color: textColor,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        Expanded(child: child),
      ],
    );
  }
}

class _ModeTile extends StatelessWidget {
  final String label;
  final String subtitle;
  final bool isSelected;
  final VoidCallback onTap;

  const _ModeTile({
    required this.label,
    required this.subtitle,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final decoration = t.controlDecoration(
      active: isSelected,
      exclusive: true,
      radius: 10,
    );
    final titleColor = t.controlForeground(active: isSelected, exclusive: true);
    final subColor = t.controlForeground(
      active: isSelected,
      exclusive: true,
      dim: true,
    );

    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.all(10),
          decoration: decoration,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                style: TextStyle(
                  color: titleColor,
                  fontSize: 13,
                  fontWeight: FontWeight.bold,
                ),
              ),
              const SizedBox(height: 2),
              Text(subtitle, style: TextStyle(color: subColor, fontSize: 11)),
            ],
          ),
        ),
      ),
    );
  }
}
