import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/disguise/view/note_editor_screen.dart';
import 'package:project_vault_67/features/disguise/view/notepad_theme.dart';
import 'package:project_vault_67/features/disguise/view/notes_list_screen.dart';
import 'package:project_vault_67/features/disguise/viewmodel/notepad_viewmodel.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';
import 'package:project_vault_67/features/vault/view/vault_screen.dart';

/// iOS Notes-style **Folders** root screen — the Notepad disguise entry point.
///
/// Displays "All Notes" plus any custom in-memory folders.  Tapping a row
/// drills into [NotesListScreen] for that folder.  The vault-unlock listener
/// lives here so it fires regardless of how deep in the notepad stack the
/// user typed their PIN.
class NotepadScreen extends ConsumerStatefulWidget {
  const NotepadScreen({super.key});

  @override
  ConsumerState<NotepadScreen> createState() => _NotepadScreenState();
}

class _NotepadScreenState extends ConsumerState<NotepadScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final notepadState = ref.watch(notepadProvider);
    final settings = ref.watch(settingsProvider);
    final isDark = settings.notepadDarkMode;
    final colors = isDark ? NotepadColors.dark : NotepadColors.light;

    // Listen for vault unlock triggered from anywhere in the notepad stack.
    ref.listen(notepadProvider, (previous, next) {
      if (next.isVaultUnlocked) {
        ref.read(notepadProvider.notifier).resetLock();
        Navigator.of(context).pushAndRemoveUntil(
          MaterialPageRoute(
            builder: (_) => VaultScreen(vaultType: next.vaultType),
          ),
          (route) => route.isFirst,
        );
      }
    });

    final query = _searchController.text;
    final isSearching = query.isNotEmpty;
    final allNotes = notepadState.notes;
    final folders = notepadState.folders;

    // In search mode: cross-folder results.
    final searchResults = isSearching
        ? ref.read(notepadProvider.notifier).filteredNotes(null, query)
        : null;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: Scaffold(
      backgroundColor: colors.bg,
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: CustomScrollView(
                slivers: [
                  // ── Large title AppBar ─────────────────────────────────
                  SliverAppBar(
                    backgroundColor: colors.appBar,
                    surfaceTintColor: Colors.transparent,
                    pinned: true,
                    expandedHeight: 100,
                    titleSpacing: 0,
                    automaticallyImplyLeading: false,
                    actions: [
                      IconButton(
                        icon: Icon(CupertinoIcons.ellipsis_circle,
                            color: NotepadColors.accent),
                        onPressed: () =>
                            _showMenu(context, ref, colors, isDark),
                      ),
                    ],
                    flexibleSpace: LayoutBuilder(
                      builder: (ctx, constraints) {
                        final isCollapsed =
                            constraints.maxHeight <= kToolbarHeight + 20;
                        return FlexibleSpaceBar(
                          titlePadding: const EdgeInsets.only(
                              left: 16, bottom: 12),
                          title: Text(
                            'Folders',
                            style: TextStyle(
                              color: colors.primaryText,
                              fontSize: isCollapsed ? 18 : 32,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          background: Container(color: colors.appBar),
                        );
                      },
                    ),
                  ),

                  // ── Search bar ────────────────────────────────────────
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Container(
                        height: 36,
                        decoration: BoxDecoration(
                          color: colors.searchBar,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Row(
                          children: [
                            const SizedBox(width: 8),
                            Icon(Icons.search,
                                color: colors.secondaryText, size: 18),
                            const SizedBox(width: 4),
                            Expanded(
                              child: TextField(
                                controller: _searchController,
                                onChanged: (_) => setState(() {}),
                                style: TextStyle(
                                    color: colors.primaryText, fontSize: 15),
                                decoration: InputDecoration(
                                  border: InputBorder.none,
                                  hintText: 'Search',
                                  hintStyle: TextStyle(
                                      color: colors.secondaryText),
                                  isDense: true,
                                  contentPadding: EdgeInsets.zero,
                                ),
                              ),
                            ),
                            if (isSearching)
                              GestureDetector(
                                onTap: () {
                                  _searchController.clear();
                                  setState(() {});
                                  FocusScope.of(context).unfocus();
                                },
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 8),
                                  child: Icon(Icons.cancel,
                                      color: colors.secondaryText, size: 18),
                                ),
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ── Search results ────────────────────────────────────
                  if (isSearching && searchResults != null) ...[
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 12, 16, 6),
                        child: Text(
                          '${searchResults.length} ${searchResults.length == 1 ? 'Note' : 'Notes'} Found',
                          style: TextStyle(
                              color: colors.secondaryText, fontSize: 13),
                        ),
                      ),
                    ),
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final note = searchResults[index];
                          return _NoteSearchRow(
                            note: note,
                            colors: colors,
                            onTap: () {
                              HapticFeedback.lightImpact();
                              Navigator.of(context).push(
                                MaterialPageRoute(
                                  builder: (_) =>
                                      NoteEditorScreen(noteId: note.id),
                                ),
                              );
                            },
                          );
                        },
                        childCount: searchResults.length,
                      ),
                    ),
                    if (searchResults.isEmpty)
                      SliverToBoxAdapter(
                        child: Center(
                          child: Padding(
                            padding: const EdgeInsets.all(40),
                            child: Text(
                              'No notes match "$query"',
                              style: TextStyle(
                                  color: colors.secondaryText, fontSize: 16),
                            ),
                          ),
                        ),
                      ),
                  ] else ...[
                    // ── iCloud section header ─────────────────────────
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                        child: Text(
                          'iCloud',
                          style: TextStyle(
                            color: colors.secondaryText,
                            fontSize: 13,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),

                    // ── All Notes row ─────────────────────────────────
                    SliverToBoxAdapter(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 16),
                        child: _FolderRow(
                          icon: CupertinoIcons.doc_text,
                          name: 'All Notes',
                          count: allNotes.length,
                          colors: colors,
                          isFirst: true,
                          isLast: folders.isEmpty,
                          onTap: () {
                            HapticFeedback.lightImpact();
                            Navigator.of(context).push(MaterialPageRoute(
                              builder: (_) => const NotesListScreen(
                                folderId: null,
                                folderName: null,
                              ),
                            ));
                          },
                        ),
                      ),
                    ),

                    // ── Custom folder rows ────────────────────────────
                    SliverList(
                      delegate: SliverChildBuilderDelegate(
                        (context, index) {
                          final folder = folders[index];
                          final count = allNotes
                              .where((n) => n.folderId == folder.id)
                              .length;
                          final isLast = index == folders.length - 1;
                          return Padding(
                            padding:
                                const EdgeInsets.symmetric(horizontal: 16),
                            child: GestureDetector(
                              onLongPress: () {
                                HapticFeedback.mediumImpact();
                                _showFolderActions(context, ref, folder.id,
                                    folder.name, count, colors);
                              },
                              child: _FolderRow(
                                icon: CupertinoIcons.folder,
                                name: folder.name,
                                count: count,
                                colors: colors,
                                isFirst: false,
                                isLast: isLast,
                                onTap: () {
                                  HapticFeedback.lightImpact();
                                  Navigator.of(context)
                                      .push(MaterialPageRoute(
                                    builder: (_) => NotesListScreen(
                                      folderId: folder.id,
                                      folderName: folder.name,
                                    ),
                                  ));
                                },
                              ),
                            ),
                          );
                        },
                        childCount: folders.length,
                      ),
                    ),
                  ],

                  const SliverToBoxAdapter(child: SizedBox(height: 60)),
                ],
              ),
            ),
          ],
        ),
      ),

      // ── Bottom toolbar ─────────────────────────────────────────────────
      bottomNavigationBar: BottomAppBar(
        color: colors.bg,
        elevation: 0,
        child: Row(
          children: [
            Expanded(
              child: Center(
                child: Text(
                  '${allNotes.length} Notes',
                  style: TextStyle(
                      color: colors.secondaryText, fontSize: 13),
                ),
              ),
            ),
            // Compose — creates an unfiled note and opens the editor.
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                final id = ref
                    .read(notepadProvider.notifier)
                    .addNote(folderId: null);
                Navigator.of(context).push(MaterialPageRoute(
                  builder: (_) =>
                      NoteEditorScreen(noteId: id, autofocus: true),
                ));
              },
              child: const Padding(
                padding: EdgeInsets.all(8),
                child: Icon(
                  Icons.create_outlined,
                  color: NotepadColors.accent,
                  size: 28,
                ),
              ),
            ),
            const SizedBox(width: 8),
          ],
        ),
      ),
      ),
    );
  }

  // ── Menus & Dialogs ──────────────────────────────────────────────────────

  void _showMenu(BuildContext context, WidgetRef ref, NotepadColors colors,
      bool isDark) {
    showCupertinoModalPopup(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _showNewFolderDialog(context, ref);
            },
            child: const Text('New Folder'),
          ),
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              ref
                  .read(settingsProvider.notifier)
                  .updateNotepadDarkMode(!isDark);
            },
            child: Text(isDark ? '☀ Light Mode' : '☾ Dark Mode'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  void _showFolderActions(BuildContext context, WidgetRef ref, String folderId,
      String folderName, int noteCount, NotepadColors colors) {
    showCupertinoModalPopup(
      context: context,
      builder: (ctx) => CupertinoActionSheet(
        title: Text(folderName),
        actions: [
          CupertinoActionSheetAction(
            onPressed: () {
              Navigator.pop(ctx);
              _showRenameFolderDialog(context, ref, folderId, folderName);
            },
            child: const Text('Rename'),
          ),
          CupertinoActionSheetAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              _confirmDeleteFolder(
                  context, ref, folderId, folderName, noteCount);
            },
            child: const Text('Delete'),
          ),
        ],
        cancelButton: CupertinoActionSheetAction(
          isDefaultAction: true,
          onPressed: () => Navigator.pop(ctx),
          child: const Text('Cancel'),
        ),
      ),
    );
  }

  void _showNewFolderDialog(BuildContext context, WidgetRef ref) {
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
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) {
                ref.read(notepadProvider.notifier).createFolder(ctrl.text);
                Navigator.pop(ctx);
              }
            },
            child: const Text('Create'),
          ),
        ],
      ),
    );
  }

  void _showRenameFolderDialog(BuildContext context, WidgetRef ref,
      String folderId, String currentName) {
    final ctrl = TextEditingController(text: currentName);
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: const Text('Rename Folder'),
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
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            onPressed: () {
              if (ctrl.text.trim().isNotEmpty) {
                ref
                    .read(notepadProvider.notifier)
                    .renameFolder(folderId, ctrl.text);
                Navigator.pop(ctx);
              }
            },
            child: const Text('Rename'),
          ),
        ],
      ),
    );
  }

  void _confirmDeleteFolder(BuildContext context, WidgetRef ref,
      String folderId, String name, int noteCount) {
    showCupertinoDialog(
      context: context,
      builder: (ctx) => CupertinoAlertDialog(
        title: Text('Delete "$name"?'),
        content: Text(
          noteCount > 0
              ? '$noteCount ${noteCount == 1 ? 'note' : 'notes'} will be moved to All Notes.'
              : 'This folder will be permanently deleted.',
        ),
        actions: [
          CupertinoDialogAction(
            onPressed: () => Navigator.pop(ctx),
            child: const Text('Cancel'),
          ),
          CupertinoDialogAction(
            isDestructiveAction: true,
            onPressed: () {
              Navigator.pop(ctx);
              ref.read(notepadProvider.notifier).deleteFolder(folderId);
            },
            child: const Text('Delete'),
          ),
        ],
      ),
    );
  }
}

