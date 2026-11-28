import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:extended_image/extended_image.dart';
import 'package:image/image.dart' as img;
import 'package:project_vault_67/features/vault/viewmodel/vault_viewmodel.dart';

// ============================================================================
// FILTER SETTINGS (Riverpod State)
// ============================================================================

/// Filter settings state class for live preview
class FilterSettings {
  final double brightness; // -1.0 to 1.0
  final double contrast;   // 0.0 to 2.0
  final double saturation; // 0.0 to 2.0

  const FilterSettings({
    this.brightness = 0.0,
    this.contrast = 1.0,
    this.saturation = 1.0,
  });

  FilterSettings copyWith({
    double? brightness,
    double? contrast,
    double? saturation,
  }) {
    return FilterSettings(
      brightness: brightness ?? this.brightness,
      contrast: contrast ?? this.contrast,
      saturation: saturation ?? this.saturation,
    );
  }

  /// Generate ColorFilter matrix for live preview
  /// This is computationally cheap and runs in real-time
  ColorFilter get colorFilter {
    // Build the combined matrix
    final List<double> matrix = _buildColorMatrix();
    return ColorFilter.matrix(matrix);
  }

  List<double> _buildColorMatrix() {
    // Start with identity matrix
    List<double> result = [
      1, 0, 0, 0, 0,
      0, 1, 0, 0, 0,
      0, 0, 1, 0, 0,
      0, 0, 0, 1, 0,
    ];

    // Apply brightness (add to color channels)
    if (brightness != 0) {
      final b = brightness * 255;
      result = _multiplyMatrix(result, [
        1, 0, 0, 0, b,
        0, 1, 0, 0, b,
        0, 0, 1, 0, b,
        0, 0, 0, 1, 0,
      ]);
    }

    // Apply contrast
    if (contrast != 1) {
      final c = contrast;
      final t = (1 - c) / 2 * 255;
      result = _multiplyMatrix(result, [
        c, 0, 0, 0, t,
        0, c, 0, 0, t,
        0, 0, c, 0, t,
        0, 0, 0, 1, 0,
      ]);
    }

    // Apply saturation
    if (saturation != 1) {
      final s = saturation;
      const lumR = 0.3086;
      const lumG = 0.6094;
      const lumB = 0.0820;
      result = _multiplyMatrix(result, [
        lumR * (1 - s) + s, lumG * (1 - s), lumB * (1 - s), 0, 0,
        lumR * (1 - s), lumG * (1 - s) + s, lumB * (1 - s), 0, 0,
        lumR * (1 - s), lumG * (1 - s), lumB * (1 - s) + s, 0, 0,
        0, 0, 0, 1, 0,
      ]);
    }

    return result;
  }

  List<double> _multiplyMatrix(List<double> a, List<double> b) {
    final result = List<double>.filled(20, 0);
    for (int i = 0; i < 4; i++) {
      for (int j = 0; j < 5; j++) {
        double sum = 0;
        for (int k = 0; k < 4; k++) {
          sum += a[i * 5 + k] * b[k * 5 + j];
        }
        if (j == 4) sum += a[i * 5 + 4];
        result[i * 5 + j] = sum;
      }
    }
    return result;
  }

  bool get hasChanges => brightness != 0 || contrast != 1 || saturation != 1;
}

/// Provider for filter settings - scoped to photo editing session
final filterSettingsProvider = StateProvider.autoDispose<FilterSettings>((ref) {
  return const FilterSettings();
});

// ============================================================================
// PHOTO DETAIL SCREEN
// ============================================================================

/// Secure fullscreen photo viewer with horizontal swipe navigation.
/// Accepts the full list of non-video vault files and an initial index.
/// Preloads adjacent pages; editing tools operate on the current page.
class PhotoDetailScreen extends ConsumerStatefulWidget {
  final List<VaultFile> files;
  final int initialIndex;

  const PhotoDetailScreen({
    super.key,
    required this.files,
    required this.initialIndex,
  });

  @override
  ConsumerState<PhotoDetailScreen> createState() => _PhotoDetailScreenState();
}

