import 'dart:typed_data';
import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart' show kTouchSlop;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:video_player/video_player.dart';
import 'package:project_vault_67/features/vault/viewmodel/gallery_selection_provider.dart';
import 'package:project_vault_67/features/vault/viewmodel/vault_viewmodel.dart';
import 'package:project_vault_67/features/vault/view/photo_detail_screen.dart';
import 'package:project_vault_67/features/vault/view/video_player_screen.dart';

class GalleryScreen extends ConsumerStatefulWidget {
  const GalleryScreen({super.key});

  @override
  ConsumerState<GalleryScreen> createState() => _GalleryScreenState();
}

class _GalleryScreenState extends ConsumerState<GalleryScreen> {
  final ScrollController _scrollController = ScrollController();

  // ── Key on the grid viewport — used by _folderAtGlobal for hit-testing ────
  final GlobalKey _gridKey = GlobalKey();

  // ── Long-press preview / drag state machine ───────────────────────────────
  final GlobalKey<_MediaPreviewOverlayState> _previewKey = GlobalKey();
  OverlayEntry? _previewEntry;
  VaultFile? _previewFile;
  Offset? _dragStart;
  bool _inDrag = false;
  int? _dragHoverFolderId;

  // Drag-to-select ephemeral state
  Offset? _panStart;
  bool _isPanning = false;
  bool _dragSelectValue = false;
  int? _lastDragIndex;

  @override
  void dispose() {
    _scrollController.dispose();
    // Remove any live preview overlay so it doesn't outlive the gallery.
    _previewEntry?.remove();
    super.dispose();
  }

  // ── Preview / drag state machine ──────────────────────────────────────────

  /// Long-press started on [file]: insert the peek overlay.
  void _onPreviewStart(VaultFile file, Rect tileRect, Offset global,
      BuildContext tileContext) {
    _dismissPreview();
    final viewModel = ref.read(vaultProvider.notifier);
    final entry = OverlayEntry(
      builder: (_) => _MediaPreviewOverlay(
        key: _previewKey,
        file: file,
        viewModel: viewModel,
        onDismiss: _dismissPreview,
        originRect: tileRect,
        hostContext: tileContext,
        onMediaDragStart: _onMediaDragStart,
        onMediaDragUpdate: _onMediaDragUpdate,
        onMediaDragEnd: _onMediaDragEnd,
      ),
    );
    HapticFeedback.mediumImpact();
    setState(() {
      _previewEntry = entry;
      _previewFile = file;
      _dragStart = global;
      _inDrag = false;
      _dragHoverFolderId = null;
    });
    Overlay.of(context, rootOverlay: true).insert(entry);
  }

  /// Pointer moved while holding: transition to drag mode once past slop.
  void _onPreviewMove(Offset global) {
    if (_dragStart == null || _previewEntry == null) return;
    if (!_inDrag) {
      final delta = global - _dragStart!;
      if (delta.distance > kTouchSlop) {
        setState(() => _inDrag = true);
        HapticFeedback.lightImpact();
        _previewKey.currentState?.beginDrag(global);
      }
    }
    if (_inDrag) {
      _previewKey.currentState?.updateDrag(global);
      final contents = ref.read(vaultProvider);
      final folder = _folderAtGlobal(global, contents);
      if (folder?.id != _dragHoverFolderId) {
        setState(() => _dragHoverFolderId = folder?.id);
      }
    }
  }

  /// Pointer lifted: drop on folder (if dragging) or leave menu up (if still).
  void _onPreviewEnd(Offset global) {
    if (_inDrag) {
      final contents = ref.read(vaultProvider);
      final folder = _folderAtGlobal(global, contents);
      if (folder != null && _previewFile != null) {
        HapticFeedback.mediumImpact();
        ref
            .read(vaultProvider.notifier)
            .moveFilesToFolder([_previewFile!], folder.id);
      }
      _dismissPreview();
    } else {
      // Pure hold — leave the overlay up so the user can tap a menu item.
      setState(() => _dragStart = null);
    }
  }

  // ── Re-touch-to-drag handlers (post-hold release) ────────────────────────
  // When the user releases a long-press without moving (hold-still), the overlay
  // stays up with the menu visible. These handlers let the user then touch the
  // still-enlarged media and drag it to a folder — identical behaviour to the
  // continuous press-and-drag, reusing beginDrag / updateDrag / _onPreviewEnd.

  void _onMediaDragStart(Offset g) {
    if (_previewEntry == null || _previewFile == null) return;
    HapticFeedback.lightImpact();
    setState(() => _inDrag = true);
    _previewKey.currentState?.beginDrag(g);
    final contents = ref.read(vaultProvider);
    final folder = _folderAtGlobal(g, contents);
    if (folder?.id != _dragHoverFolderId) {
      setState(() => _dragHoverFolderId = folder?.id);
    }
  }

  void _onMediaDragUpdate(Offset g) {
    _previewKey.currentState?.updateDrag(g);
    final contents = ref.read(vaultProvider);
    final folder = _folderAtGlobal(g, contents);
    if (folder?.id != _dragHoverFolderId) {
      setState(() => _dragHoverFolderId = folder?.id);
    }
  }

  // Delegates to _onPreviewEnd — since _inDrag is now true, it resolves the
  // drop folder, moves the file if needed, and dismisses the overlay.
  void _onMediaDragEnd(Offset g) => _onPreviewEnd(g);

  /// Remove the overlay and reset all preview state.
  void _dismissPreview() {
    _previewEntry?.remove();
    if (mounted) {
      setState(() {
        _previewEntry = null;
        _previewFile = null;
        _inDrag = false;
        _dragStart = null;
        _dragHoverFolderId = null;
      });
    }
  }

  /// Returns the [VaultFolder] at screen position [global], or null.
  /// Only meaningful at root (folders only exist at root level).
  VaultFolder? _folderAtGlobal(Offset global, VaultContents contents) {
    if (!contents.isAtRoot) return null;
    final box =
        _gridKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return null;
    final local = box.globalToLocal(global);
    final index = _indexAtPosition(local, contents);
    if (index == null || index >= contents.folders.length) return null;
    return contents.folders[index];
  }

  // ── Drag-to-select helpers ─────────────────────────────────────────────────

  /// Returns the flat grid index (folders + files) at [localPosition],
  /// accounting for scroll offset and grid padding/spacing.
  int? _indexAtPosition(Offset localPosition, VaultContents contents) {
    final screenWidth = MediaQuery.of(context).size.width;
    // Grid padding: left=2, right=2; crossAxisSpacing=2 between 3 cols.
    final cellWidth = (screenWidth - 4.0 - 4.0) / 3.0; // (w - padL - padR - 2×gap) / 3
    final cellStep = cellWidth + 2.0;

    final scrollOffset =
        _scrollController.hasClients ? _scrollController.offset : 0.0;
    final relX = localPosition.dx - 2.0; // subtract left padding
    final relY = localPosition.dy + scrollOffset - 2.0; // subtract top padding

    if (relX < 0 || relY < 0) return null;

    final col = (relX / cellStep).floor().clamp(0, 2);
    final row = (relY / cellStep).floor();
    if (row < 0) return null;

    final index = row * 3 + col;
    final totalItems = contents.folders.length + contents.files.length;
    if (index < 0 || index >= totalItems) return null;
    return index;
  }

