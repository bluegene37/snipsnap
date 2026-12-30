// Gene - Nov, 25, 2026: Added CaptureHistoryDialog to browse all/older captures grouped by calendar date or jump to the Captures folder.
// Gene - Dec, 26, 2026: add async, services, batch export, OCR indexer, FTS search, and tag dialog imports
import 'dart:async';
import 'dart:io';
import 'dart:math' as math;
// Gene - Dec, 20, 2026: switch from deprecated flutter/material.dart to material_ui for Flutter 3.50
// import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import '../../models/capture_item.dart';
import '../../services/batch_export_service.dart';
import '../../services/database_service.dart';
import '../../services/ocr_indexer_service.dart';
import '../../services/storage_service.dart';
import '../../utils/capture_date_group.dart';
import '../../utils/capture_tags.dart';
import '../../utils/image_eviction.dart';
import '../../utils/snip_theme.dart';
import '../gallery_sidebar.dart' show GalleryMediaFilter;
import 'tag_editor_dialog.dart';

typedef ArchiveHistoryPageLoader =
    Future<({List<CaptureItem> items, int dbCount, bool hasMore})> Function({
      DateTime? before,
      required int limit,
      required int offset,
    });

class CaptureHistoryDialog extends StatefulWidget {
  final DateTime recentCutoff;
  final int olderCount;
  final CaptureItem? activeItem;
  final int imageRevision;
  final ValueChanged<CaptureItem> onSelectItem;
  final Future<void> Function(CaptureItem) onDeleteItem;
  // Gene - Nov, 27, 2026: Added optional onInsertItemOnCanvas callback to insert archived images onto the active canvas.
  final ValueChanged<CaptureItem>? onInsertItemOnCanvas;
  final VoidCallback? onOpenLibraryLocation;
  final ValueChanged<CaptureItem>? onRevealItemInFolder;
  final ArchiveHistoryPageLoader? loadPage;

  // Gene - Dec, 26, 2026: optional callbacks and loaders for smart library search, indexing, and batch actions
  final String initialQuery;
  final ValueChanged<CaptureItem>? onToggleFavorite;
  // Gene - Dec, 26, 2026: allow async onEditTags callbacks so the dialog can refresh after tag edits finish
  // final ValueChanged<CaptureItem>? onEditTags;
  final FutureOr<void> Function(CaptureItem)? onEditTags;
  final Future<void> Function(
    List<String> ids, {
    bool? isFavorite,
    List<String> addTags,
    List<String> removeTags,
  })?
  onBatchUpdateMetadata;
  final Future<void> Function(List<CaptureItem> items)? onBatchDelete;
  final void Function(List<CaptureItem> items, BatchExportMode mode)?
  onBatchExport;
  final Future<void> Function(
    void Function(OcrIndexProgress progress) onProgress,
    bool Function() isCancelled,
  )?
  onIndexOlderCaptures;
  final int unindexedImageCount;
  final bool autoIndexNewCaptures;
  final ValueChanged<bool>? onToggleAutoIndexNewCaptures;
  final Future<({List<CaptureSearchHit> hits, bool hasMore})> Function({
    required String query,
    required bool favoritesOnly,
    String? tag,
    String? mediaType,
    DateTime? before,
    required int limit,
    required int offset,
  })?
  searchLoader;
  final Future<List<({String tag, int count})>> Function()? tagsLoader;

  @visibleForTesting
  final DateTime? nowOverride;

  // Gene - Dec, 26, 2026: accept optional smart library parameters while keeping existing defaults
  // const CaptureHistoryDialog({
  //   super.key,
  //   required this.recentCutoff,
  //   required this.olderCount,
  //   this.activeItem,
  //   this.imageRevision = 0,
  //   required this.onSelectItem,
  //   required this.onDeleteItem,
  //   // Gene - Nov, 27, 2026: Accept optional onInsertItemOnCanvas callback.
  //   this.onInsertItemOnCanvas,
  //   this.onOpenLibraryLocation,
  //   this.onRevealItemInFolder,
  //   this.loadPage,
  //   this.nowOverride,
  // });
  const CaptureHistoryDialog({
    super.key,
    required this.recentCutoff,
    required this.olderCount,
    this.activeItem,
    this.imageRevision = 0,
    required this.onSelectItem,
    required this.onDeleteItem,
    // Gene - Nov, 27, 2026: Accept optional onInsertItemOnCanvas callback.
    this.onInsertItemOnCanvas,
    this.onOpenLibraryLocation,
    this.onRevealItemInFolder,
    this.loadPage,
    this.initialQuery = '',
    this.onToggleFavorite,
    this.onEditTags,
    this.onBatchUpdateMetadata,
    this.onBatchDelete,
    this.onBatchExport,
    this.onIndexOlderCaptures,
    this.unindexedImageCount = 0,
    this.autoIndexNewCaptures = true,
    this.onToggleAutoIndexNewCaptures,
    this.searchLoader,
    this.tagsLoader,
    this.nowOverride,
  });

  @override
  State<CaptureHistoryDialog> createState() => _CaptureHistoryDialogState();
}

class _CaptureHistoryDialogState extends State<CaptureHistoryDialog> {
  static const int _pageSize = 60;

  final ScrollController _scrollController = ScrollController();
  final TextEditingController _searchController = TextEditingController();
  final Map<String, bool> _fileExistsCache = <String, bool>{};
  final Set<String> _collapsedDayKeys = <String>{};
  final List<CaptureItem> _items = <CaptureItem>[];
  // Gene - Dec, 26, 2026: smart library state for OCR snippets, tag filters, indexing, and multi-select
  final Map<String, String?> _ocrSnippets = <String, String?>{};
  final Set<String> _selectedIds = <String>{};

  late bool _showOlderOnly;
  GalleryMediaFilter _mediaFilter = GalleryMediaFilter.all;
  bool _favoritesOnly = false;
  String? _selectedTag;
  String _searchQuery = '';
  int _dbOffset = 0;
  bool _hasMore = true;
  bool _isLoading = false;
  int _loadGeneration = 0;
  List<({String tag, int count})> _availableTags = const [];
  Timer? _searchDebounceTimer;
  bool _isSelecting = false;
  bool _isBatchBusy = false;
  // Gene - Dec, 26, 2026: prevent overlapping single-card tag edits while a tag dialog is open
  bool _isEditingCardTags = false;
  bool _isIndexingOcr = false;
  bool _indexCancelled = false;
  OcrIndexProgress? _indexProgress;
  late int _unindexedImageCount;
  late bool _autoIndexNewCaptures;

  bool get _usesSearchLoader =>
      widget.loadPage == null || widget.searchLoader != null;

  // Gene - Dec, 26, 2026: initialize query, scope, indexing counters, and tag list
  // @override
  // void initState() {
  //   super.initState();
  //   _showOlderOnly = widget.olderCount > 0;
  //   _scrollController.addListener(_onScroll);
  //   _loadNextPage(reset: true);
  // }
  @override
  void initState() {
    super.initState();
    _searchController.text = widget.initialQuery;
    _searchQuery = widget.initialQuery;
    _showOlderOnly = widget.initialQuery.trim().isNotEmpty
        ? false
        : widget.olderCount > 0;
    _unindexedImageCount = widget.unindexedImageCount;
    _autoIndexNewCaptures = widget.autoIndexNewCaptures;
    _scrollController.addListener(_onScroll);
    _loadNextPage(reset: true);
    _loadAvailableTags();
  }