class _PhotoDetailScreenState extends ConsumerState<PhotoDetailScreen>
    with TickerProviderStateMixin {
  late final PageController _pageController;
  late int _currentIndex;

  // Keyed by page index. Null value = load failed; absent = not yet loaded.
  final Map<int, Uint8List?> _imageCache = {};
  final Set<int> _loadingIndices = {};

  // One TransformationController per page — lets us read the current zoom level.
  final Map<int, TransformationController> _transformControllers = {};

  // Drag-to-dismiss
  Offset _dismissOffset = Offset.zero;
  bool _isDismissing = false;
  late final AnimationController _snapBackController;
  late Animation<Offset> _snapBackAnimation;

  // Double-tap zoom animation
  late final AnimationController _zoomController;
  Matrix4 _zoomBegin = Matrix4.identity();
  Matrix4 _zoomEnd = Matrix4.identity();
  Offset _doubleTapPos = Offset.zero;

  // Filmstrip scrubber
  final ScrollController _filmstripController = ScrollController();
  // Cache of decrypted thumbnails keyed by index (null = failed).
  final Map<int, Uint8List?> _thumbCache = {};

  bool _showToolbar = true;
  bool _isSaving = false;

  @override
  void initState() {
    super.initState();
    _currentIndex = widget.initialIndex;
    _pageController = PageController(initialPage: widget.initialIndex);
    _snapBackController = AnimationController(
      duration: const Duration(milliseconds: 280),
      vsync: this,
    );
    _snapBackAnimation = Tween<Offset>(begin: Offset.zero, end: Offset.zero)
        .animate(CurvedAnimation(
      parent: _snapBackController,
      curve: Curves.easeOutCubic,
    ));
    _zoomController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 250),
    );
    // Tick handler: interpolate from _zoomBegin → _zoomEnd using easeInOut.
    _zoomController.addListener(_onZoomTick);
    _preloadAround(widget.initialIndex);
  }

  @override
  void dispose() {
    _pageController.dispose();
    _snapBackController.dispose();
    _zoomController.removeListener(_onZoomTick);
    _zoomController.dispose();
    _filmstripController.dispose();
    for (final c in _transformControllers.values) c.dispose();
    super.dispose();
  }

  VaultFile get _currentFile => widget.files[_currentIndex];
  Uint8List? get _currentBytes => _imageCache[_currentIndex];

  void _preloadAround(int index) {
    _loadImage(index);
    if (index > 0) _loadImage(index - 1);
    if (index < widget.files.length - 1) _loadImage(index + 1);
  }

  void _loadImage(int index) {
    if (_imageCache.containsKey(index) || _loadingIndices.contains(index)) return;
    _loadingIndices.add(index);
    ref
        .read(vaultProvider.notifier)
        .mediaManager
        .getDecryptedMedia(widget.files[index].path)
        .then((bytes) {
          if (mounted) setState(() {
            _imageCache[index] = bytes;
            _loadingIndices.remove(index);
          });
        })
        .catchError((e) {
          if (mounted) {
            setState(() => _loadingIndices.remove(index));
            if (index == _currentIndex) {
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                content: Text('Failed to load image: $e'),
                backgroundColor: Colors.red[700],
              ));
            }
          }
        });
  }

  // ── Drag-to-dismiss helpers ──────────────────────────────────────────────

  TransformationController _controllerFor(int index) =>
      _transformControllers.putIfAbsent(index, () => TransformationController());

  bool _isAtNormalScale(int index) {
    final ctrl = _transformControllers[index];
    if (ctrl == null) return true;
    return ctrl.value.getMaxScaleOnAxis() <= 1.01;
  }

  // Current visual offset — snap-back animation takes over when active.
  Offset get _currentDragOffset =>
      _snapBackController.isAnimating ? _snapBackAnimation.value : _dismissOffset;

  void _onInteractionUpdate(int index, ScaleUpdateDetails details) {
    if (index != _currentIndex || details.pointerCount != 1) return;
    if (!_isAtNormalScale(index)) return;

    final delta = details.focalPointDelta;
    // Ignore movements that are primarily horizontal — PageView handles those.
    if (!_isDismissing && delta.dy.abs() < delta.dx.abs()) return;

    // Zero out InteractiveViewer's own translation so only our offset moves.
    _controllerFor(index).value = Matrix4.identity();

    setState(() {
      _dismissOffset = Offset(
        _dismissOffset.dx + delta.dx * 0.4,
        _dismissOffset.dy + delta.dy,
      );
      _isDismissing = true;
    });
  }

  void _onInteractionEnd(int index, ScaleEndDetails details) {
    if (!_isDismissing || index != _currentIndex) return;
    final vy = details.velocity.pixelsPerSecond.dy;
    if (_dismissOffset.dy.abs() > 120 || (vy > 600 && _dismissOffset.dy > 20)) {
      Navigator.of(context).pop();
    } else {
      _snapBack();
    }
  }

  void _snapBack() {
    _snapBackAnimation = Tween<Offset>(
      begin: _dismissOffset,
      end: Offset.zero,
    ).animate(
      CurvedAnimation(parent: _snapBackController, curve: Curves.easeOutCubic),
    );
    _snapBackController.forward(from: 0).whenComplete(() {
      if (mounted) setState(() {
        _dismissOffset = Offset.zero;
        _isDismissing = false;
      });
    });
  }

  // ── Double-tap zoom ──────────────────────────────────────────────────────

  void _onZoomTick() {
    if (!mounted) return;
    final t = Curves.easeInOut.transform(_zoomController.value);
    _controllerFor(_currentIndex).value =
        Matrix4Tween(begin: _zoomBegin, end: _zoomEnd).transform(t);
  }

  void _handleDoubleTap() {
    final ctrl = _controllerFor(_currentIndex);
    final currentScale = ctrl.value.getMaxScaleOnAxis();
    _zoomBegin = ctrl.value.clone();
    if (currentScale > 1.05) {
      // Already zoomed — return to fit.
      _zoomEnd = Matrix4.identity();
    } else {
      // Zoom 2.5× centred on the double-tap position.
      // Uses Matrix4.translationValues + diagonal3Values to avoid the
      // deprecated translate(double, double) / scale(double) overloads.
      const s = 2.5;
      final pos = _doubleTapPos;
      final tx = -pos.dx * (s - 1.0);
      final ty = -pos.dy * (s - 1.0);
      _zoomEnd = Matrix4.translationValues(tx, ty, 0.0)
        ..multiply(Matrix4.diagonal3Values(s, s, 1.0));
    }
    _zoomController.forward(from: 0);
  }

  // ── Filmstrip scrubber ───────────────────────────────────────────────────

  /// Smoothly scrolls the filmstrip to keep [index] centred.
  void _scrollFilmstripToIndex(int index) {
    if (!_filmstripController.hasClients) return;
    try {
      // Each cell is ~44 px wide with 4 px total margin.
      const cellStep = 48.0;
      final viewportWidth = MediaQuery.of(context).size.width;
      final target =
          (index * cellStep) - (viewportWidth / 2.0) + (cellStep / 2.0);
      _filmstripController.animateTo(
        target.clamp(
            0.0, _filmstripController.position.maxScrollExtent),
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
      );
    } catch (_) {}
  }

  Widget _buildFilmstrip() {
    return SizedBox(
      height: 68,
      child: ListView.builder(
        controller: _filmstripController,
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        itemCount: widget.files.length,
        itemBuilder: (context, index) {
          final isActive = index == _currentIndex;
          final file = widget.files[index];
          return GestureDetector(
            onTap: () => _pageController.animateToPage(
              index,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
            ),
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: isActive ? 58 : 44,
              margin: const EdgeInsets.symmetric(horizontal: 2),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(5),
                border: Border.all(
                  color: isActive ? Colors.white : Colors.transparent,
                  width: 2,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(isActive ? 3 : 4),
                child: _filmstripThumb(index, file),
              ),
            ),
          );
        },
      ),
    );
  }

  /// Returns a thumbnail for the filmstrip, using the in-memory cache so
  /// repeated scrolls don't re-decrypt.
  Widget _filmstripThumb(int index, VaultFile file) {
    if (_thumbCache.containsKey(index)) {
      final bytes = _thumbCache[index];
      if (bytes == null) return Container(color: Colors.grey[850]);
      return Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true);
    }
    if (file.thumbnailPath == null) return Container(color: Colors.grey[850]);
    return FutureBuilder<Uint8List?>(
      future: ref
          .read(vaultProvider.notifier)
          .mediaManager
          .getDecryptedThumbnail(file.thumbnailPath!),
      builder: (_, snap) {
        if (snap.connectionState == ConnectionState.done) {
          // Write to cache on next microtask to avoid setState-during-build.
          Future.microtask(() {
            if (mounted && !_thumbCache.containsKey(index)) {
              setState(() => _thumbCache[index] = snap.data);
            }
          });
          if (snap.data != null) {
            return Image.memory(snap.data!,
                fit: BoxFit.cover, gaplessPlayback: true);
          }
        }
        return Container(color: Colors.grey[850]);
      },
    );
  }

  void _toggleToolbar() {
    setState(() => _showToolbar = !_showToolbar);
  }

  @override
  Widget build(BuildContext context) {
    final filterSettings = ref.watch(filterSettingsProvider);

    return Scaffold(
      // Transparent so the background-dim overlay controls the black level.
      backgroundColor: Colors.transparent,
      body: AnimatedBuilder(
        animation: _snapBackController,
        builder: (context, child) {
          final dragOffset = _currentDragOffset;
          // Background fades out as the image is dragged away (min 30% opacity).
          final bgOpacity = (1.0 - dragOffset.dy.abs() / 400.0).clamp(0.3, 1.0);

          return GestureDetector(
            onTap: _toggleToolbar,
            onDoubleTapDown: (details) =>
                setState(() => _doubleTapPos = details.localPosition),
            onDoubleTap: _handleDoubleTap,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Dimming background — separate from the pager so toolbars don't shift.
                Container(color: Colors.black.withOpacity(bgOpacity)),

                // Pager shifts as a unit with the drag offset.
                Transform.translate(
                  offset: dragOffset,
                  child: child,
                ),

                // Toolbars stay anchored — they don't follow the drag.
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 200),
                  top: _showToolbar ? 0 : -120,
                  left: 0,
                  right: 0,
                  child: _buildTopBar(),
                ),
                AnimatedPositioned(
                  duration: const Duration(milliseconds: 200),
                  // Extend hide distance to account for filmstrip height.
                  bottom: _showToolbar ? 0 : -200,
                  left: 0,
                  right: 0,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Filmstrip shown only when there are multiple photos.
                      if (widget.files.length > 1) _buildFilmstrip(),
                      _buildBottomToolbar(),
                    ],
                  ),
                ),

                if (_isSaving)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: Colors.white),
                          SizedBox(height: 16),
                          Text(
                            'Processing & Encrypting...',
                            style: TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          );
        },
        // PageView is the `child` passed through AnimatedBuilder so it isn't
        // rebuilt on every animation tick — only the Transform wrapper is.
        child: PageView.builder(
          controller: _pageController,
          onPageChanged: (index) {
            _zoomController.stop(); // cancel any in-flight zoom animation
            setState(() {
              _currentIndex = index;
              // Cancel any in-progress dismiss when the page flips.
              _dismissOffset = Offset.zero;
              _isDismissing = false;
            });
            ref.read(filterSettingsProvider.notifier).state =
                const FilterSettings();
            _preloadAround(index);
            _scrollFilmstripToIndex(index);
          },
          itemCount: widget.files.length,
          itemBuilder: (context, index) {
            final bytes = _imageCache[index];
            final isLoading = _loadingIndices.contains(index) && bytes == null;

            if (isLoading || bytes == null) {
              return Container(
                color: Colors.black,
                child: const Center(
                  child: CircularProgressIndicator(color: Colors.white),
                ),
              );
            }

            final imageView = InteractiveViewer(
              transformationController: _controllerFor(index),
              onInteractionStart: (details) {
                // Multi-finger (pinch) cancels any ongoing dismiss.
                if (details.pointerCount > 1 && _isDismissing) _snapBack();
              },
              onInteractionUpdate: (details) =>
                  _onInteractionUpdate(index, details),
              onInteractionEnd: (details) =>
                  _onInteractionEnd(index, details),
              minScale: 0.5,
              maxScale: 4.0,
              child: Center(
                // Hero tag matches 'media_${file.id}' used by _MediaTile in
                // gallery_screen.dart — this drives the shared-element zoom.
                child: Hero(
                  tag: 'media_${widget.files[index].id}',
                  child: Image.memory(bytes, fit: BoxFit.contain),
                ),
              ),
            );

            // Live colour filter applied only to the active page.
            return index == _currentIndex
                ? ColorFiltered(
                    colorFilter: filterSettings.colorFilter,
                    child: imageView,
                  )
                : imageView;
          },
        ),
      ),
    );
  }

  Widget _buildTopBar() {
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [Colors.black.withAlpha(180), Colors.transparent],
        ),
      ),
      child: SafeArea(
        child: Row(
          children: [
            IconButton(
              icon: const Icon(Icons.close, color: Colors.white, size: 28),
              onPressed: () {
                ref.read(filterSettingsProvider.notifier).state =
                    const FilterSettings();
                Navigator.of(context).pop();
              },
            ),
            Expanded(
              child: Center(
                child: widget.files.length > 1
                    ? Text(
                        '${_currentIndex + 1} / ${widget.files.length}',
                        style: const TextStyle(
                          color: Colors.white70,
                          fontSize: 14,
                        ),
                      )
                    : const SizedBox.shrink(),
              ),
            ),
            if (_currentFile.originalName != null)
              Padding(
                padding: const EdgeInsets.only(right: 16),
                child: Text(
                  _currentFile.originalName!,
                  style: const TextStyle(color: Colors.white70, fontSize: 14),
                  overflow: TextOverflow.ellipsis,
                ),
              )
            else
              const SizedBox(width: 48),
          ],
        ),
      ),
    );
  }

  Widget _buildBottomToolbar() {
    final isIntruderSelfie = _currentFile.type == 'intruder_selfie';
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.bottomCenter,
          end: Alignment.topCenter,
          colors: [Colors.black.withAlpha(200), Colors.transparent],
        ),
      ),
      child: SafeArea(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 16),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: [
              if (!isIntruderSelfie) ...[
                _ToolbarButton(
                  icon: Icons.crop,
                  label: 'Crop',
                  onTap: _showCropEditor,
                ),
                _ToolbarButton(
                  icon: Icons.tune,
                  label: 'Filters',
                  onTap: _showFilterEditor,
                ),
              ],
              _ToolbarButton(
                icon: Icons.delete_outline,
                label: 'Delete',
                onTap: _confirmDelete,
                color: Colors.red[300],
              ),
            ],
          ),
        ),
      ),
    );
  }

  void _showCropEditor() {
    final bytes = _currentBytes;
    if (bytes == null) return;
    HapticFeedback.mediumImpact();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _CropEditorScreen(
          imageBytes: bytes,
          onSave: _saveEditedImage,
        ),
      ),
    );
  }

  void _showFilterEditor() {
    final bytes = _currentBytes;
    if (bytes == null) return;
    HapticFeedback.mediumImpact();
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _LiveFilterSheet(
        imageBytes: bytes,
        onConfirm: (editedBytes) async {
          Navigator.pop(ctx);
          await _saveEditedImage(editedBytes);
        },
        onCancel: () {
          ref.read(filterSettingsProvider.notifier).state =
              const FilterSettings();
          Navigator.pop(ctx);
        },
      ),
    );
  }

  Future<void> _saveEditedImage(Uint8List newBytes) async {
    setState(() => _isSaving = true);
    final savedIndex = _currentIndex;
    try {
      final viewModel = ref.read(vaultProvider.notifier);
      await viewModel.mediaManager
          .replaceEncryptedMedia(_currentFile.path, newBytes);
      setState(() {
        _imageCache[savedIndex] = newBytes;
        _isSaving = false;
      });
      ref.read(filterSettingsProvider.notifier).state = const FilterSettings();
      await viewModel.loadFiles();
      if (mounted) {
        HapticFeedback.heavyImpact();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Row(children: [
              Icon(Icons.check_circle, color: Colors.green),
              SizedBox(width: 12),
              Text('Saved & Re-encrypted!'),
            ]),
            backgroundColor: Color(0xFF2a2a2a),
          ),
        );
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Failed to save: $e'),
          backgroundColor: Colors.red[700],
        ));
      }
    }
  }

  void _confirmDelete() {
    HapticFeedback.mediumImpact();
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Delete Photo'),
        content: const Text(
          'This will permanently delete this photo from your vault. '
          'This action cannot be undone.',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () async {
              Navigator.pop(ctx);
              await _deletePhoto();
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }

  Future<void> _deletePhoto() async {
    setState(() => _isSaving = true);
    try {
      final viewModel = ref.read(vaultProvider.notifier);
      await viewModel.mediaManager.deleteFile(_currentFile);
      await viewModel.loadFiles();
      if (mounted) {
        Navigator.of(context).pop();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('Photo deleted'),
            backgroundColor: Color(0xFF2a2a2a),
          ),
        );
      }
    } catch (e) {
      setState(() => _isSaving = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('Failed to delete: $e'),
          backgroundColor: Colors.red[700],
        ));
      }
    }
  }
}