  void _handlePanStart(Offset localPosition, VaultContents contents,
      GallerySelectionNotifier selectionNotifier) {
    final index = _indexAtPosition(localPosition, contents);
    if (index == null) return;
    final foldersCount = contents.folders.length;
    if (index < foldersCount) return; // folder tile — skip
    final fileIndex = index - foldersCount;
    if (fileIndex >= contents.files.length) return;

    final fileId = contents.files[fileIndex].id;
    final sel = ref.read(gallerySelectionProvider);
    final newValue = !sel.ids.contains(fileId);

    HapticFeedback.lightImpact();
    setState(() {
      _isPanning = true;
      _dragSelectValue = newValue;
      _lastDragIndex = index;
    });

    // Toggle the tile we touched down on
    selectionNotifier.toggle(fileId);
  }

  void _handlePanUpdate(Offset localPosition, VaultContents contents,
      GallerySelectionNotifier selectionNotifier) {
    final index = _indexAtPosition(localPosition, contents);
    if (index == null || index == _lastDragIndex) return;

    final foldersCount = contents.folders.length;
    if (index < foldersCount) {
      setState(() => _lastDragIndex = index);
      return; // folder — skip but advance cursor
    }
    final fileIndex = index - foldersCount;
    if (fileIndex >= contents.files.length) return;

    setState(() => _lastDragIndex = index);

    final fileId = contents.files[fileIndex].id;
    final sel = ref.read(gallerySelectionProvider);
    final currentlySelected = sel.ids.contains(fileId);
    if (currentlySelected != _dragSelectValue) {
      HapticFeedback.selectionClick();
      selectionNotifier.toggle(fileId);
    }
  }

  // ── Build ──────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final contents = ref.watch(vaultProvider);
    final viewModel = ref.read(vaultProvider.notifier);
    final selection = ref.watch(gallerySelectionProvider);
    final selectionNotifier = ref.read(gallerySelectionProvider.notifier);
    final hasContent =
        contents.folders.isNotEmpty || contents.files.isNotEmpty;

    final selectedFiles =
        contents.files.where((f) => selection.ids.contains(f.id)).toList();
    final allFavorited = selectedFiles.isNotEmpty &&
        selectedFiles.every((f) => f.isFavorite);