  @override
  void didUpdateWidget(covariant CaptureHistoryDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_isIndexingOcr &&
        oldWidget.unindexedImageCount != widget.unindexedImageCount) {
      _unindexedImageCount = widget.unindexedImageCount;
    }
    if (oldWidget.autoIndexNewCaptures != widget.autoIndexNewCaptures) {
      _autoIndexNewCaptures = widget.autoIndexNewCaptures;
    }
  }

  // Gene - Dec, 26, 2026: cancel debounce timer and mark indexing cancelled on dispose
  // @override
  // void dispose() {
  //   _scrollController.removeListener(_onScroll);
  //   _scrollController.dispose();
  //   _searchController.dispose();
  //   super.dispose();
  // }
  @override
  void dispose() {
    _searchDebounceTimer?.cancel();
    _searchDebounceTimer = null;
    _indexCancelled = true;
    _scrollController.removeListener(_onScroll);
    _scrollController.dispose();
    _searchController.dispose();
    super.dispose();
  }

  void _onScroll() {
    if (!_scrollController.hasClients || _isLoading || !_hasMore) return;
    final pos = _scrollController.position;
    if (pos.maxScrollExtent > 0 && pos.pixels >= pos.maxScrollExtent - 250) {
      _loadNextPage();
    }
  }

  Future<void> _loadAvailableTags() async {
    final loader =
        widget.tagsLoader ??
        (widget.loadPage == null
            ? DatabaseService.listDistinctTagsWithCounts
            : null);
    if (loader == null) return;
    try {
      final tags = await loader();
      if (!mounted) return;
      setState(() {
        _availableTags = tags;
      });
    } catch (e) {
      debugPrint('SnipSnap tags load error: $e');
    }
  }

  List<({String tag, int count})> get _effectiveTags {
    if (widget.tagsLoader != null || widget.loadPage == null) {
      return _availableTags;
    }
    final counts = <String, int>{};
    for (final item in _items) {
      for (final tag in item.tags) {
        counts[tag] = (counts[tag] ?? 0) + 1;
      }
    }
    final derived = [
      for (final entry in counts.entries) (tag: entry.key, count: entry.value),
    ];
    derived.sort((a, b) {
      final countDiff = b.count.compareTo(a.count);
      if (countDiff != 0) return countDiff;
      return a.tag.compareTo(b.tag);
    });
    return derived;
  }

  // Gene - Dec, 26, 2026: route queries through FTS searchLoader when available, preserving legacy loadPage path
  // Future<void> _loadNextPage({bool reset = false}) async {
  //   if (!reset && (_isLoading || !_hasMore)) return;
  //   final generation = reset ? ++_loadGeneration : _loadGeneration;
  //   final offset = reset ? 0 : _dbOffset;
  //   setState(() {
  //     if (reset) {
  //       _items.clear();
  //       _dbOffset = 0;
  //       _hasMore = true;
  //     }
  //     _isLoading = true;
  //   });
  //
  //   final loader = widget.loadPage ?? StorageService.loadArchiveHistoryPage;
  //   final page = await loader(
  //     before: _showOlderOnly ? widget.recentCutoff : null,
  //     limit: _pageSize,
  //     offset: offset,
  //   );
  //   if (!mounted || generation != _loadGeneration) return;
  //
  //   final existingIds = _items.map((c) => c.id).toSet();
  //   final fresh = page.items.where((c) => !existingIds.contains(c.id)).toList();
  //
  //   setState(() {
  //     _items.addAll(fresh);
  //     _dbOffset = offset + page.dbCount;
  //     _hasMore = page.hasMore;
  //     _isLoading = false;
  //   });
  // }
  Future<void> _loadNextPage({bool reset = false}) async {
    if (!reset && (_isLoading || !_hasMore)) return;
    final generation = reset ? ++_loadGeneration : _loadGeneration;
    final offset = reset ? 0 : _dbOffset;
    setState(() {
      if (reset) {
        _items.clear();
        _ocrSnippets.clear();
        _selectedIds.clear();
        _isSelecting = false;
        _dbOffset = 0;
        _hasMore = true;
      }
      _isLoading = true;
    });

    try {
      if (_usesSearchLoader) {
        final loader = widget.searchLoader ?? DatabaseService.searchCaptures;
        final mediaType = switch (_mediaFilter) {
          GalleryMediaFilter.all => null,
          GalleryMediaFilter.images => 'image',
          GalleryMediaFilter.videos => 'video',
        };
        final result = await loader(
          query: _searchQuery,
          favoritesOnly: _favoritesOnly,
          tag: _selectedTag,
          mediaType: mediaType,
          before: _showOlderOnly ? widget.recentCutoff : null,
          limit: _pageSize,
          offset: offset,
        );
        if (!mounted || generation != _loadGeneration) return;

        final existingIds = _items.map((c) => c.id).toSet();
        final freshItems = <CaptureItem>[];
        for (final hit in result.hits) {
          _ocrSnippets[hit.item.id] = hit.ocrSnippet;
          if (existingIds.add(hit.item.id)) {
            freshItems.add(hit.item);
          }
        }

        setState(() {
          _items.addAll(freshItems);
          _dbOffset = offset + result.hits.length;
          _hasMore = result.hasMore;
          _isLoading = false;
        });
        return;
      }

      final loader = widget.loadPage ?? StorageService.loadArchiveHistoryPage;
      final page = await loader(
        before: _showOlderOnly ? widget.recentCutoff : null,
        limit: _pageSize,
        offset: offset,
      );
      if (!mounted || generation != _loadGeneration) return;

      final existingIds = _items.map((c) => c.id).toSet();
      final fresh = page.items
          .where((c) => !existingIds.contains(c.id))
          .toList();

      setState(() {
        _items.addAll(fresh);
        _dbOffset = offset + page.dbCount;
        _hasMore = page.hasMore;
        _isLoading = false;
      });
    } catch (e) {
      debugPrint('SnipSnap archive load error: $e');
      if (mounted && generation == _loadGeneration) {
        setState(() {
          _isLoading = false;
        });
      }
    }
  }

  bool _cachedFileExists(String? path) {
    if (path == null || path.isEmpty) return false;
    return _fileExistsCache.putIfAbsent(path, () => File(path).existsSync());
  }

  // Gene - Dec, 26, 2026: support favorites, tags, and OCR text in legacy in-memory filter path
  // List<CaptureItem> get _visibleItems {
  //   final query = _searchQuery.trim().toLowerCase();
  //   return _items.where((item) {
  //     final matchesMedia = switch (_mediaFilter) {
  //       GalleryMediaFilter.all => true,
  //       GalleryMediaFilter.images => !item.isVideo,
  //       GalleryMediaFilter.videos => item.isVideo,
  //     };
  //     if (!matchesMedia) return false;
  //     if (query.isEmpty) return true;
  //     if (item.title.toLowerCase().contains(query)) return true;
  //     final day = calendarDay(item.createdAt);
  //     final longLabel = formatDateGroupLongLabel(
  //       day,
  //       now: widget.nowOverride,
  //     ).toLowerCase();
  //     final key = formatDateGroupKey(day);
  //     return longLabel.contains(query) || key.contains(query);
  //   }).toList();
  // }
  List<CaptureItem> get _visibleItems {
    if (_usesSearchLoader) {
      return _items;
    }
    final query = _searchQuery.trim().toLowerCase();
    return _items.where((item) {
      final matchesMedia = switch (_mediaFilter) {
        GalleryMediaFilter.all => true,
        GalleryMediaFilter.images => !item.isVideo,
        GalleryMediaFilter.videos => item.isVideo,
      };
      if (!matchesMedia) return false;
      if (_favoritesOnly && !item.isFavorite) return false;
      if (_selectedTag != null && !item.tags.contains(_selectedTag)) {
        return false;
      }
      if (query.isEmpty) return true;
      if (item.title.toLowerCase().contains(query)) return true;
      for (final tag in item.tags) {
        final lowerTag = tag.toLowerCase();
        if (lowerTag.contains(query) || '#$lowerTag'.contains(query)) {
          return true;
        }
      }
      if ((item.ocrText ?? '').toLowerCase().contains(query)) return true;
      final day = calendarDay(item.createdAt);
      final longLabel = formatDateGroupLongLabel(
        day,
        now: widget.nowOverride,
      ).toLowerCase();
      final key = formatDateGroupKey(day);
      return longLabel.contains(query) || key.contains(query);
    }).toList();
  }

  String _formatTime(DateTime date) {
    final hour = date.hour.toString().padLeft(2, '0');
    final minute = date.minute.toString().padLeft(2, '0');
    final second = date.second.toString().padLeft(2, '0');
    return '$hour:$minute:$second';
  }

  String _formatDurationBadge(int durationMs) {
    final secs = (durationMs / 1000).round().clamp(0, 359999);
    final mins = secs ~/ 60;
    final rem = (secs % 60).toString().padLeft(2, '0');
    return '$mins:$rem';
  }

  // Gene - Dec, 26, 2026: drop deleted item from selection and snippet cache
  // Future<void> _handleDelete(CaptureItem item) async {
  //   await widget.onDeleteItem(item);
  //   if (!mounted) return;
  //   setState(() {
  //     _items.removeWhere((c) => c.id == item.id);
  //   });
  // }
  Future<void> _handleDelete(CaptureItem item) async {
    await widget.onDeleteItem(item);
    if (!mounted) return;
    setState(() {
      _items.removeWhere((c) => c.id == item.id);
      _selectedIds.remove(item.id);
      _ocrSnippets.remove(item.id);
    });
  }

  void _toggleItemFavorite(CaptureItem item) {
    final nextFav = !item.isFavorite;
    setState(() {
      final idx = _items.indexWhere((c) => c.id == item.id);
      if (idx != -1) {
        _items[idx] = _items[idx].copyWith(isFavorite: nextFav);
      }
    });
    widget.onToggleFavorite?.call(item);
  }

  Future<void> _runOcrIndexing() async {
    if (_isIndexingOcr || widget.onIndexOlderCaptures == null) return;
    setState(() {
      _isIndexingOcr = true;
      _indexCancelled = false;
      _indexProgress = OcrIndexProgress(
        processed: 0,
        total: _unindexedImageCount,
        indexed: 0,
        failed: 0,
        isRunning: true,
      );
    });
    try {
      await widget.onIndexOlderCaptures!((progress) {
        if (!mounted) return;
        setState(() {
          _indexProgress = progress;
        });
      }, () => _indexCancelled);
    } finally {
      if (mounted) {
        final indexed = _indexProgress?.indexed ?? 0;
        setState(() {
          _isIndexingOcr = false;
          _indexCancelled = false;
          _unindexedImageCount = math.max(0, _unindexedImageCount - indexed);
        });
        if (_usesSearchLoader) {
          unawaited(_loadNextPage(reset: true));
          unawaited(_loadAvailableTags());
        }
      }
    }
  }

  Future<void> _handleEditCardTags(CaptureItem item) async {
    if (_isBatchBusy || _isEditingCardTags || widget.onEditTags == null) {
      return;
    }
    _isEditingCardTags = true;
    try {
      await Future<void>.sync(() => widget.onEditTags!(item));
      if (!mounted) return;
      if (widget.loadPage == null && widget.searchLoader == null) {
        final refreshed = await DatabaseService.loadCaptureByIdFromDb(item.id);
        if (!mounted) return;
        if (refreshed != null) {
          setState(() {
            final idx = _items.indexWhere((c) => c.id == item.id);
            if (idx != -1) {
              _items[idx] = refreshed;
            }
          });
        }
        unawaited(_loadAvailableTags());
      } else {
        unawaited(_loadNextPage(reset: true));
        unawaited(_loadAvailableTags());
      }
    } finally {
      _isEditingCardTags = false;
    }
  }

  Future<void> _handleBatchTag(List<CaptureItem> selectedItems) async {
    if (_isBatchBusy || selectedItems.isEmpty) return;
    final existingTags = CaptureTags.rankSuggestions([
      for (final item in selectedItems) item.tags,
    ]);
    final suggestionLists = <List<String>>[
      [for (final entry in _effectiveTags) entry.tag],
      for (final item in _items) item.tags,
    ];
    final suggestions = CaptureTags.rankSuggestions(suggestionLists);

    await showDialog<void>(
      context: context,
      builder: (_) => TagEditorDialog.batch(
        itemCount: selectedItems.length,
        existingTags: existingTags,
        suggestions: suggestions,
        onApply: (delta) async {
          if (_isBatchBusy) return;
          final ids = selectedItems.map((i) => i.id).toList();
          setState(() => _isBatchBusy = true);
          try {
            if (widget.onBatchUpdateMetadata != null) {
              await widget.onBatchUpdateMetadata!(
                ids,
                addTags: delta.addTags,
                removeTags: delta.removeTags,
              );
            }
            if (!mounted) return;
            final removeSet = delta.removeTags.toSet();
            final idSet = ids.toSet();
            setState(() {
              for (var i = 0; i < _items.length; i++) {
                if (!idSet.contains(_items[i].id)) continue;
                final nextTags = [
                  for (final t in _items[i].tags)
                    if (!removeSet.contains(t)) t,
                ];
                for (final addTag in delta.addTags) {
                  if (!nextTags.contains(addTag)) {
                    nextTags.add(addTag);
                  }
                }
                _items[i] = _items[i].copyWith(tags: nextTags);
              }
            });
            unawaited(_loadAvailableTags());
          } catch (e) {
            debugPrint('SnipSnap batch tag error: $e');
          } finally {
            if (mounted) {
              setState(() => _isBatchBusy = false);
            }
          }
        },
      ),
    );
  }

  Future<void> _handleBatchStar(List<CaptureItem> selectedItems) async {
    if (_isBatchBusy || selectedItems.isEmpty) return;
    final nextFavorite = !selectedItems.every((i) => i.isFavorite);
    final ids = selectedItems.map((i) => i.id).toList();
    final idSet = ids.toSet();
    setState(() => _isBatchBusy = true);
    try {
      if (widget.onBatchUpdateMetadata != null) {
        await widget.onBatchUpdateMetadata!(ids, isFavorite: nextFavorite);
      }
      if (!mounted) return;
      setState(() {
        for (var i = 0; i < _items.length; i++) {
          if (idSet.contains(_items[i].id)) {
            _items[i] = _items[i].copyWith(isFavorite: nextFavorite);
          }
        }
      });
    } catch (e) {
      debugPrint('SnipSnap batch star error: $e');
    } finally {
      if (mounted) {
        setState(() => _isBatchBusy = false);
      }
    }
  }

  Future<void> _handleBatchDelete(List<CaptureItem> selectedItems) async {
    if (_isBatchBusy || selectedItems.isEmpty) return;
    final t = SnipTheme.of(context);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        backgroundColor: t.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: t.border),
        ),
        title: Text(
          'Delete ${selectedItems.length} captures?',
          style: TextStyle(
            color: t.ink,
            fontSize: 15,
            fontWeight: FontWeight.w700,
          ),
        ),
        content: Text(
          'This removes the selected captures from your library.',
          style: TextStyle(color: t.inkMuted, fontSize: 13),
        ),
        actions: [
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              foregroundColor: t.ink,
              side: BorderSide(color: t.border),
            ),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: const Text('Cancel'),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(
              backgroundColor: t.danger,
              foregroundColor: t.onDanger,
              elevation: 0,
            ),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;

    // Gene - Dec, 30, 2026: unmount deleted cards before disk deletion so Windows releases open image handles
    // setState(() => _isBatchBusy = true);
    // final deletedIds = <String>{};
    // try {
    //   if (widget.onBatchDelete != null) {
    //     await widget.onBatchDelete!(selectedItems);
    //     deletedIds.addAll(selectedItems.map((i) => i.id));
    //   } else {
    //     for (final item in selectedItems) {
    //       await widget.onDeleteItem(item);
    //       deletedIds.add(item.id);
    //     }
    //   }
    // } catch (e) {
    //   debugPrint('SnipSnap batch delete error: $e');
    // } finally {
    //   if (mounted) {
    //     setState(() {
    //       _isBatchBusy = false;
    //       if (deletedIds.isNotEmpty) {
    //         _items.removeWhere((c) => deletedIds.contains(c.id));
    //         _selectedIds.removeAll(deletedIds);
    //         for (final id in deletedIds) {
    //           _ocrSnippets.remove(id);
    //         }
    //         if (_selectedIds.isEmpty) {
    //           _isSelecting = false;
    //         }
    //       }
    //     });
    //     if (deletedIds.isNotEmpty) {
    //       unawaited(_loadAvailableTags());
    //     }
    //   }
    // }
    final targetIds = selectedItems.map((i) => i.id).toSet();
    final previousItems = List<CaptureItem>.of(_items);
    final previousSnippets = Map<String, String?>.of(_ocrSnippets);
    setState(() {
      _isBatchBusy = true;
      _items.removeWhere((c) => targetIds.contains(c.id));
      _selectedIds.removeAll(targetIds);
      for (final id in targetIds) {
        _ocrSnippets.remove(id);
      }
      if (_selectedIds.isEmpty) {
        _isSelecting = false;
      }
    });
    var deleteFailed = false;
    try {
      if (widget.onBatchDelete != null) {
        await widget.onBatchDelete!(selectedItems);
      } else {
        for (final item in selectedItems) {
          await widget.onDeleteItem(item);
        }
      }
    } catch (e) {
      deleteFailed = true;
      debugPrint('SnipSnap batch delete error: $e');
    } finally {
      if (mounted) {
        setState(() {
          _isBatchBusy = false;
          if (deleteFailed) {
            _items
              ..clear()
              ..addAll(previousItems);
            _ocrSnippets
              ..clear()
              ..addAll(previousSnippets);
          }
        });
        if (!deleteFailed && targetIds.isNotEmpty) {
          unawaited(_loadAvailableTags());
        }
      }
    }
  }

  void _openFolder() {
    if (widget.onOpenLibraryLocation != null) {
      widget.onOpenLibraryLocation!();
    } else {
      StorageService.openLibraryFolder();
    }
  }

  @override
  Widget build(BuildContext context) {
    final t = SnipTheme.of(context);
    final size = MediaQuery.sizeOf(context);
    final dialogWidth = math.min(920.0, size.width * 0.86);
    final dialogHeight = math.min(660.0, size.height * 0.82);

    final filtered = _visibleItems;
    final groups = groupCapturesByDate(filtered, now: widget.nowOverride);
    final tags = _effectiveTags;
    final selectedItems = filtered
        .where((i) => _selectedIds.contains(i.id))
        .toList();

    return Dialog(
      backgroundColor: t.surface,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: t.border),
      ),
      child: SizedBox(
        width: dialogWidth,
        height: dialogHeight,
        child: Column(
          children: [
            // Header
            // Gene - Dec, 26, 2026: add multi-select toggle and responsive layout to dialog header
            // Container(
            //   height: 48,
            //   padding: const EdgeInsets.symmetric(horizontal: 16),
            //   decoration: BoxDecoration(
            //     color: t.surfaceRaised,
            //     borderRadius: const BorderRadius.vertical(
            //       top: Radius.circular(14),
            //     ),
            //     border: Border(bottom: BorderSide(color: t.border)),
            //   ),
            //   child: Row(
            //     children: [
            //       Icon(Icons.history_rounded, color: t.ink, size: 18),
            //       const SizedBox(width: 8),
            //       Text(
            //         'Capture History',
            //         style: TextStyle(
            //           color: t.ink,
            //           fontSize: 14,
            //           fontWeight: FontWeight.w700,
            //         ),
            //       ),
            //       const SizedBox(width: 10),
            //       Text(
            //         '${filtered.length} shown',
            //         style: TextStyle(color: t.inkMuted, fontSize: 12),
            //       ),
            //       const Spacer(),
            //       Material(
            //         color: Colors.transparent,
            //         child: InkWell(
            //           key: const ValueKey('history-dialog-open-folder'),
            //           borderRadius: BorderRadius.circular(6),
            //           hoverColor: t.hoverFill,
            //           onTap: _openFolder,
            //           child: Container(
            //             padding: const EdgeInsets.symmetric(
            //               horizontal: 10,
            //               vertical: 5,
            //             ),
            //             decoration: BoxDecoration(
            //               color: t.surface,
            //               borderRadius: BorderRadius.circular(6),
            //               border: Border.all(color: t.border),
            //             ),
            //             child: Row(
            //               mainAxisSize: MainAxisSize.min,
            //               children: [
            //                 Icon(
            //                   Icons.folder_open_rounded,
            //                   size: 14,
            //                   color: t.ink,
            //                 ),
            //                 const SizedBox(width: 6),
            //                 Text(
            //                   'Open Folder',
            //                   style: TextStyle(
            //                     color: t.ink,
            //                     fontSize: 12,
            //                     fontWeight: FontWeight.w600,
            //                   ),
            //                 ),
            //               ],
            //             ),
            //           ),
            //         ),
            //       ),
            //       const SizedBox(width: 8),
            //       IconButton(
            //         key: const ValueKey('history-dialog-close'),
            //         icon: Icon(
            //           Icons.close_rounded,
            //           color: t.inkMuted,
            //           size: 18,
            //         ),
            //         tooltip: 'Close',
            //         onPressed: () => Navigator.of(context).pop(),
            //         constraints: const BoxConstraints(
            //           minWidth: 28,
            //           minHeight: 28,
            //         ),
            //         padding: EdgeInsets.zero,
            //       ),
            //     ],
            //   ),
            // ),
            Container(
              height: 48,
              padding: const EdgeInsets.symmetric(horizontal: 16),
              decoration: BoxDecoration(
                color: t.surfaceRaised,
                borderRadius: const BorderRadius.vertical(
                  top: Radius.circular(14),
                ),
                border: Border(bottom: BorderSide(color: t.border)),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        Icon(Icons.history_rounded, color: t.ink, size: 18),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Text(
                            'Capture History',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: t.ink,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          '${filtered.length} shown',
                          style: TextStyle(color: t.inkMuted, fontSize: 12),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const ValueKey('history-dialog-select-toggle'),
                      borderRadius: BorderRadius.circular(6),
                      hoverColor: t.hoverFill,
                      onTap: () {
                        setState(() {
                          if (_isSelecting || _selectedIds.isNotEmpty) {
                            _isSelecting = false;
                            _selectedIds.clear();
                          } else {
                            _isSelecting = true;
                          }
                        });
                      },
                      child: DecoratedBox(
                        decoration: t.controlDecoration(
                          active: _isSelecting || _selectedIds.isNotEmpty,
                          exclusive: false,
                          radius: 6,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 5,
                          ),
                          child: Text(
                            _isSelecting || _selectedIds.isNotEmpty
                                ? 'Done'
                                : 'Select',
                            style: TextStyle(
                              color: t.controlForeground(
                                active: _isSelecting || _selectedIds.isNotEmpty,
                                exclusive: false,
                              ),
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: const ValueKey('history-dialog-open-folder'),
                      borderRadius: BorderRadius.circular(6),
                      hoverColor: t.hoverFill,
                      onTap: _openFolder,
                      child: Container(
                        padding: EdgeInsets.symmetric(
                          horizontal: dialogWidth < 500 ? 7 : 10,
                          vertical: 5,
                        ),
                        decoration: BoxDecoration(
                          color: t.surface,
                          borderRadius: BorderRadius.circular(6),
                          border: Border.all(color: t.border),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.folder_open_rounded,
                              size: 14,
                              color: t.ink,
                            ),
                            if (dialogWidth >= 500) ...[
                              const SizedBox(width: 6),
                              Text(
                                'Open Folder',
                                style: TextStyle(
                                  color: t.ink,
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  IconButton(
                    key: const ValueKey('history-dialog-close'),
                    icon: Icon(
                      Icons.close_rounded,
                      color: t.inkMuted,
                      size: 18,
                    ),
                    tooltip: 'Close',
                    onPressed: () => Navigator.of(context).pop(),
                    constraints: const BoxConstraints(
                      minWidth: 28,
                      minHeight: 28,
                    ),
                    padding: EdgeInsets.zero,
                  ),
                ],
              ),
            ),

            // Toolbar: Scope toggle, media filter pills, favorites, OCR controls, search, tags
            // Gene - Dec, 26, 2026: wrap toolbar controls cleanly and add favorites, tags, and OCR indexing controls
            // Container(
            //   padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
            //   decoration: BoxDecoration(
            //     color: t.surface,
            //     border: Border(bottom: BorderSide(color: t.border)),
            //   ),
            //   child: Row(
            //     children: [
            //       for (final scope in const [
            //         (true, 'Older (7d+)'),
            //         (false, 'All Dates'),
            //       ])
            //         Padding(
            //           padding: const EdgeInsets.only(right: 6),
            //           child: Material(
            //             color: Colors.transparent,
            //             child: InkWell(
            //               key: ValueKey(
            //                 scope.$1
            //                     ? 'history-scope-older'
            //                     : 'history-scope-all',
            //               ),
            //               borderRadius: BorderRadius.circular(6),
            //               hoverColor: t.hoverFill,
            //               onTap: () {
            //                 if (_showOlderOnly == scope.$1) return;
            //                 setState(() {
            //                   _showOlderOnly = scope.$1;
            //                 });
            //                 _loadNextPage(reset: true);
            //               },
            //               child: DecoratedBox(
            //                 decoration: t.controlDecoration(
            //                   active: _showOlderOnly == scope.$1,
            //                   exclusive: false,
            //                   radius: 6,
            //                 ),
            //                 child: Padding(
            //                   padding: const EdgeInsets.symmetric(
            //                     horizontal: 10,
            //                     vertical: 5,
            //                   ),
            //                   child: Text(
            //                     scope.$2,
            //                     style: TextStyle(
            //                       color: t.controlForeground(
            //                         active: _showOlderOnly == scope.$1,
            //                         exclusive: false,
            //                       ),
            //                       fontSize: 11.5,
            //                       fontWeight: _showOlderOnly == scope.$1
            //                           ? FontWeight.w700
            //                           : FontWeight.w500,
            //                     ),
            //                   ),
            //                 ),
            //               ),
            //             ),
            //           ),
            //         ),
            //       Container(
            //         width: 1,
            //         height: 18,
            //         margin: const EdgeInsets.symmetric(horizontal: 8),
            //         color: t.border,
            //       ),
            //       for (final entry in const [
            //         (GalleryMediaFilter.all, 'All'),
            //         (GalleryMediaFilter.images, 'Images'),
            //         (GalleryMediaFilter.videos, 'Videos'),
            //       ])
            //         Padding(
            //           padding: const EdgeInsets.only(right: 6),
            //           child: Material(
            //             color: Colors.transparent,
            //             child: InkWell(
            //               key: ValueKey(
            //                 'history-dialog-filter-${entry.$1.name}',
            //               ),
            //               borderRadius: BorderRadius.circular(5),
            //               hoverColor: t.hoverFill,
            //               onTap: () => setState(() => _mediaFilter = entry.$1),
            //               child: DecoratedBox(
            //                 decoration: t.controlDecoration(
            //                   active: _mediaFilter == entry.$1,
            //                   exclusive: false,
            //                   radius: 5,
            //                 ),
            //                 child: Padding(
            //                   padding: const EdgeInsets.symmetric(
            //                     horizontal: 9,
            //                     vertical: 5,
            //                   ),
            //                   child: Text(
            //                     entry.$2,
            //                     style: TextStyle(
            //                       color: t.controlForeground(
            //                         active: _mediaFilter == entry.$1,
            //                         exclusive: false,
            //                       ),
            //                       fontSize: 11.5,
            //                       fontWeight: _mediaFilter == entry.$1
            //                           ? FontWeight.w700
            //                           : FontWeight.w500,
            //                     ),
            //                   ),
            //                 ),
            //               ),
            //             ),
            //           ),
            //         ),
            //       const Spacer(),
            //       SizedBox(
            //         width: 220,
            //         height: 30,
            //         child: TextField(
            //           key: const ValueKey('history-dialog-search'),
            //           controller: _searchController,
            //           onChanged: (value) =>
            //               setState(() => _searchQuery = value),
            //           style: TextStyle(color: t.ink, fontSize: 12),
            //           decoration: InputDecoration(
            //             isDense: true,
            //             hintText: 'Filter by title or date...',
            //             hintStyle: TextStyle(color: t.inkMuted, fontSize: 11.5),
            //             prefixIcon: Icon(
            //               Icons.search_rounded,
            //               size: 15,
            //               color: t.inkMuted,
            //             ),
            //             suffixIcon: _searchQuery.isNotEmpty
            //                 ? IconButton(
            //                     icon: Icon(
            //                       Icons.clear_rounded,
            //                       size: 14,
            //                       color: t.inkMuted,
            //                     ),
            //                     onPressed: () {
            //                       _searchController.clear();
            //                       setState(() => _searchQuery = '');
            //                     },
            //                     padding: EdgeInsets.zero,
            //                   )
            //                 : null,
            //             contentPadding: const EdgeInsets.symmetric(
            //               horizontal: 8,
            //               vertical: 6,
            //             ),
            //             filled: true,
            //             fillColor: t.surfaceRaised,
            //             enabledBorder: OutlineInputBorder(
            //               borderRadius: BorderRadius.circular(6),
            //               borderSide: BorderSide(color: t.border),
            //             ),
            //             focusedBorder: OutlineInputBorder(
            //               borderRadius: BorderRadius.circular(6),
            //               borderSide: BorderSide(color: t.borderStrong),
            //             ),
            //           ),
            //         ),
            //       ),
            //     ],
            //   ),
            // ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
              decoration: BoxDecoration(
                color: t.surface,
                border: Border(bottom: BorderSide(color: t.border)),
              ),
              child: LayoutBuilder(
                builder: (context, toolbarConstraints) {
                  final searchWidth = math.min(
                    220.0,
                    toolbarConstraints.maxWidth,
                  );
                  return Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 6,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        alignment: WrapAlignment.spaceBetween,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              for (final scope in const [
                                (true, 'Older (7d+)'),
                                (false, 'All Dates'),
                              ])
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: ValueKey(
                                      scope.$1
                                          ? 'history-scope-older'
                                          : 'history-scope-all',
                                    ),
                                    borderRadius: BorderRadius.circular(6),
                                    hoverColor: t.hoverFill,
                                    onTap: () {
                                      if (_showOlderOnly == scope.$1) return;
                                      setState(() {
                                        _showOlderOnly = scope.$1;
                                      });
                                      _loadNextPage(reset: true);
                                    },
                                    child: DecoratedBox(
                                      decoration: t.controlDecoration(
                                        active: _showOlderOnly == scope.$1,
                                        exclusive: false,
                                        radius: 6,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 5,
                                        ),
                                        child: Text(
                                          scope.$2,
                                          style: TextStyle(
                                            color: t.controlForeground(
                                              active:
                                                  _showOlderOnly == scope.$1,
                                              exclusive: false,
                                            ),
                                            fontSize: 11.5,
                                            fontWeight:
                                                _showOlderOnly == scope.$1
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              Container(
                                width: 1,
                                height: 18,
                                margin: const EdgeInsets.symmetric(
                                  horizontal: 2,
                                ),
                                color: t.border,
                              ),
                              for (final entry in const [
                                (GalleryMediaFilter.all, 'All'),
                                (GalleryMediaFilter.images, 'Images'),
                                (GalleryMediaFilter.videos, 'Videos'),
                              ])
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: ValueKey(
                                      'history-dialog-filter-${entry.$1.name}',
                                    ),
                                    borderRadius: BorderRadius.circular(5),
                                    hoverColor: t.hoverFill,
                                    onTap: () {
                                      if (_mediaFilter == entry.$1) return;
                                      setState(() {
                                        _mediaFilter = entry.$1;
                                        _selectedIds.clear();
                                        _isSelecting = false;
                                      });
                                      if (_usesSearchLoader) {
                                        _loadNextPage(reset: true);
                                      }
                                    },
                                    child: DecoratedBox(
                                      decoration: t.controlDecoration(
                                        active: _mediaFilter == entry.$1,
                                        exclusive: false,
                                        radius: 5,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 9,
                                          vertical: 5,
                                        ),
                                        child: Text(
                                          entry.$2,
                                          style: TextStyle(
                                            color: t.controlForeground(
                                              active: _mediaFilter == entry.$1,
                                              exclusive: false,
                                            ),
                                            fontSize: 11.5,
                                            fontWeight: _mediaFilter == entry.$1
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              Tooltip(
                                message: 'Favorites Only',
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: const ValueKey(
                                      'history-dialog-filter-favorites',
                                    ),
                                    borderRadius: BorderRadius.circular(5),
                                    hoverColor: t.hoverFill,
                                    onTap: () {
                                      setState(() {
                                        _favoritesOnly = !_favoritesOnly;
                                        _selectedIds.clear();
                                        _isSelecting = false;
                                      });
                                      if (_usesSearchLoader) {
                                        _loadNextPage(reset: true);
                                      }
                                    },
                                    child: DecoratedBox(
                                      decoration: t.controlDecoration(
                                        active: _favoritesOnly,
                                        exclusive: false,
                                        radius: 5,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        child: Icon(
                                          _favoritesOnly
                                              ? Icons.star_rounded
                                              : Icons.star_border_rounded,
                                          size: 14,
                                          color: t.controlForeground(
                                            active: _favoritesOnly,
                                            exclusive: false,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              if (widget.onIndexOlderCaptures != null)
                                _isIndexingOcr
                                    ? Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: t.surfaceRaised,
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                              border: Border.all(
                                                color: t.border,
                                              ),
                                            ),
                                            child: Text(
                                              'Indexing ${_indexProgress?.processed ?? 0}/${_indexProgress?.total ?? _unindexedImageCount}',
                                              style: TextStyle(
                                                color: t.ink,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                          const SizedBox(width: 4),
                                          Material(
                                            color: Colors.transparent,
                                            child: InkWell(
                                              key: const ValueKey(
                                                'history-dialog-index-cancel',
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(5),
                                              hoverColor: t.hoverFill,
                                              onTap: () {
                                                setState(() {
                                                  _indexCancelled = true;
                                                });
                                              },
                                              child: DecoratedBox(
                                                decoration: t.controlDecoration(
                                                  active: false,
                                                  tone: SnipControlTone.danger,
                                                  radius: 5,
                                                ),
                                                child: Padding(
                                                  padding:
                                                      const EdgeInsets.symmetric(
                                                        horizontal: 8,
                                                        vertical: 4,
                                                      ),
                                                  child: Text(
                                                    'Cancel',
                                                    style: TextStyle(
                                                      color: t.danger,
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                            ),
                                          ),
                                        ],
                                      )
                                    : Material(
                                        color: Colors.transparent,
                                        child: InkWell(
                                          key: const ValueKey(
                                            'history-dialog-index-ocr',
                                          ),
                                          borderRadius: BorderRadius.circular(
                                            5,
                                          ),
                                          hoverColor: t.hoverFill,
                                          onTap: _runOcrIndexing,
                                          child: DecoratedBox(
                                            decoration: t.controlDecoration(
                                              active: false,
                                              radius: 5,
                                            ),
                                            child: Padding(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                    horizontal: 8,
                                                    vertical: 5,
                                                  ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    Icons
                                                        .document_scanner_outlined,
                                                    size: 13,
                                                    color: t.ink,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Text(
                                                    _unindexedImageCount > 0
                                                        ? 'Index OCR ($_unindexedImageCount)'
                                                        : 'Index OCR',
                                                    style: TextStyle(
                                                      color: t.ink,
                                                      fontSize: 11,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                              if (widget.onToggleAutoIndexNewCaptures != null)
                                Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    key: const ValueKey(
                                      'history-dialog-auto-index',
                                    ),
                                    borderRadius: BorderRadius.circular(5),
                                    hoverColor: t.hoverFill,
                                    onTap: () {
                                      final next = !_autoIndexNewCaptures;
                                      setState(
                                        () => _autoIndexNewCaptures = next,
                                      );
                                      widget.onToggleAutoIndexNewCaptures!(
                                        next,
                                      );
                                    },
                                    child: DecoratedBox(
                                      decoration: t.controlDecoration(
                                        active: _autoIndexNewCaptures,
                                        exclusive: false,
                                        radius: 5,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 5,
                                        ),
                                        child: Text(
                                          'Auto-index',
                                          style: TextStyle(
                                            color: t.controlForeground(
                                              active: _autoIndexNewCaptures,
                                              exclusive: false,
                                            ),
                                            fontSize: 11,
                                            fontWeight: _autoIndexNewCaptures
                                                ? FontWeight.w700
                                                : FontWeight.w500,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              SizedBox(
                                width: searchWidth,
                                height: 30,
                                child: TextField(
                                  key: const ValueKey('history-dialog-search'),
                                  controller: _searchController,
                                  onChanged: (value) {
                                    setState(() {
                                      _searchQuery = value;
                                      if (!_usesSearchLoader) {
                                        _selectedIds.clear();
                                        _isSelecting = false;
                                      }
                                    });
                                    if (_usesSearchLoader) {
                                      _searchDebounceTimer?.cancel();
                                      _searchDebounceTimer = Timer(
                                        const Duration(milliseconds: 200),
                                        () {
                                          if (mounted) {
                                            _loadNextPage(reset: true);
                                          }
                                        },
                                      );
                                    }
                                  },
                                  style: TextStyle(color: t.ink, fontSize: 12),
                                  decoration: InputDecoration(
                                    isDense: true,
                                    hintText: 'Search title, tags, OCR...',
                                    hintStyle: TextStyle(
                                      color: t.inkMuted,
                                      fontSize: 11.5,
                                    ),
                                    prefixIcon: Icon(
                                      Icons.search_rounded,
                                      size: 15,
                                      color: t.inkMuted,
                                    ),
                                    suffixIcon: _searchQuery.isNotEmpty
                                        ? IconButton(
                                            key: const ValueKey(
                                              'history-dialog-search-clear',
                                            ),
                                            icon: Icon(
                                              Icons.clear_rounded,
                                              size: 14,
                                              color: t.inkMuted,
                                            ),
                                            onPressed: () {
                                              _searchController.clear();
                                              _searchDebounceTimer?.cancel();
                                              setState(() {
                                                _searchQuery = '';
                                                _selectedIds.clear();
                                                _isSelecting = false;
                                              });
                                              if (_usesSearchLoader) {
                                                _loadNextPage(reset: true);
                                              }
                                            },
                                            padding: EdgeInsets.zero,
                                          )
                                        : null,
                                    contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 8,
                                      vertical: 6,
                                    ),
                                    filled: true,
                                    fillColor: t.surfaceRaised,
                                    enabledBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(6),
                                      borderSide: BorderSide(color: t.border),
                                    ),
                                    focusedBorder: OutlineInputBorder(
                                      borderRadius: BorderRadius.circular(6),
                                      borderSide: BorderSide(
                                        color: t.borderStrong,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                      if (tags.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          child: Row(
                            children: [
                              for (final entry in tags)
                                Padding(
                                  padding: const EdgeInsets.only(right: 6),
                                  child: Material(
                                    color: Colors.transparent,
                                    child: InkWell(
                                      key: ValueKey(
                                        'history-dialog-tag-filter-${entry.tag}',
                                      ),
                                      borderRadius: BorderRadius.circular(12),
                                      hoverColor: t.hoverFill,
                                      onTap: () {
                                        setState(() {
                                          _selectedTag =
                                              _selectedTag == entry.tag
                                              ? null
                                              : entry.tag;
                                          _selectedIds.clear();
                                          _isSelecting = false;
                                        });
                                        if (_usesSearchLoader) {
                                          _loadNextPage(reset: true);
                                        }
                                      },
                                      child: DecoratedBox(
                                        decoration: t.controlDecoration(
                                          active: _selectedTag == entry.tag,
                                          exclusive: false,
                                          radius: 12,
                                        ),
                                        child: Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 3,
                                          ),
                                          child: Text(
                                            '#${entry.tag} (${entry.count})',
                                            style: TextStyle(
                                              color: t.controlForeground(
                                                active:
                                                    _selectedTag == entry.tag,
                                                exclusive: false,
                                              ),
                                              fontSize: 11,
                                              fontWeight:
                                                  _selectedTag == entry.tag
                                                  ? FontWeight.w700
                                                  : FontWeight.w500,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ],
                    ],
                  );
                },
              ),
            ),

            // Batch Action Bar when items are selected
            if (selectedItems.isNotEmpty)
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(
                  horizontal: 16,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: t.surfaceRaised,
                  border: Border(bottom: BorderSide(color: t.border)),
                ),
                child: Wrap(
                  spacing: 6,
                  runSpacing: 6,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      '${selectedItems.length} selected',
                      style: TextStyle(
                        color: t.ink,
                        fontSize: 12,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-select-all'),
                      label: 'All',
                      onTap: () {
                        setState(() {
                          _selectedIds.addAll(filtered.map((i) => i.id));
                        });
                      },
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-clear'),
                      label: 'Clear',
                      onTap: () {
                        setState(() {
                          _selectedIds.clear();
                        });
                      },
                    ),
                    Container(
                      width: 1,
                      height: 16,
                      margin: const EdgeInsets.symmetric(horizontal: 2),
                      color: t.border,
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-pdf'),
                      label: 'PDF',
                      icon: Icons.picture_as_pdf_outlined,
                      onTap: widget.onBatchExport != null && !_isBatchBusy
                          ? () => widget.onBatchExport!(
                              selectedItems,
                              BatchExportMode.multiPagePdf,
                            )
                          : null,
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-export'),
                      label: 'Export',
                      icon: Icons.drive_file_move_outlined,
                      onTap: widget.onBatchExport != null && !_isBatchBusy
                          ? () => widget.onBatchExport!(
                              selectedItems,
                              BatchExportMode.folderImages,
                            )
                          : null,
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-tag'),
                      label: 'Tag',
                      icon: Icons.label_outline_rounded,
                      onTap: _isBatchBusy
                          ? null
                          : () => _handleBatchTag(selectedItems),
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-star'),
                      label: 'Star',
                      icon: Icons.star_outline_rounded,
                      onTap: _isBatchBusy
                          ? null
                          : () => _handleBatchStar(selectedItems),
                    ),
                    _batchActionButton(
                      t,
                      key: const ValueKey('history-batch-delete'),
                      label: 'Delete',
                      icon: Icons.delete_outline_rounded,
                      tone: SnipControlTone.danger,
                      onTap: _isBatchBusy
                          ? null
                          : () => _handleBatchDelete(selectedItems),
                    ),
                  ],
                ),
              ),

            // Body
            Expanded(
              child: _isLoading && _items.isEmpty
                  ? Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: t.ink,
                        ),
                      ),
                    )
                  : groups.isEmpty
                  ? Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.photo_library_outlined,
                            size: 28,
                            color: t.inkMuted,
                          ),
                          const SizedBox(height: 8),
                          Text(
                            _showOlderOnly && _items.isEmpty
                                ? 'No captures older than 7 days.'
                                : 'No matching captures found.',
                            style: TextStyle(color: t.inkMuted, fontSize: 13),
                          ),
                          if (_showOlderOnly && _items.isEmpty) ...[
                            const SizedBox(height: 10),
                            OutlinedButton(
                              onPressed: () {
                                setState(() => _showOlderOnly = false);
                                _loadNextPage(reset: true);
                              },
                              child: Text(
                                'Show All Dates',
                                style: TextStyle(color: t.ink, fontSize: 12),
                              ),
                            ),
                          ],
                        ],
                      ),
                    )
                  : CustomScrollView(
                      controller: _scrollController,
                      slivers: [
                        for (final group in groups) ...[
                          SliverToBoxAdapter(
                            child: Padding(
                              padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                              child: Material(
                                color: Colors.transparent,
                                child: InkWell(
                                  key: ValueKey(
                                    'history-dialog-group-${group.key}',
                                  ),
                                  borderRadius: BorderRadius.circular(6),
                                  hoverColor: t.hoverFill,
                                  onTap: () {
                                    setState(() {
                                      if (_collapsedDayKeys.contains(
                                        group.key,
                                      )) {
                                        _collapsedDayKeys.remove(group.key);
                                      } else {
                                        _collapsedDayKeys.add(group.key);
                                      }
                                    });
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 6,
                                      vertical: 5,
                                    ),
                                    child: Row(
                                      children: [
                                        Icon(
                                          _collapsedDayKeys.contains(group.key)
                                              ? Icons.chevron_right_rounded
                                              : Icons.expand_more_rounded,
                                          size: 16,
                                          color: t.inkMuted,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          group.longLabel,
                                          style: TextStyle(
                                            color: t.ink,
                                            fontSize: 12.5,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const SizedBox(width: 8),
                                        DecoratedBox(
                                          decoration: BoxDecoration(
                                            color: t.selectedFill,
                                            borderRadius: BorderRadius.circular(
                                              10,
                                            ),
                                          ),
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 7,
                                              vertical: 1.5,
                                            ),
                                            child: Text(
                                              '${group.items.length}',
                                              style: TextStyle(
                                                color: t.ink,
                                                fontSize: 10.5,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                          if (!_collapsedDayKeys.contains(group.key))
                            SliverPadding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                              ),
                              sliver: SliverGrid(
                                delegate: SliverChildBuilderDelegate((
                                  context,
                                  index,
                                ) {
                                  final item = group.items[index];
                                  return _buildCaptureCard(t, item);
                                }, childCount: group.items.length),
                                gridDelegate:
                                    const SliverGridDelegateWithMaxCrossAxisExtent(
                                      maxCrossAxisExtent: 190,
                                      mainAxisSpacing: 10,
                                      crossAxisSpacing: 10,
                                      // Gene - Dec, 26, 2026: give cards room for tags and OCR snippets
                                      // childAspectRatio: 1.28,
                                      childAspectRatio: 1.05,
                                    ),
                              ),
                            ),
                        ],
                        SliverToBoxAdapter(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(vertical: 16),
                            child: Center(
                              child: _isLoading
                                  ? SizedBox(
                                      width: 20,
                                      height: 20,
                                      child: CircularProgressIndicator(
                                        strokeWidth: 2,
                                        color: t.ink,
                                      ),
                                    )
                                  : _hasMore
                                  ? OutlinedButton(
                                      key: const ValueKey(
                                        'history-dialog-load-more',
                                      ),
                                      onPressed: () => _loadNextPage(),
                                      child: Text(
                                        'Load more',
                                        style: TextStyle(
                                          color: t.ink,
                                          fontSize: 12,
                                        ),
                                      ),
                                    )
                                  : Text(
                                      'End of history',
                                      style: TextStyle(
                                        color: t.inkMuted,
                                        fontSize: 11,
                                      ),
                                    ),
                            ),
                          ),
                        ),
                      ],
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _batchActionButton(
    SnipTheme t, {
    required Key key,
    required String label,
    IconData? icon,
    SnipControlTone tone = SnipControlTone.neutral,
    VoidCallback? onTap,
  }) {
    final enabled = onTap != null;
    final fg = t.controlForeground(active: false, enabled: enabled, tone: tone);
    return Material(
      color: Colors.transparent,
      child: InkWell(
        key: key,
        borderRadius: BorderRadius.circular(5),
        hoverColor: t.hoverFill,
        onTap: onTap,
        child: DecoratedBox(
          decoration: t.controlDecoration(
            active: false,
            enabled: enabled,
            tone: tone,
            radius: 5,
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (icon != null) ...[
                  Icon(icon, size: 13, color: fg),
                  const SizedBox(width: 4),
                ],
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  // Gene - Dec, 26, 2026: support multi-select, favorite/tag controls, and OCR snippet captions on archive cards
  // Widget _buildCaptureCard(SnipTheme t, CaptureItem item) {
  //   final isSelected = widget.activeItem?.id == item.id;
  //   final displayPath =
  //       (item.isVideo &&
  //           item.thumbnailPath != null &&
  //           item.thumbnailPath!.isNotEmpty)
  //       ? item.thumbnailPath!
  //       : item.filePath;
  //   final fileExists = !item.isVideo
  //       ? _cachedFileExists(displayPath)
  //       : _cachedFileExists(item.thumbnailPath);
  //
  //   return Container(
  //     decoration: BoxDecoration(
  //       color: isSelected ? t.selectedFill : t.surfaceRaised,
  //       borderRadius: BorderRadius.circular(8),
  //       border: isSelected
  //           ? Border.all(color: t.borderStrong, width: 2.0)
  //           : Border.all(color: t.border, width: t.hairline),
  //     ),
  //     child: Material(
  //       color: Colors.transparent,
  //       child: InkWell(
  //         key: ValueKey('history-dialog-card-${item.id}'),
  //         borderRadius: BorderRadius.circular(8),
  //         hoverColor: t.hoverFill,
  //         onTap: () {
  //           widget.onSelectItem(item);
  //           Navigator.of(context).pop();
  //         },
  Widget _buildCaptureCard(SnipTheme t, CaptureItem item) {
    final isSelected = widget.activeItem?.id == item.id;
    final showSelectionMode = _isSelecting || _selectedIds.isNotEmpty;
    final isMultiSelected = _selectedIds.contains(item.id);
    final ocrSnippet = _ocrSnippets[item.id];
    final displayPath =
        (item.isVideo &&
            item.thumbnailPath != null &&
            item.thumbnailPath!.isNotEmpty)
        ? item.thumbnailPath!
        : item.filePath;
    final fileExists = !item.isVideo
        ? _cachedFileExists(displayPath)
        : _cachedFileExists(item.thumbnailPath);

    return Container(
      decoration: BoxDecoration(
        color: (isMultiSelected || isSelected)
            ? t.selectedFill
            : t.surfaceRaised,
        borderRadius: BorderRadius.circular(8),
        border: (isMultiSelected || isSelected)
            ? Border.all(color: t.borderStrong, width: 2.0)
            : Border.all(color: t.border, width: t.hairline),
      ),
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          key: ValueKey('history-dialog-card-${item.id}'),
          borderRadius: BorderRadius.circular(8),
          hoverColor: t.hoverFill,
          onTap: () {
            final hk = HardwareKeyboard.instance;
            final modifierPressed = hk.isMetaPressed || hk.isControlPressed;
            if (modifierPressed || showSelectionMode) {
              setState(() {
                _isSelecting = true;
                if (_selectedIds.contains(item.id)) {
                  _selectedIds.remove(item.id);
                } else {
                  _selectedIds.add(item.id);
                }
              });
              return;
            }
            widget.onSelectItem(item);
            Navigator.of(context).pop();
          },
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Stack(
                    children: [
                      Positioned.fill(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(5),
                          child: ColoredBox(
                            color: t.canvas,
                            child: fileExists
                                ? Image.file(
                                    File(displayPath),
                                    key: ValueKey(
                                      isSelected
                                          ? 'dlg:$displayPath#${widget.imageRevision}'
                                          : 'dlg:$displayPath',
                                    ),
                                    fit: BoxFit.cover,
                                    cacheWidth: kGalleryThumbnailCacheWidth,
                                    gaplessPlayback: true,
                                    errorBuilder: (ctx, err, stack) => Center(
                                      child: Icon(
                                        Icons.broken_image_rounded,
                                        color: t.inkMuted,
                                        size: 20,
                                      ),
                                    ),
                                  )
                                : Center(
                                    child: Icon(
                                      item.isVideo
                                          ? Icons.videocam_rounded
                                          : Icons.image_not_supported_rounded,
                                      color: t.inkMuted,
                                      size: 20,
                                    ),
                                  ),
                          ),
                        ),
                      ),
                      if (item.isVideo) ...[
                        Center(
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: t.ink,
                              shape: BoxShape.circle,
                            ),
                            child: Padding(
                              padding: const EdgeInsets.all(3),
                              child: Icon(
                                Icons.play_arrow_rounded,
                                size: 14,
                                color: t.onActive,
                              ),
                            ),
                          ),
                        ),
                        Positioned(
                          bottom: 3,
                          left: 3,
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              color: t.ink,
                              borderRadius: BorderRadius.circular(3),
                            ),
                            child: Padding(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 4,
                                vertical: 1,
                              ),
                              child: Text(
                                _formatDurationBadge(item.durationMs),
                                style: TextStyle(
                                  color: t.onActive,
                                  fontSize: 9,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                      // Gene - Dec, 26, 2026: render selection checkbox when multi-selecting and favorite star toggle
                      // if (isSelected)
                      //   Positioned(
                      //     top: 4,
                      //     left: 4,
                      //     child: Container(
                      //       padding: const EdgeInsets.all(2),
                      //       decoration: BoxDecoration(
                      //         color: t.ink,
                      //         shape: BoxShape.circle,
                      //       ),
                      //       child: Icon(
                      //         Icons.check_rounded,
                      //         size: 11,
                      //         color: t.onActive,
                      //       ),
                      //     ),
                      //   ),
                      if (showSelectionMode)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            key: ValueKey('history-dialog-checkbox-${item.id}'),
                            width: 18,
                            height: 18,
                            decoration: BoxDecoration(
                              color: isMultiSelected
                                  ? t.activeFill
                                  : t.surfaceRaised.withValues(alpha: 0.9),
                              borderRadius: BorderRadius.circular(4),
                              border: Border.all(
                                color: isMultiSelected
                                    ? t.activeFill
                                    : t.borderStrong,
                                width: 1.5,
                              ),
                            ),
                            child: isMultiSelected
                                ? Icon(
                                    Icons.check_rounded,
                                    size: 13,
                                    color: t.onActive,
                                  )
                                : null,
                          ),
                        )
                      else if (isSelected)
                        Positioned(
                          top: 4,
                          left: 4,
                          child: Container(
                            padding: const EdgeInsets.all(2),
                            decoration: BoxDecoration(
                              color: t.ink,
                              shape: BoxShape.circle,
                            ),
                            child: Icon(
                              Icons.check_rounded,
                              size: 11,
                              color: t.onActive,
                            ),
                          ),
                        ),
                      if (widget.onToggleFavorite != null || item.isFavorite)
                        Positioned(
                          top: 4,
                          left: (showSelectionMode || isSelected) ? 26 : 4,
                          child: Tooltip(
                            message: item.isFavorite
                                ? 'Remove Favorite'
                                : 'Add to Favorites',
                            child: Material(
                              color: item.isFavorite
                                  ? t.ink
                                  : t.surfaceRaised.withValues(alpha: 0.85),
                              borderRadius: BorderRadius.circular(4),
                              child: InkWell(
                                key: ValueKey(
                                  'history-dialog-favorite-${item.id}',
                                ),
                                borderRadius: BorderRadius.circular(4),
                                onTap: widget.onToggleFavorite != null
                                    ? () => _toggleItemFavorite(item)
                                    : null,
                                child: Padding(
                                  padding: const EdgeInsets.all(2.5),
                                  child: Icon(
                                    item.isFavorite
                                        ? Icons.star_rounded
                                        : Icons.star_border_rounded,
                                    size: 12,
                                    color: item.isFavorite
                                        ? t.onActive
                                        : t.inkMuted,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      // Gene - Nov, 27, 2026: Quick-insert overlay button on non-active archive image cards to overlay onto the active canvas.
                      if (!isSelected &&
                          !item.isVideo &&
                          widget.activeItem != null &&
                          !widget.activeItem!.isVideo &&
                          widget.onInsertItemOnCanvas != null)
                        Positioned(
                          top: 4,
                          right: 4,
                          child: Tooltip(
                            message: 'Insert onto current canvas',
                            child: Material(
                              color: t.ink,
                              borderRadius: BorderRadius.circular(4),
                              child: InkWell(
                                key: ValueKey(
                                  'history-dialog-insert-${item.id}',
                                ),
                                borderRadius: BorderRadius.circular(4),
                                onTap: () {
                                  widget.onInsertItemOnCanvas!(item);
                                  Navigator.of(context).pop();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.all(3),
                                  child: Icon(
                                    Icons.add_photo_alternate_rounded,
                                    size: 12,
                                    color: t.onActive,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      Positioned(
                        bottom: 3,
                        right: 3,
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: t.ink,
                            borderRadius: BorderRadius.circular(3),
                          ),
                          child: Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 4,
                              vertical: 1,
                            ),
                            child: Text(
                              p.extension(item.filePath).replaceAll('.', ''),
                              style: TextStyle(
                                color: t.onActive,
                                fontSize: 9,
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 5),
                Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            item.title,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: t.ink,
                              fontSize: 10.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          Text(
                            _formatTime(item.createdAt),
                            style: TextStyle(color: t.inkMuted, fontSize: 9.5),
                          ),
                        ],
                      ),
                    ),
                    if (widget.onEditTags != null)
                      IconButton(
                        key: ValueKey('history-dialog-edit-tags-${item.id}'),
                        icon: const Icon(Icons.label_outline_rounded, size: 13),
                        color: t.inkMuted,
                        hoverColor: t.hoverFill,
                        tooltip: 'Edit Tags…',
                        // Gene - Dec, 26, 2026: await card tag edits and refresh item/tag state
                        // onPressed: () => widget.onEditTags!(item),
                        onPressed: () => _handleEditCardTags(item),
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          minimumSize: const Size(20, 20),
                          maximumSize: const Size(22, 22),
                          padding: EdgeInsets.zero,
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        constraints: const BoxConstraints(
                          minWidth: 20,
                          minHeight: 20,
                        ),
                      ),
                    IconButton(
                      key: ValueKey('history-dialog-reveal-${item.id}'),
                      icon: const Icon(Icons.folder_open_rounded, size: 14),
                      color: t.inkMuted,
                      hoverColor: t.hoverFill,
                      tooltip: 'Reveal in Finder / Explorer',
                      onPressed: () {
                        if (widget.onRevealItemInFolder != null) {
                          widget.onRevealItemInFolder!(item);
                        } else {
                          StorageService.revealFileInFolder(item.filePath);
                        }
                      },
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(20, 20),
                        maximumSize: const Size(22, 22),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 20,
                        minHeight: 20,
                      ),
                    ),
                    IconButton(
                      key: ValueKey('history-dialog-delete-${item.id}'),
                      icon: const Icon(Icons.delete_outline_rounded, size: 14),
                      color: t.controlForeground(
                        active: false,
                        tone: SnipControlTone.danger,
                      ),
                      hoverColor: t.danger.withValues(alpha: 0.15),
                      tooltip: 'Delete Capture',
                      onPressed: () => _handleDelete(item),
                      padding: EdgeInsets.zero,
                      style: IconButton.styleFrom(
                        minimumSize: const Size(20, 20),
                        maximumSize: const Size(22, 22),
                        padding: EdgeInsets.zero,
                        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                      ),
                      constraints: const BoxConstraints(
                        minWidth: 20,
                        minHeight: 20,
                      ),
                    ),
                  ],
                ),
                if (item.tags.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      for (final entry
                          in item.tags.take(2).toList().asMap().entries)
                        Flexible(
                          child: Padding(
                            padding: EdgeInsets.only(
                              right: entry.key == 0 ? 4 : 0,
                            ),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: t.surface,
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: t.border,
                                  width: t.hairline,
                                ),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 5,
                                  vertical: 1,
                                ),
                                child: Text(
                                  '#${entry.value}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: t.inkMuted,
                                    fontSize: 9,
                                    fontWeight: FontWeight.w500,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                ],
                if (ocrSnippet != null && ocrSnippet.isNotEmpty) ...[
                  const SizedBox(height: 3),
                  Row(
                    children: [
                      Icon(
                        Icons.text_snippet_outlined,
                        size: 11,
                        color: t.inkMuted,
                      ),
                      const SizedBox(width: 4),
                      Expanded(
                        child: Text(
                          ocrSnippet,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(color: t.inkMuted, fontSize: 9.5),
                        ),
                      ),
                    ],
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