// ============================================================================
// TOOLBAR BUTTON
// ============================================================================

class _ToolbarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final Color? color;

  const _ToolbarButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.color,
  });

  @override
  Widget build(BuildContext context) {
    final iconColor = color ?? Colors.white;
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 10),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.15),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: iconColor, size: 24),
            const SizedBox(height: 3),
            Text(
              label,
              style: TextStyle(color: iconColor, fontSize: 11),
            ),
          ],
        ),
      ),
    );
  }
}

// ============================================================================
// CROP EDITOR (extended_image with drag handles)
// ============================================================================

class _CropEditorScreen extends StatefulWidget {
  final Uint8List imageBytes;
  final Future<void> Function(Uint8List) onSave;

  const _CropEditorScreen({
    required this.imageBytes,
    required this.onSave,
  });

  @override
  State<_CropEditorScreen> createState() => _CropEditorScreenState();
}

class _CropEditorScreenState extends State<_CropEditorScreen> {
  final GlobalKey<ExtendedImageEditorState> _editorKey = GlobalKey<ExtendedImageEditorState>();
  bool _isProcessing = false;
  double? _aspectRatio; // null = free form

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: const Color(0xFF1C1C1E),
        foregroundColor: Colors.white,
        title: const Text('Crop'),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.pop(context),
        ),
        actions: [
          TextButton(
            onPressed: _isProcessing ? null : _applyCrop,
            child: Text(
              'Done',
              style: TextStyle(
                color: _isProcessing ? Colors.grey : Colors.blue,
                fontWeight: FontWeight.bold,
                fontSize: 16,
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          // Crop editor area
          Expanded(
            child: Stack(
              children: [
                ExtendedImage.memory(
                  widget.imageBytes,
                  fit: BoxFit.contain,
                  mode: ExtendedImageMode.editor,
                  extendedImageEditorKey: _editorKey,
                  cacheRawData: true,
                  initEditorConfigHandler: (state) {
                    return EditorConfig(
                      maxScale: 4.0,
                      cropRectPadding: const EdgeInsets.all(20),
                      hitTestSize: 20.0,
                      cropAspectRatio: _aspectRatio,
                      initCropRectType: InitCropRectType.imageRect,
                      cropLayerPainter: const EditorCropLayerPainter(),
                      cornerColor: Colors.white,
                      lineColor: Colors.white70,
                      lineHeight: 1.0,
                    );
                  },
                ),
                if (_isProcessing)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: CircularProgressIndicator(color: Colors.white),
                    ),
                  ),
              ],
            ),
          ),
          
          // Aspect ratio selector
          Container(
            color: const Color(0xFF1C1C1E),
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                _AspectButton(
                  label: 'Free',
                  isSelected: _aspectRatio == null,
                  onTap: () => _setAspectRatio(null),
                ),
                _AspectButton(
                  label: '1:1',
                  isSelected: _aspectRatio == 1.0,
                  onTap: () => _setAspectRatio(1.0),
                ),
                _AspectButton(
                  label: '4:3',
                  isSelected: _aspectRatio == 4 / 3,
                  onTap: () => _setAspectRatio(4 / 3),
                ),
                _AspectButton(
                  label: '16:9',
                  isSelected: _aspectRatio == 16 / 9,
                  onTap: () => _setAspectRatio(16 / 9),
                ),
                _AspectButton(
                  label: '9:16',
                  isSelected: _aspectRatio == 9 / 16,
                  onTap: () => _setAspectRatio(9 / 16),
                ),
              ],
            ),
          ),
          
          // Action buttons
          Container(
            color: const Color(0xFF1C1C1E),
            padding: const EdgeInsets.only(bottom: 20),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.spaceEvenly,
              children: [
                IconButton(
                  icon: const Icon(Icons.rotate_left, color: Colors.white),
                  onPressed: () {
                    _editorKey.currentState?.rotate(degree: -90);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.rotate_right, color: Colors.white),
                  onPressed: () {
                    _editorKey.currentState?.rotate(degree: 90);
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.flip, color: Colors.white),
                  onPressed: () {
                    _editorKey.currentState?.flip();
                  },
                ),
                IconButton(
                  icon: const Icon(Icons.refresh, color: Colors.white),
                  onPressed: () {
                    _editorKey.currentState?.reset();
                  },
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  void _setAspectRatio(double? ratio) {
    setState(() => _aspectRatio = ratio);
    // Force rebuild the editor by resetting
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _editorKey.currentState?.reset();
    });
  }

  Future<void> _applyCrop() async {
    final state = _editorKey.currentState;
    if (state == null) return;

    setState(() => _isProcessing = true);

    try {
      // Use extended_image's built-in crop function with the image library
      final Uint8List? croppedBytes = await cropImageDataWithDartLibrary(
        state: state,
      );
      
      if (croppedBytes == null) {
        throw Exception('Cropping failed');
      }

      // Navigate back and save
      if (mounted) {
        Navigator.pop(context);
        await widget.onSave(croppedBytes);
      }
    } catch (e) {
      setState(() => _isProcessing = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Crop failed: $e'),
            backgroundColor: Colors.red[700],
          ),
        );
      }
    }
  }
}