    return PopScope(
      // Back gesture while in selection mode exits selection.
      // Back gesture while inside a folder navigates to root.
      canPop: contents.isAtRoot && !selection.active,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (selection.active) {
            selectionNotifier.exit();
          } else {
            viewModel.navigateToRoot();
          }
        }
      },
      child: Stack(
        children: [
          Column(
            children: [
              // ── Breadcrumb ──────────────────────────────────────────────
              if (!contents.isAtRoot)
                _Breadcrumb(
                  folderName: contents.currentFolderName ?? 'Folder',
                  onBack: () {
                    selectionNotifier.exit();
                    viewModel.navigateToRoot();
                  },
                ),

              // ── Grid ────────────────────────────────────────────────────
              Expanded(
                child: !hasContent
                    ? _emptyState(contents)
                    : Listener(
                        // Listener gives us raw pointer events to implement
                        // iOS-style drag-to-select without competing with the
                        // GridView's scroll gesture recogniser.
                        onPointerDown: selection.active
                            ? (event) {
                                final index = _indexAtPosition(
                                    event.localPosition, contents);
                                if (index == null) return;
                                final fc = contents.folders.length;
                                if (index >= fc &&
                                    (index - fc) <
                                        contents.files.length) {
                                  final fileId =
                                      contents.files[index - fc].id;
                                  final sel =
                                      ref.read(gallerySelectionProvider);
                                  setState(() {
                                    _panStart = event.localPosition;
                                    _dragSelectValue =
                                        !sel.ids.contains(fileId);
                                    _isPanning = false;
                                  });
                                }
                              }
                            : null,
                        onPointerMove: selection.active
                            ? (event) {
                                if (_panStart == null) return;
                                final delta =
                                    event.localPosition - _panStart!;
                                if (!_isPanning && delta.distance > 6) {
                                  _handlePanStart(event.localPosition,
                                      contents, selectionNotifier);
                                } else if (_isPanning) {
                                  _handlePanUpdate(event.localPosition,
                                      contents, selectionNotifier);
                                }
                              }
                            : null,
                        onPointerUp: selection.active
                            ? (_) => setState(() {
                                  _isPanning = false;
                                  _lastDragIndex = null;
                                  _panStart = null;
                                })
                            : null,
                        onPointerCancel: selection.active
                            ? (_) => setState(() {
                                  _isPanning = false;
                                  _lastDragIndex = null;
                                  _panStart = null;
                                })
                            : null,
                        child: GridView.builder(
                          key: _gridKey,
                          controller: _scrollController,
                          // Disable scroll while pan-selecting so the grid
                          // doesn't fight the drag gesture.
                          physics: _isPanning
                              ? const NeverScrollableScrollPhysics()
                              : const BouncingScrollPhysics(),
                          padding: const EdgeInsets.only(
                              left: 2, right: 2, top: 2, bottom: 100),
                          gridDelegate:
                              const SliverGridDelegateWithFixedCrossAxisCount(
                            crossAxisCount: 3,
                            crossAxisSpacing: 2,
                            mainAxisSpacing: 2,
                            childAspectRatio: 1.0,
                          ),
                          itemCount: contents.folders.length +
                              contents.files.length,
                          itemBuilder: (context, index) {
                            if (index < contents.folders.length) {
                              final folder = contents.folders[index];
                              return _FolderTile(
                                folder: folder,
                                selectionMode: selection.active,
                                isHovered:
                                    _dragHoverFolderId == folder.id,
                                onTap: selection.active
                                    ? null
                                    : () {
                                        selectionNotifier.exit();
                                        viewModel.navigateToFolder(folder);
                                      },
                                onRename: () => _showRenameDialog(
                                    context, viewModel, folder),
                                onDelete: () => _confirmDeleteFolder(
                                    context, viewModel, folder),
                              );
                            }
                            final file = contents.files[
                                index - contents.folders.length];
                            final isSelected =
                                selection.ids.contains(file.id);
                            return _MediaTile(
                              file: file,
                              files: contents.files,
                              viewModel: viewModel,
                              heroTag: 'media_${file.id}',
                              selectionMode: selection.active,
                              isSelected: isSelected,
                              onTap: selection.active
                                  ? () =>
                                      selectionNotifier.toggle(file.id)
                                  : null,
                              onPreviewStart: selection.active
                                  ? null
                                  : _onPreviewStart,
                              onPreviewMove: selection.active
                                  ? null
                                  : _onPreviewMove,
                              onPreviewEnd: selection.active
                                  ? null
                                  : _onPreviewEnd,
                            );
                          },
                        ),
                      ),
              ),
            ],
          ),

          // ── Selection action bar ─────────────────────────────────────────
          if (selection.active)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: _SelectionBar(
                count: selection.ids.length,
                allFavorited: allFavorited,
                onFavourite: () async {
                  if (selectedFiles.isEmpty) return;
                  await viewModel.setFavorite(selectedFiles, !allFavorited);
                  selectionNotifier.exit();
                },
                onMove: () =>
                    _showMovePicker(context, ref, viewModel, contents),
                onDelete: () => _confirmDeleteSelected(
                    context, ref, viewModel, contents),
              ),
            ),

          // ── FAB ──────────────────────────────────────────────────────────
          if (!selection.active)
            Positioned(
              bottom: 24,
              right: 24,
              child: _FabMenu(
                onImport: () => _pickAndImport(context, ref, viewModel),
                onNewFolder: () =>
                    _showCreateFolderDialog(context, viewModel),
              ),
            ),
        ],
      ),
    );
  }

  Widget _emptyState(VaultContents contents) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            contents.isAtRoot
                ? Icons.photo_library_outlined
                : Icons.folder_open,
            size: 80,
            color: Colors.white.withAlpha(77),
          ),
          const SizedBox(height: 16),
          Text(
            contents.isAtRoot ? 'Vault is empty' : 'Folder is empty',
            style: TextStyle(
                color: Colors.white.withAlpha(128), fontSize: 18),
          ),
          const SizedBox(height: 8),
          Text(
            'Tap + to add photos & videos',
            style:
                TextStyle(color: Colors.white.withAlpha(77), fontSize: 14),
          ),
        ],
      ),
    );
  }

  // ── Folder dialogs ────────────────────────────────────────────────────────

  void _showCreateFolderDialog(
      BuildContext context, VaultViewModel viewModel) {
    final ctrl = TextEditingController();
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('New Folder'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: CupertinoTextField(
            controller: ctrl,
            autofocus: true,
            placeholder: 'Folder name',
          ),
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          CupertinoDialogAction(
            child: const Text('Create'),
            onPressed: () async {
              Navigator.pop(ctx);
              if (ctrl.text.trim().isNotEmpty) {
                await viewModel.createFolder(ctrl.text);
              }
            },
          ),
        ],
      ),
    );
  }

  void _showRenameDialog(
      BuildContext context, VaultViewModel viewModel, VaultFolder folder) {
    final ctrl = TextEditingController(text: folder.name);
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Rename Folder'),
        content: Padding(
          padding: const EdgeInsets.only(top: 8),
          child: CupertinoTextField(
            controller: ctrl,
            autofocus: true,
          ),
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          CupertinoDialogAction(
            child: const Text('Rename'),
            onPressed: () async {
              Navigator.pop(ctx);
              if (ctrl.text.trim().isNotEmpty) {
                await viewModel.renameFolder(folder, ctrl.text);
              }
            },
          ),
        ],
      ),
    );
  }

  void _confirmDeleteFolder(
      BuildContext context, VaultViewModel viewModel, VaultFolder folder) {
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Delete Folder'),
        content: Text(
          'Delete "${folder.name}"? Its ${folder.itemCount} file(s) will be moved to the root vault.',
        ),
        actions: [
          CupertinoDialogAction(
            child: const Text('Cancel'),
            onPressed: () => Navigator.pop(ctx),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            child: const Text('Delete'),
            onPressed: () async {
              Navigator.pop(ctx);
              await viewModel.deleteFolder(folder);
            },
          ),
        ],
      ),
    );
  }

  // ── Move picker ───────────────────────────────────────────────────────────

  void _showMovePicker(BuildContext context, WidgetRef ref,
      VaultViewModel viewModel, VaultContents contents) {
    final selection = ref.read(gallerySelectionProvider);
    final selectedFiles =
        contents.files.where((f) => selection.ids.contains(f.id)).toList();
    if (selectedFiles.isEmpty) return;

    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => _MovePicker(
        selectedCount: selectedFiles.length,
        currentFolderId: contents.currentFolderId,
        viewModel: viewModel,
        onMoved: () {
          Navigator.pop(ctx);
          ref.read(gallerySelectionProvider.notifier).exit();
        },
        selectedFiles: selectedFiles,
      ),
    );
  }

  // ── Delete selected ───────────────────────────────────────────────────────

  void _confirmDeleteSelected(BuildContext context, WidgetRef ref,
      VaultViewModel viewModel, VaultContents contents) {
    final selection = ref.read(gallerySelectionProvider);
    final toDelete =
        contents.files.where((f) => selection.ids.contains(f.id)).toList();
    _confirmDeleteFiles(
      context,
      viewModel,
      toDelete,
      onBeforeDelete: () =>
          ref.read(gallerySelectionProvider.notifier).exit(),
    );
  }

  // ── Import ────────────────────────────────────────────────────────────────

  Future<void> _pickAndImport(
      BuildContext context, WidgetRef ref, VaultViewModel viewModel) async {
    final ps = await PhotoManager.requestPermissionExtend();
    if (!ps.isAuth && !ps.hasAccess) return;

    final albums = await PhotoManager.getAssetPathList(onlyAll: true);
    if (albums.isEmpty) return;

    final media = await albums[0].getAssetListRange(start: 0, end: 50);
    if (media.isEmpty) return;

    if (!context.mounted) return;
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1a1a1a),
      shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(20))),
      builder: (ctx) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 40,
            height: 4,
            margin: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
                color: Colors.white24,
                borderRadius: BorderRadius.circular(2)),
          ),
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: Text('Select Media to Import',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 18,
                    fontWeight: FontWeight.w600)),
          ),
          SizedBox(
            height: 400,
            child: GridView.builder(
              padding: const EdgeInsets.all(8),
              gridDelegate:
                  const SliverGridDelegateWithFixedCrossAxisCount(
                      crossAxisCount: 3,
                      crossAxisSpacing: 4,
                      mainAxisSpacing: 4),
              itemCount: media.length,
              itemBuilder: (c, i) => FutureBuilder<Uint8List?>(
                future: media[i].thumbnailData,
                builder: (c, snap) {
                  if (!snap.hasData) {
                    return Container(
                        color: Colors.grey[900],
                        child: const Center(
                            child: CircularProgressIndicator(
                                strokeWidth: 2)));
                  }
                  return GestureDetector(
                    onTap: () async {
                      final scaffold = ScaffoldMessenger.of(context);
                      Navigator.pop(ctx);
                      await _importAsset(scaffold, ref, viewModel, media[i]);
                    },
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(4),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Image.memory(snap.data!, fit: BoxFit.cover),
                          if (media[i].type == AssetType.video)
                            Positioned(
                              bottom: 4,
                              right: 4,
                              child: Container(
                                padding:
                                    const EdgeInsets.symmetric(
                                        horizontal: 4, vertical: 2),
                                decoration: BoxDecoration(
                                    color: Colors.black54,
                                    borderRadius:
                                        BorderRadius.circular(4)),
                                child: const Icon(Icons.play_arrow,
                                    color: Colors.white, size: 14),
                              ),
                            ),
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _importAsset(ScaffoldMessengerState scaffold, WidgetRef ref,
      VaultViewModel viewModel, AssetEntity asset) async {
    scaffold.showSnackBar(const SnackBar(
      content: Row(children: [
        SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(
                strokeWidth: 2, color: Colors.white)),
        SizedBox(width: 16),
        Text('Encrypting & Importing...'),
      ]),
      duration: Duration(seconds: 30),
    ));
    await viewModel.mediaManager.importAssets([asset],
        folderId: ref.read(vaultProvider).currentFolderId);
    await viewModel.loadFiles();
    scaffold.hideCurrentSnackBar();
    scaffold.showSnackBar(const SnackBar(
      content: Row(children: [
        Icon(Icons.check_circle, color: Colors.green),
        SizedBox(width: 12),
        Text('Securely Imported!'),
      ]),
      backgroundColor: Color(0xFF2a2a2a),
    ));
  }
}

// ── Breadcrumb ────────────────────────────────────────────────────────────

class _Breadcrumb extends StatelessWidget {
  final String folderName;
  final VoidCallback onBack;

  const _Breadcrumb({required this.folderName, required this.onBack});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onBack,
      child: Container(
        color: const Color(0xFF1a1a1a),
        padding:
            const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(
          children: [
            const Icon(Icons.arrow_back_ios_new,
                color: Colors.blue, size: 16),
            const SizedBox(width: 8),
            const Text('Vault',
                style: TextStyle(color: Colors.blue, fontSize: 15)),
            const Icon(Icons.chevron_right,
                color: Colors.grey, size: 18),
            Expanded(
              child: Text(
                folderName,
                style: const TextStyle(
                    color: Colors.white,
                    fontSize: 15,
                    fontWeight: FontWeight.w600),
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

// ── FAB with two actions ──────────────────────────────────────────────────

class _FabMenu extends StatefulWidget {
  final VoidCallback onImport;
  final VoidCallback onNewFolder;

  const _FabMenu({required this.onImport, required this.onNewFolder});

  @override
  State<_FabMenu> createState() => _FabMenuState();
}

class _FabMenuState extends State<_FabMenu>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  late final AnimationController _anim;
  late final Animation<double> _scale;

  @override
  void initState() {
    super.initState();
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 200));
    _scale = CurvedAnimation(parent: _anim, curve: Curves.easeOut);
  }

  @override
  void dispose() {
    _anim.dispose();
    super.dispose();
  }

  void _toggle() {
    setState(() => _open = !_open);
    if (_open) {
      _anim.forward();
    } else {
      _anim.reverse();
    }
  }

  void _act(VoidCallback fn) {
    setState(() => _open = false);
    _anim.reverse();
    fn();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        ScaleTransition(
          scale: _scale,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              _MiniAction(
                label: 'New Folder',
                icon: Icons.create_new_folder_outlined,
                onTap: () => _act(widget.onNewFolder),
              ),
              const SizedBox(height: 8),
              _MiniAction(
                label: 'Import Media',
                icon: Icons.photo_library_outlined,
                onTap: () => _act(widget.onImport),
              ),
              const SizedBox(height: 12),
            ],
          ),
        ),
        FloatingActionButton(
          onPressed: _toggle,
          backgroundColor: Colors.blue,
          child: AnimatedRotation(
            turns: _open ? 0.125 : 0,
            duration: const Duration(milliseconds: 200),
            child: const Icon(Icons.add, color: Colors.white),
          ),
        ),
      ],
    );
  }
}

class _MiniAction extends StatelessWidget {
  final String label;
  final IconData icon;
  final VoidCallback onTap;

  const _MiniAction(
      {required this.label, required this.icon, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          // Translucent rounded pill label — iOS style
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.55),
              borderRadius: BorderRadius.circular(14),
            ),
            child: Text(label,
                style:
                    const TextStyle(color: Colors.white, fontSize: 13)),
          ),
          const SizedBox(width: 8),
          // Translucent rounded icon button
          Container(
            width: 42,
            height: 42,
            decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.55),
                borderRadius: BorderRadius.circular(21)),
            child: Icon(icon, color: Colors.white, size: 20),
          ),
        ],
      ),
    );
  }
}