// ── Folder row widget ──────────────────────────────────────────────────────

class _FolderRow extends StatelessWidget {
  final IconData icon;
  final String name;
  final int count;
  final NotepadColors colors;
  final bool isFirst;
  final bool isLast;
  final VoidCallback onTap;

  const _FolderRow({
    required this.icon,
    required this.name,
    required this.count,
    required this.colors,
    required this.isFirst,
    required this.isLast,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colors.surface,
      borderRadius: BorderRadius.vertical(
        top: isFirst ? const Radius.circular(10) : Radius.zero,
        bottom: isLast ? const Radius.circular(10) : Radius.zero,
      ),
      clipBehavior: Clip.antiAlias,
      child: InkWell(
        onTap: onTap,
        child: Column(
          children: [
            Padding(
              padding:
                  const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
              child: Row(
                children: [
                  Icon(icon, color: NotepadColors.accent, size: 22),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      name,
                      style: TextStyle(
                          color: colors.primaryText, fontSize: 16),
                    ),
                  ),
                  Text(
                    '$count',
                    style: TextStyle(
                        color: colors.secondaryText, fontSize: 16),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right,
                      color: colors.secondaryText, size: 18),
                ],
              ),
            ),
            if (!isLast)
              Divider(height: 1, indent: 50, color: colors.divider),
          ],
        ),
      ),
    );
  }
}

// ── Search result note row ─────────────────────────────────────────────────

class _NoteSearchRow extends StatelessWidget {
  final FakeNote note;
  final NotepadColors colors;
  final VoidCallback onTap;

  const _NoteSearchRow({
    required this.note,
    required this.colors,
    required this.onTap,
  });

  String get _title {
    final lines = note.text.split('\n').where((l) => l.trim().isNotEmpty);
    return lines.isNotEmpty ? lines.first : 'New Note';
  }

  String get _snippet {
    final lines =
        note.text.split('\n').where((l) => l.trim().isNotEmpty).toList();
    return lines.length > 1 ? lines[1] : '';
  }

  @override
  Widget build(BuildContext context) {
    return Material(
      color: colors.surface,
      child: InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    color: colors.primaryText,
                    fontSize: 16,
                    fontWeight: FontWeight.w600),
              ),
              if (_snippet.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(
                    _snippet,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: colors.secondaryText, fontSize: 14),
                  ),
                ),
              Divider(height: 20, color: colors.divider),
            ],
          ),
        ),
      ),
    );
  }
}