/// Crop image using the dart image library
/// Extended_image handles the UI, we just need the raw data and crop rect
Future<Uint8List?> cropImageDataWithDartLibrary({
  required ExtendedImageEditorState state,
}) async {
  final EditActionDetails? action = state.editAction;
  final Rect? cropRect = state.getCropRect();
  final Uint8List? rawImage = state.rawImageData;

  if (action == null || cropRect == null || rawImage == null) {
    return null;
  }

  // Decode image
  final img.Image? src = img.decodeImage(rawImage);
  if (src == null) return null;

  img.Image image = src;
  
  // Handle flip (extended_image only exposes flipY for horizontal flip)
  if (action.needFlip && action.flipY) {
    image = img.flip(image, direction: img.FlipDirection.horizontal);
  }

  // Handle crop.
  // getCropRect() already converts from screen/layout space to image pixel
  // coordinates by scaling with (physicalWidth / screenWidth) internally.
  // Using the rect directly (with rounding) is correct for all aspect ratios.
  if (action.needCrop) {
    final int x = cropRect.left.round().clamp(0, image.width  - 1);
    final int y = cropRect.top.round().clamp(0, image.height - 1);
    final int w = cropRect.width.round().clamp(1,  image.width  - x);
    final int h = cropRect.height.round().clamp(1, image.height - y);
    image = img.copyCrop(image, x: x, y: y, width: w, height: h);
  }

  // Encode to JPEG with high quality
  return Uint8List.fromList(img.encodeJpg(image, quality: 95));
}