// ── Selection action bar — iOS layout: Favourite · count · Move · Trash ──

class _SelectionBar extends StatelessWidget {
  final int count;
  final bool allFavorited;
  final VoidCallback onFavourite;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  const _SelectionBar({
    required this.count,
    required this.allFavorited,
    required this.onFavourite,
    required this.onMove,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    final enabled = count > 0;
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.7),
        borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
      ),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 28),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.spaceEvenly,
        children: [
          // Favourite
          _BarButton(
            icon: allFavorited ? Icons.favorite : Icons.favorite_border,
            label: allFavorited ? 'Unfave' : 'Favourite',
            color: enabled
                ? (allFavorited ? Colors.red[300]! : Colors.white)
                : Colors.white30,
            onTap: enabled ? onFavourite : null,
          ),

          // Count — centre
          Expanded(
            child: Center(
              child: Text(
                '$count selected',
                style: const TextStyle(
                    color: Colors.white, fontWeight: FontWeight.w600),
              ),
            ),
          ),

          // Move
          _BarButton(
            icon: Icons.drive_file_move_outlined,
            label: 'Move',
            color: enabled ? Colors.white : Colors.white30,
            onTap: enabled ? onMove : null,
          ),

          const SizedBox(width: 4),

          // Trash
          _BarButton(
            icon: Icons.delete_outline,
            label: 'Delete',
            color: enabled ? Colors.red[300]! : Colors.white30,
            onTap: enabled ? onDelete : null,
          ),
        ],
      ),
    );
  }
}

/// Small icon+label button used inside the selection bar.
class _BarButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final Color color;
  final VoidCallback? onTap;

  const _BarButton({
    required this.icon,
    required this.label,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, color: color, size: 24),
          const SizedBox(height: 3),
          Text(label,
              style: TextStyle(color: color, fontSize: 11)),
        ],
      ),
    );
  }
}

// ── Move picker sheet ─────────────────────────────────────────────────────

class _MovePicker extends ConsumerWidget {
  final int selectedCount;
  final int? currentFolderId;
  final VaultViewModel viewModel;
  final List<VaultFile> selectedFiles;
  final VoidCallback onMoved;

  const _MovePicker({
    required this.selectedCount,
    required this.currentFolderId,
    required this.viewModel,
    required this.selectedFiles,
    required this.onMoved,
  });

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final contents = ref.watch(vaultProvider);
    final allFolders = contents.folders;

    return SafeArea(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text(
              'Move $selectedCount item${selectedCount > 1 ? 's' : ''} to…',
              style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w600),
            ),
          ),
          if (currentFolderId != null)
            ListTile(
              leading: const Icon(Icons.home_outlined, color: Colors.white70),
              title: const Text('Vault (root)',
                  style: TextStyle(color: Colors.white)),
              onTap: () async {
                await viewModel.moveFilesToFolder(selectedFiles, null);
                onMoved();
              },
            ),
          ...allFolders
              .where((f) => f.id != currentFolderId)
              .map((f) => ListTile(
                    leading: const Icon(Icons.folder,
                        color: Colors.amber),
                    title: Text(f.name,
                        style:
                            const TextStyle(color: Colors.white)),
                    subtitle: Text('${f.itemCount} items',
                        style: const TextStyle(
                            color: Colors.grey, fontSize: 12)),
                    onTap: () async {
                      await viewModel.moveFilesToFolder(
                          selectedFiles, f.id);
                      onMoved();
                    },
                  )),
          if (allFolders.where((f) => f.id != currentFolderId).isEmpty &&
              currentFolderId == null)
            Padding(
              padding: const EdgeInsets.all(24),
              child: Text(
                'No folders yet — create one with the + button.',
                style: TextStyle(
                    color: Colors.white.withAlpha(128), fontSize: 14),
                textAlign: TextAlign.center,
              ),
            ),
          const SizedBox(height: 8),
        ],
      ),
    );
  }
}

// ── Folder tile ───────────────────────────────────────────────────────────

class _FolderTile extends StatelessWidget {
  final VaultFolder folder;
  final bool selectionMode;
  /// True when the user is dragging a file over this folder tile.
  /// Driven by [_GalleryScreenState._dragHoverFolderId] — the DragTarget
  /// wrapper was removed in Phase E in favour of manual hit-testing.
  final bool isHovered;
  final VoidCallback? onTap;
  final VoidCallback onRename;
  final VoidCallback onDelete;

  const _FolderTile({
    required this.folder,
    required this.selectionMode,
    required this.isHovered,
    required this.onTap,
    required this.onRename,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return CupertinoContextMenu(
      enableHapticFeedback: true,
      actions: [
        CupertinoContextMenuAction(
          trailingIcon: CupertinoIcons.pencil,
          onPressed: () {
            Navigator.pop(context);
            onRename();
          },
          child: const Text('Rename'),
        ),
        CupertinoContextMenuAction(
          isDestructiveAction: true,
          trailingIcon: CupertinoIcons.delete,
          onPressed: () {
            Navigator.pop(context);
            onDelete();
          },
          child: const Text('Delete'),
        ),
      ],
      child: GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          decoration: BoxDecoration(
            color: isHovered
                ? Colors.blue.withAlpha(60)
                : const Color(0xFF2a2a2a),
            border: isHovered
                ? Border.all(color: Colors.blue, width: 2)
                : null,
          ),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(
                Icons.folder,
                color: isHovered ? Colors.blue : Colors.amber[300],
                size: 44,
              ),
              const SizedBox(height: 4),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 4),
                child: Text(
                  folder.name,
                  style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w500),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.center,
                ),
              ),
              Text(
                '${folder.itemCount}',
                style: TextStyle(
                    color: Colors.white.withAlpha(128), fontSize: 10),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

// ── Media tile ────────────────────────────────────────────────────────────
//
// Normal mode:  tap → open media (Hero zoom transition)
//               long-press → peek preview with Favourite / Move / Delete menu;
//                            dragging the enlarged preview drags the file to a
//                            folder (OverlayEntry Draggable handoff)
//
// Select mode:  tap → toggle in/out of selection set
//               drag → bulk-select (handled by Listener in the parent)

class _MediaTile extends StatelessWidget {
  final VaultFile file;
  final List<VaultFile> files;
  final VaultViewModel viewModel;
  final String heroTag;
  final bool selectionMode;
  final bool isSelected;
  final VoidCallback? onTap;

  // ── Long-press preview callbacks (null in selection mode) ──────────────
  /// Called when the long-press threshold is reached.
  final void Function(VaultFile, Rect, Offset, BuildContext)? onPreviewStart;
  /// Called on each pointer-move while the long-press is held.
  final void Function(Offset)? onPreviewMove;
  /// Called when the pointer is released.
  final void Function(Offset)? onPreviewEnd;

  const _MediaTile({
    required this.file,
    required this.files,
    required this.viewModel,
    required this.heroTag,
    required this.selectionMode,
    required this.isSelected,
    required this.onTap,
    this.onPreviewStart,
    this.onPreviewMove,
    this.onPreviewEnd,
  });

  @override
  Widget build(BuildContext context) {
    // Hero wraps only the thumbnail image so the shared-element zoom
    // matches between the grid cell and the full-screen viewer.
    final thumbnail = Hero(
      tag: heroTag,
      child: _EncryptedThumbnail(file: file, viewModel: viewModel),
    );

    final tile = GestureDetector(
      onTap: onTap ?? () => _openMedia(context),
      child: Stack(
        fit: StackFit.expand,
        children: [
          thumbnail,
          // Selection overlay
          if (selectionMode)
            Container(
              color: isSelected
                  ? Colors.blue.withAlpha(80)
                  : Colors.black.withAlpha(40),
            ),
          if (selectionMode)
            Positioned(
              top: 4,
              right: 4,
              child: Icon(
                isSelected
                    ? Icons.check_circle
                    : Icons.radio_button_unchecked,
                color: isSelected ? Colors.blue : Colors.white70,
                size: 22,
              ),
            ),
          // Favourite heart badge (normal mode only)
          if (file.isFavorite && !selectionMode)
            Positioned(
              bottom: 4,
              left: 4,
              child: Icon(
                Icons.favorite,
                color: Colors.red[400],
                size: 16,
                shadows: const [
                  Shadow(color: Colors.black54, blurRadius: 4),
                ],
              ),
            ),
          // Intruder selfie badge
          if (file.type == 'intruder_selfie' && !selectionMode)
            Positioned(
              top: 4,
              right: 4,
              child: Container(
                padding: const EdgeInsets.all(3),
                decoration: BoxDecoration(
                    color: Colors.red[700], shape: BoxShape.circle),
                child: const Icon(Icons.warning_rounded,
                    color: Colors.white, size: 12),
              ),
            ),
          // Video badge
          if (file.type == 'video' && !selectionMode)
            Positioned(
              bottom: 4,
              right: 4,
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 4, vertical: 2),
                decoration: BoxDecoration(
                    color: Colors.black.withAlpha(180),
                    borderRadius: BorderRadius.circular(4)),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.play_arrow, color: Colors.white, size: 10),
                    SizedBox(width: 2),
                    Text('VIDEO',
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: 9,
                            fontWeight: FontWeight.w500)),
                  ],
                ),
              ),
            ),
        ],
      ),
    );

    // ── Selection mode: plain tile, tap toggles, drag handled by parent ───
    if (selectionMode) return tile;

    // ── Normal mode: one continuous long-press gesture ────────────────────
    //
    // Hold still → peek overlay + menu (release keeps menu for tapping).
    // Hold + move → same gesture transitions into drag mode; the overlay
    // shrinks to a small follow-finger thumbnail that can be dropped on a
    // folder.  All routing is delegated to _GalleryScreenState via the three
    // onPreview* callbacks.
    return GestureDetector(
      onLongPressStart: (details) {
        final box = context.findRenderObject() as RenderBox;
        final origin = box.localToGlobal(Offset.zero) & box.size;
        onPreviewStart?.call(file, origin, details.globalPosition, context);
      },
      onLongPressMoveUpdate: (details) {
        onPreviewMove?.call(details.globalPosition);
      },
      onLongPressEnd: (details) {
        onPreviewEnd?.call(details.globalPosition);
      },
      child: tile,
    );
  }

  void _openMedia(BuildContext context) {
    if (file.type == 'video') {
      Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => VideoPlayerScreen(file: file)));
      return;
    }
    final imageFiles = files.where((f) => f.type != 'video').toList();
    final idx = imageFiles.indexWhere((f) => f.id == file.id);
    Navigator.of(context).push(PageRouteBuilder(
      opaque: false,
      barrierColor: Colors.transparent,
      pageBuilder: (_, _, _) => PhotoDetailScreen(
          files: imageFiles, initialIndex: idx >= 0 ? idx : 0),
      transitionsBuilder: (_, anim, _, child) =>
          FadeTransition(opacity: anim, child: child),
      transitionDuration: const Duration(milliseconds: 300),
    ));
  }
}