class _AspectButton extends StatelessWidget {
  final String label;
  final bool isSelected;
  final VoidCallback onTap;

  const _AspectButton({
    required this.label,
    required this.isSelected,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: isSelected ? Colors.blue : Colors.transparent,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: isSelected ? Colors.blue : Colors.white30,
          ),
        ),
        child: Text(
          label,
          style: TextStyle(
            color: isSelected ? Colors.white : Colors.white70,
            fontWeight: isSelected ? FontWeight.bold : FontWeight.normal,
            fontSize: 13,
          ),
        ),
      ),
    );
  }
}

// ============================================================================
// LIVE FILTER SHEET (ColorFiltered real-time preview)
// ============================================================================

class _LiveFilterSheet extends ConsumerStatefulWidget {
  final Uint8List imageBytes;
  final Future<void> Function(Uint8List) onConfirm;
  final VoidCallback onCancel;

  const _LiveFilterSheet({
    required this.imageBytes,
    required this.onConfirm,
    required this.onCancel,
  });

  @override
  ConsumerState<_LiveFilterSheet> createState() => _LiveFilterSheetState();
}

class _LiveFilterSheetState extends ConsumerState<_LiveFilterSheet> {
  bool _isProcessing = false;

  @override
  Widget build(BuildContext context) {
    final filterSettings = ref.watch(filterSettingsProvider);
    
    return Container(
      height: MediaQuery.of(context).size.height * 0.9,
      decoration: const BoxDecoration(
        color: Color(0xFF1C1C1E),
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      child: Column(
        children: [
          // Handle
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white24,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          
          // Header
          Padding(
            padding: const EdgeInsets.all(16),
            child: Row(
              children: [
                TextButton(
                  onPressed: widget.onCancel,
                  child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
                ),
                const Expanded(
                  child: Text(
                    'Filters',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 18,
                      fontWeight: FontWeight.bold,
                    ),
                    textAlign: TextAlign.center,
                  ),
                ),
                TextButton(
                  onPressed: _isProcessing ? null : _applyFilters,
                  child: Text(
                    'Confirm',
                    style: TextStyle(
                      color: _isProcessing ? Colors.grey : Colors.blue,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
          ),
          
          // LIVE PREVIEW - ColorFiltered widget updates in real-time
          Expanded(
            child: Stack(
              alignment: Alignment.center,
              children: [
                Padding(
                  padding: const EdgeInsets.all(20),
                  child: ColorFiltered(
                    colorFilter: filterSettings.colorFilter,
                    child: Image.memory(
                      widget.imageBytes,
                      fit: BoxFit.contain,
                      gaplessPlayback: true, // Prevents flicker on rebuild
                    ),
                  ),
                ),
                if (_isProcessing)
                  Container(
                    color: Colors.black54,
                    child: const Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          CircularProgressIndicator(color: Colors.white),
                          SizedBox(height: 16),
                          Text(
                            'Baking filters into pixels...',
                            style: TextStyle(color: Colors.white),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
          
          // Sliders - update state DURING drag, not just on end
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              children: [
                _buildSlider(
                  icon: Icons.brightness_6,
                  label: 'Brightness',
                  value: filterSettings.brightness,
                  min: -1.0,
                  max: 1.0,
                  onChanged: (val) {
                    // Real-time update while dragging
                    ref.read(filterSettingsProvider.notifier).state =
                        filterSettings.copyWith(brightness: val);
                  },
                ),
                const SizedBox(height: 12),
                _buildSlider(
                  icon: Icons.contrast,
                  label: 'Contrast',
                  value: filterSettings.contrast,
                  min: 0.5,
                  max: 2.0,
                  onChanged: (val) {
                    ref.read(filterSettingsProvider.notifier).state =
                        filterSettings.copyWith(contrast: val);
                  },
                ),
                const SizedBox(height: 12),
                _buildSlider(
                  icon: Icons.water_drop,
                  label: 'Saturation',
                  value: filterSettings.saturation,
                  min: 0.0,
                  max: 2.0,
                  onChanged: (val) {
                    ref.read(filterSettingsProvider.notifier).state =
                        filterSettings.copyWith(saturation: val);
                  },
                ),
              ],
            ),
          ),
          
          // Reset button
          const SizedBox(height: 16),
          TextButton.icon(
            onPressed: () {
              ref.read(filterSettingsProvider.notifier).state = const FilterSettings();
            },
            icon: const Icon(Icons.refresh, color: Colors.white70, size: 18),
            label: const Text('Reset', style: TextStyle(color: Colors.white70)),
          ),
          
          const SizedBox(height: 30),
        ],
      ),
    );
  }

  Widget _buildSlider({
    required IconData icon,
    required String label,
    required double value,
    required double min,
    required double max,
    required ValueChanged<double> onChanged,
  }) {
    // Format display value
    String displayValue;
    if (min == -1.0 && max == 1.0) {
      displayValue = '${(value * 100).round()}%';
    } else if (min == 0.5 || min == 0.0) {
      displayValue = '${(value * 100).round()}%';
    } else {
      displayValue = value.toStringAsFixed(2);
    }

    return Row(
      children: [
        Icon(icon, color: Colors.white54, size: 20),
        const SizedBox(width: 12),
        SizedBox(
          width: 80,
          child: Text(
            label,
            style: const TextStyle(color: Colors.white70, fontSize: 13),
          ),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              activeTrackColor: Colors.blue,
              inactiveTrackColor: Colors.white24,
              thumbColor: Colors.white,
              trackHeight: 2,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
            ),
            child: Slider(
              value: value,
              min: min,
              max: max,
              onChanged: onChanged, // Updates in real-time!
            ),
          ),
        ),
        SizedBox(
          width: 50,
          child: Text(
            displayValue,
            style: const TextStyle(color: Colors.white54, fontSize: 12),
            textAlign: TextAlign.right,
          ),
        ),
      ],
    );
  }

  Future<void> _applyFilters() async {
    final filterSettings = ref.read(filterSettingsProvider);
    
    // If no changes, just close
    if (!filterSettings.hasChanges) {
      widget.onCancel();
      return;
    }

    setState(() => _isProcessing = true);

    try {
      // Decode the image
      final originalImage = img.decodeImage(widget.imageBytes);
      if (originalImage == null) {
        throw Exception('Failed to decode image');
      }

      // Apply filters to actual pixel data
      var processedImage = originalImage;

      // Apply brightness
      if (filterSettings.brightness != 0) {
        processedImage = img.adjustColor(
          processedImage,
          brightness: filterSettings.brightness,
        );
      }

      // Apply contrast
      if (filterSettings.contrast != 1) {
        processedImage = img.adjustColor(
          processedImage,
          contrast: filterSettings.contrast,
        );
      }

      // Apply saturation
      if (filterSettings.saturation != 1) {
        processedImage = img.adjustColor(
          processedImage,
          saturation: filterSettings.saturation,
        );
      }

      // Encode to JPEG
      final processedBytes = Uint8List.fromList(
        img.encodeJpg(processedImage, quality: 95),
      );

      // Save the result
      await widget.onConfirm(processedBytes);
    } catch (e) {
      setState(() => _isProcessing = false);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Filter application failed: $e'),
            backgroundColor: Colors.red[700],
          ),
        );
      }
    }
  }
}