// ── Delete helper (used by selection bar and long-press preview) ──────────

/// Shows a Cupertino confirm dialog then deletes [files] and reloads.
/// [onBeforeDelete] fires after the user confirms but before deletion starts
/// (used by the selection bar to exit selection mode first).
void _confirmDeleteFiles(
    BuildContext context, VaultViewModel viewModel, List<VaultFile> files,
    {VoidCallback? onBeforeDelete}) {
  final count = files.length;
  showCupertinoDialog(
    context: context,
    builder: (ctx) => CupertinoAlertDialog(
      title: Text('Delete $count Item${count > 1 ? 's' : ''}'),
      content: const Text(
          'Selected files will be permanently deleted. This cannot be undone.'),
      actions: [
        CupertinoDialogAction(
          child: const Text('Cancel'),
          onPressed: () => Navigator.pop(ctx),
        ),
        CupertinoDialogAction(
          isDestructiveAction: true,
          child: const Text('Delete'),
          onPressed: () async {
            Navigator.pop(ctx);
            onBeforeDelete?.call();
            for (final f in files) {
              await viewModel.mediaManager.deleteFile(f);
            }
            await viewModel.loadFiles();
          },
        ),
      ],
    ),
  );
}

// ── Media preview overlay widget ──────────────────────────────────────────

class _MediaPreviewOverlay extends ConsumerStatefulWidget {
  final VaultFile file;
  final VaultViewModel viewModel;
  final VoidCallback onDismiss;

  /// Global rect of the pressed tile — used to grow the preview from its origin.
  final Rect originRect;

  /// The tile's BuildContext, kept alive for presenting modals from outside the
  /// root overlay (so sheets/dialogs render in front of the preview, not behind).
  final BuildContext hostContext;

  // Re-touch-to-drag callbacks fired by the pan GestureDetector on the media.
  final void Function(Offset)? onMediaDragStart;
  final void Function(Offset)? onMediaDragUpdate;
  final void Function(Offset)? onMediaDragEnd;

  const _MediaPreviewOverlay({
    super.key,
    required this.file,
    required this.viewModel,
    required this.onDismiss,
    required this.originRect,
    required this.hostContext,
    this.onMediaDragStart,
    this.onMediaDragUpdate,
    this.onMediaDragEnd,
  });

  @override
  ConsumerState<_MediaPreviewOverlay> createState() =>
      _MediaPreviewOverlayState();
}

class _MediaPreviewOverlayState extends ConsumerState<_MediaPreviewOverlay>
    with TickerProviderStateMixin {
  // ── Drag-mode state (Phase E) ─────────────────────────────────────────────
  /// True while the finger is moving (drag mode): the peek layout fades out
  /// and the small floating thumbnail follows the finger.
  bool _drag = false;

  /// Current finger position in global screen coordinates during drag.
  Offset? _dragPos;

  /// Tracks the last pan position so onPanEnd (which carries no position) can
  /// forward the drop location to the gallery.
  Offset? _panGlobal;

  // ── Grow-from-tile animation ──────────────────────────────────────────────

  /// True once the media box's natural (at-rest) rect has been measured.
  bool _measured = false;

  /// Guard so dismiss() is called at most once.
  bool _removed = false;

  /// Guard so only the first menu action (Favourite / Move / Delete) fires,
  /// preventing a simultaneous multi-touch from triggering two actions.
  bool _actionTaken = false;

  /// The media box's global rect in its natural column position.
  /// Measured after the first layout via _mediaKey.
  Rect? _restRect;

  /// Key on the media ClipRRect so we can read its post-layout global rect.
  final GlobalKey _mediaKey = GlobalKey();

  /// 0 → preview at tile origin; 1 → preview at rest (column) position.
  late final AnimationController _anim;
  late final Animation<double> _animCurved;

  /// Drives the small drag thumbnail: 0 → invisible/small; 1 → full-opacity.
  late final AnimationController _dragAnim;

  Uint8List? _thumbBytes;
  Uint8List? _fullBytes;
  VideoPlayerController? _videoController;
  bool _videoReady = false;

  @override
  void initState() {
    super.initState();

    // ── Flicker fix: seed thumbnail synchronously from the in-memory cache
    // so the very first frame of the grow-in shows the real image, not grey.
    if (widget.file.thumbnailPath != null) {
      _thumbBytes =
          widget.viewModel.mediaManager.peekThumbnail(widget.file.thumbnailPath!);
    }

    _anim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 240),
    );
    _animCurved = _anim.drive(CurveTween(curve: Curves.easeOutCubic));
    _animCurved.addListener(() {
      if (mounted) setState(() {});
    });

    _dragAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 150),
    );

    // Measure the media box after the first layout, then play the grow-in.
    WidgetsBinding.instance
        .addPostFrameCallback((_) => _measureAndAnimate());
    _loadMedia();
  }

  // ── Public methods called by _GalleryScreenState ──────────────────────────

  /// Switches the overlay from peek mode to drag mode.
  /// [g] is the current global finger position.
  void beginDrag(Offset g) {
    if (!mounted) return;
    _videoController?.pause();
    setState(() {
      _drag = true;
      _dragPos = g;
    });
    _dragAnim.forward();
  }

  /// Updates the drag thumbnail position.
  void updateDrag(Offset g) {
    if (mounted) setState(() => _dragPos = g);
  }

  /// Reads the media box's global rect from the layout and starts the animation.
  void _measureAndAnimate() {
    if (!mounted) return;
    final box = _mediaKey.currentContext?.findRenderObject() as RenderBox?;
    if (box == null) return;
    _restRect = box.localToGlobal(Offset.zero) & box.size;
    setState(() => _measured = true);
    _anim.forward();
  }

  Future<void> _loadMedia() async {
    final vm = widget.viewModel;
    final file = widget.file;

    // Thumbnail — almost always already cached, returns instantly.
    if (file.thumbnailPath != null) {
      final tb =
          await vm.mediaManager.getDecryptedThumbnail(file.thumbnailPath!);
      if (mounted) setState(() => _thumbBytes = tb);
    }

    if (file.type == 'video') {
      await _initVideo();
    } else {
      // Decrypt full-res image in background; thumbnail is shown meanwhile.
      try {
        final fb = await vm.mediaManager.getDecryptedMedia(file.path);
        if (mounted) setState(() => _fullBytes = fb);
      } catch (_) {}
    }
  }

  Future<void> _initVideo() async {
    try {
      final vm = widget.viewModel;
      final baseUrl = await vm.mediaManager.startServer();
      final abs =
          await vm.mediaManager.resolveAbsolutePath(widget.file.path);
      final url = '$baseUrl/video/${Uri.encodeComponent(abs)}';
      final ctrl = VideoPlayerController.networkUrl(Uri.parse(url));
      await ctrl.setLooping(true);
      await ctrl.setVolume(0);
      await ctrl.initialize();
      if (!mounted) {
        ctrl.dispose();
        return;
      }
      setState(() {
        _videoController = ctrl;
        _videoReady = true;
      });
      await ctrl.play();
    } catch (_) {}
  }

  @override
  void dispose() {
    _anim.dispose();
    _dragAnim.dispose();
    _videoController?.dispose();
    super.dispose();
  }

  void _dismiss() => widget.onDismiss();

  /// Reverses the grow animation then removes the overlay.
  void _animateDismiss() {
    if (_removed) return;
    _removed = true;
    if (!_measured || _anim.value == 0.0) {
      _dismiss();
      return;
    }
    _anim.reverse().then(
      (_) { if (mounted) _dismiss(); },
      onError: (_) {},  // Suppress TickerCanceled if widget disposed mid-reverse
    );
  }

  @override
  Widget build(BuildContext context) {
    final screen = MediaQuery.of(context).size;
    final screenWidth = screen.width;
    final screenHeight = screen.height;
    // Menu card: 3 rows × ~52px + 2 dividers ≈ 188px; add gap + breathing room.
    const menuEst = 190.0;
    const gap = 20.0;
    const vBreathing = 80.0;
    final maxFromHeight = screenHeight - menuEst - gap - vBreathing;
    final previewSize = (screenWidth * 0.72)
        .clamp(0.0, maxFromHeight > 0 ? maxFromHeight : screenWidth * 0.72);

    // Small drag thumbnail — clearly smaller than the peek preview so the
    // destination folders are visible while dragging.
    final dragSize = screenWidth * 0.32;

    final file = widget.file;
    final vm = widget.viewModel;
    final isFav = file.isFavorite;
    // t: 0 = tile-origin; 1 = rest position (eased).
    final t = _animCurved.value;

    // ── Media content ─────────────────────────────────────────────────
    //
    // The thumbnail is kept as a persistent base layer so that when the
    // full-res image / video arrives (setState → new bytes / _videoReady),
    // the new content draws ON TOP rather than replacing the widget —
    // eliminating the black gap that `Image.memory` paints while decoding a
    // new provider.  `gaplessPlayback: true` further suppresses the blank
    // frame on same-element provider swaps (mirrors _EncryptedThumbnail).
    final thumb = _thumbBytes;
    final Widget mediaWidget = Stack(
      fit: StackFit.expand,
      children: [
        // Base: thumbnail (always present while the overlay is alive).
        if (thumb != null)
          Image.memory(thumb, fit: BoxFit.cover, gaplessPlayback: true)
        else
          Container(color: Colors.grey[900]),
        // Full-res image — layered on top once decrypted (photos only).
        if (file.type != 'video' && _fullBytes != null)
          Image.memory(_fullBytes!, fit: BoxFit.cover, gaplessPlayback: true),
        // Video — layered on top once the player is ready (covers the thumb).
        if (file.type == 'video' && _videoReady && _videoController != null)
          FittedBox(
            fit: BoxFit.cover,
            child: SizedBox(
              width: _videoController!.value.size.width,
              height: _videoController!.value.size.height,
              child: VideoPlayer(_videoController!),
            ),
          ),
      ],
    );

    // Media box carries the GlobalKey so we can measure its rest position.
    final mediaBox = ClipRRect(
      key: _mediaKey,
      borderRadius: BorderRadius.circular(12),
      child: SizedBox(
        width: previewSize,
        height: previewSize,
        child: RepaintBoundary(child: mediaWidget),
      ),
    );

    // Grow-from-tile: Transform interpolates from originRect → restRect.
    Widget animatedMedia;
    if (_measured) {
      final rr = _restRect!;
      // Scale from tile width to preview width; translate from tile centre to rest centre.
      final tileScale = widget.originRect.width / rr.width;
      final scale = tileScale + (1.0 - tileScale) * t;
      final dx = (widget.originRect.center.dx - rr.center.dx) * (1.0 - t);
      final dy = (widget.originRect.center.dy - rr.center.dy) * (1.0 - t);
      animatedMedia = Transform.translate(
        offset: Offset(dx, dy),
        child: Transform.scale(scale: scale, child: mediaBox),
      );
    } else {
      // Invisible before measurement so postFrameCallback can read the rest rect.
      animatedMedia = Opacity(opacity: 0.0, child: mediaBox);
    }

    // Drag thumbnail image bytes (prefer full-res if available).
    final dragImageBytes = _fullBytes ?? _thumbBytes;

    return Material(
      color: Colors.transparent,
      child: Stack(
        children: [
          // ── Scrim: full-screen dismiss barrier ─────────────────────────
          // Fades to transparent when drag starts so folders show through.
          IgnorePointer(
            ignoring: _drag,
            child: AnimatedOpacity(
              opacity: _drag ? 0.0 : 1.0,
              duration: const Duration(milliseconds: 150),
              child: GestureDetector(
                onTap: _animateDismiss,
                child: Container(
                  color: Colors.black.withOpacity(t * 0.65),
                ),
              ),
            ),
          ),

          // ── Peek layout: centred media + menu ──────────────────────────
          // Fades out when drag starts; replaced by the floating thumbnail.
          // No outer IgnorePointer here — the pan GestureDetector on the
          // enlarged media must stay hit-testable after _drag flips true so
          // re-touch-to-drag can begin without lifting the finger first.
          // RepaintBoundary lets AnimatedOpacity composite a single layer so
          // Impeller's CanAcceptOpacity check always passes (no log spam).
          AnimatedOpacity(
            opacity: _drag ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 150),
            child: RepaintBoundary(
              child: Center(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      // Enlarged media — pan gesture enables re-touch-to-drag
                      // after the user releases the initial long-press hold.
                      GestureDetector(
                        behavior: HitTestBehavior.opaque,
                        onPanStart: (d) {
                          _panGlobal = d.globalPosition;
                          widget.onMediaDragStart?.call(d.globalPosition);
                        },
                        onPanUpdate: (d) {
                          _panGlobal = d.globalPosition;
                          widget.onMediaDragUpdate?.call(d.globalPosition);
                        },
                        onPanEnd: (_) {
                          if (_panGlobal != null) {
                            widget.onMediaDragEnd?.call(_panGlobal!);
                          }
                        },
                        child: animatedMedia,
                      ),

                      // Gap between media and menu.
                      const SizedBox(height: 20),

                      // Menu — fades in with the grow animation (t: 0→1).
                      // Blocked from interaction while dragging.
                      IgnorePointer(
                        ignoring: _drag,
                        child: Opacity(
                          opacity: t,
                          child: _PreviewMenuCard(
                            isFavorite: isFav,
                            onFavourite: () async {
                              // One-shot guard: prevents multi-touch double-fire.
                              if (_actionTaken) return;
                              _actionTaken = true;
                              _animateDismiss();
                              await vm.setFavorite([file], !isFav);
                            },
                            onMove: () {
                              if (_actionTaken) return;
                              _actionTaken = true;
                              // Read folderId NOW before the overlay is removed.
                              final folderId =
                                  ref.read(vaultProvider).currentFolderId;
                              // Dismiss overlay FIRST so the sheet appears in
                              // front (root-overlay sits above Navigator routes).
                              _dismiss();
                              showModalBottomSheet(
                                context: widget.hostContext,
                                backgroundColor: const Color(0xFF1C1C1E),
                                shape: const RoundedRectangleBorder(
                                    borderRadius: BorderRadius.vertical(
                                        top: Radius.circular(20))),
                                builder: (ctx) => _MovePicker(
                                  selectedCount: 1,
                                  currentFolderId: folderId,
                                  viewModel: vm,
                                  onMoved: () => Navigator.pop(ctx),
                                  selectedFiles: [file],
                                ),
                              );
                            },
                            onDelete: () {
                              if (_actionTaken) return;
                              _actionTaken = true;
                              // Dismiss overlay FIRST so the dialog appears in
                              // front (root-overlay sits above Navigator routes).
                              _dismiss();
                              _confirmDeleteFiles(
                                widget.hostContext,
                                vm,
                                [file],
                              );
                            },
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

          // ── Drag thumbnail: small image that follows the finger ─────────
          // Shown only once drag mode is active (_drag = true).
          // Scales 0.7→1.0 and fades 0→1 via _dragAnim so it appears to
          // "grow out" of the shrinking peek preview.
          if (_drag && _dragPos != null)
            Positioned(
              left: _dragPos!.dx - dragSize / 2,
              top: _dragPos!.dy - dragSize / 2,
              child: IgnorePointer(
                child: AnimatedBuilder(
                  animation: _dragAnim,
                  builder: (_, child) => Opacity(
                    opacity: _dragAnim.value,
                    child: Transform.scale(
                      scale: 0.7 + 0.3 * _dragAnim.value,
                      child: child,
                    ),
                  ),
                  child: RepaintBoundary(
                    child: Container(
                      width: dragSize,
                      height: dragSize,
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(12),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withAlpha(120),
                            blurRadius: 24,
                            spreadRadius: 4,
                            offset: const Offset(0, 8),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(12),
                        child: dragImageBytes != null
                            ? Image.memory(dragImageBytes, fit: BoxFit.cover)
                            : Container(color: Colors.grey[800]),
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      ),
    );
  }
}

// ── Preview action menu card ──────────────────────────────────────────────

/// Translucent rounded card shown below the enlarged preview media.
/// Visual style matches _SelectionBar (dark, rounded-16, Favourite/Move/Delete).
class _PreviewMenuCard extends StatelessWidget {
  final bool isFavorite;
  final VoidCallback onFavourite;
  final VoidCallback onMove;
  final VoidCallback onDelete;

  const _PreviewMenuCard({
    required this.isFavorite,
    required this.onFavourite,
    required this.onMove,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      width: double.infinity,
      decoration: BoxDecoration(
        color: Colors.black.withOpacity(0.75),
        borderRadius: BorderRadius.circular(16),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _menuRow(
            icon: isFavorite ? Icons.favorite : Icons.favorite_border,
            label: isFavorite ? 'Remove Favourite' : 'Favourite',
            color: isFavorite ? Colors.red[300]! : Colors.white,
            onTap: onFavourite,
          ),
          Divider(
              color: Colors.white.withOpacity(0.12),
              height: 1,
              indent: 20,
              endIndent: 20),
          _menuRow(
            icon: Icons.drive_file_move_outlined,
            label: 'Move to Folder',
            color: Colors.white,
            onTap: onMove,
          ),
          Divider(
              color: Colors.white.withOpacity(0.12),
              height: 1,
              indent: 20,
              endIndent: 20),
          _menuRow(
            icon: Icons.delete_outline,
            label: 'Delete',
            color: Colors.red[300]!,
            onTap: onDelete,
          ),
        ],
      ),
    );
  }

  Widget _menuRow({
    required IconData icon,
    required String label,
    required Color color,
    required VoidCallback onTap,
  }) {
    return GestureDetector(
      onTap: onTap,
      child: Padding(
        padding:
            const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        child: Row(
          children: [
            Icon(icon, color: color, size: 22),
            const SizedBox(width: 16),
            Expanded(
              child: Text(label,
                  style: TextStyle(color: color, fontSize: 16)),
            ),
          ],
        ),
      ),
    );
  }
}

// ── Encrypted thumbnail ───────────────────────────────────────────────────

class _EncryptedThumbnail extends StatelessWidget {
  final VaultFile file;
  final VaultViewModel viewModel;

  const _EncryptedThumbnail(
      {required this.file, required this.viewModel});

  @override
  Widget build(BuildContext context) {
    if (file.thumbnailPath == null) {
      return Container(
          color: Colors.grey[900],
          child: const Icon(Icons.broken_image, color: Colors.white24));
    }
    // initialData: synchronous peek so grid rebuilds (selection toggles,
    // drag-select setState) never flash the grey placeholder for cached tiles.
    return FutureBuilder<Uint8List?>(
      future:
          viewModel.mediaManager.getDecryptedThumbnail(file.thumbnailPath!),
      initialData:
          viewModel.mediaManager.peekThumbnail(file.thumbnailPath!),
      builder: (_, snap) {
        // Render whenever we have data — regardless of connection state so
        // a cached initialData paints immediately without a waiting frame.
        if (snap.hasData && snap.data != null) {
          return Image.memory(snap.data!,
              fit: BoxFit.cover, gaplessPlayback: true);
        }
        if (snap.connectionState == ConnectionState.waiting) {
          return Container(color: Colors.grey[900]);
        }
        return Container(
            color: Colors.grey[900],
            child: const Icon(Icons.error, color: Colors.white24));
      },
    );
  }
}
