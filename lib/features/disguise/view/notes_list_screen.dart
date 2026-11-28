import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/disguise/view/note_editor_screen.dart';
import 'package:project_vault_67/features/disguise/view/notepad_theme.dart';
import 'package:project_vault_67/features/disguise/viewmodel/notepad_viewmodel.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';

/// Per-folder notes list with functional search.
///
/// [folderId] == null means "All Notes" (all notes across folders).
class NotesListScreen extends ConsumerStatefulWidget {
  final String? folderId;
  final String? folderName;

  const NotesListScreen({
    super.key,
    required this.folderId,
    this.folderName,
  });

  @override
  ConsumerState<NotesListScreen> createState() => _NotesListScreenState();
}

class _NotesListScreenState extends ConsumerState<NotesListScreen> {
  final _searchController = TextEditingController();

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String get _title => widget.folderName ?? 'All Notes';

  @override
  Widget build(BuildContext context) {
    final isDark = ref.watch(settingsProvider).notepadDarkMode;
    final colors = isDark ? NotepadColors.dark : NotepadColors.light;
    final vm = ref.read(notepadProvider.notifier);

    final query = _searchController.text;
    final notes = vm.filteredNotes(widget.folderId, query);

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
                  // ── AppBar ──────────────────────────────────────────
                  SliverAppBar(
                    backgroundColor: colors.appBar,
                    surfaceTintColor: Colors.transparent,
                    pinned: true,
                    expandedHeight: 100,
                    titleSpacing: 0,
                    automaticallyImplyLeading: false,
                    leading: TextButton(
                      onPressed: () => Navigator.of(context).pop(),
                      style: TextButton.styleFrom(padding: EdgeInsets.zero),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.chevron_left,
                              color: NotepadColors.accent, size: 22),
                          Text(
                            'Folders',
                            style: TextStyle(
                              color: NotepadColors.accent,
                              fontSize: 16,
                            ),
                          ),
                        ],
                      ),
                    ),
                    leadingWidth: 90,
                    flexibleSpace: LayoutBuilder(
                      builder: (ctx, constraints) {
                        final isCollapsed =
                            constraints.maxHeight <= kToolbarHeight + 20;
                        return FlexibleSpaceBar(
                          titlePadding: const EdgeInsets.only(
                              left: 16, bottom: 12),
                          title: Text(
                            _title,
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

                  // ── Search bar ─────────────────────────────────────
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
                            if (query.isNotEmpty)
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

                  // ── Section header ─────────────────────────────────
                  SliverToBoxAdapter(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 6),
                      child: Text(
                        _title,
                        style: TextStyle(
                          color: colors.primaryText,
                          fontSize: 22,
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ),
                  ),

                  // ── Note list ──────────────────────────────────────
                  SliverList(
                    delegate: SliverChildBuilderDelegate(
                      (context, index) {
                        final note = notes[index];
                        return _NoteRow(
                          note: note,
                          colors: colors,
                          showDivider: index < notes.length - 1,
                          onTap: () => _openEditor(context, note.id),
                        );
                      },
                      childCount: notes.length,
                    ),
                  ),

                  if (notes.isEmpty)
                    SliverToBoxAdapter(
                      child: Center(
                        child: Padding(
                          padding: const EdgeInsets.all(40),
                          child: Text(
                            query.isNotEmpty
                                ? 'No notes match "$query"'
                                : 'No Notes',
                            style: TextStyle(
                                color: colors.secondaryText, fontSize: 16),
                          ),
                        ),
                      ),
                    ),

                  const SliverToBoxAdapter(child: SizedBox(height: 80)),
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
                  '${notes.length} ${notes.length == 1 ? 'Note' : 'Notes'}',
                  style: TextStyle(
                      color: colors.secondaryText, fontSize: 13),
                ),
              ),
            ),
            GestureDetector(
              onTap: () {
                HapticFeedback.lightImpact();
                final id = ref
                    .read(notepadProvider.notifier)
                    .addNote(folderId: widget.folderId);
                _openEditor(context, id, autofocus: true);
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

  void _openEditor(BuildContext context, String noteId,
      {bool autofocus = false}) {
    HapticFeedback.lightImpact();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) =>
            NoteEditorScreen(noteId: noteId, autofocus: autofocus),
      ),
    );
  }
}

// ── Note row widget ────────────────────────────────────────────────────────

class _NoteRow extends StatelessWidget {
  final FakeNote note;
  final NotepadColors colors;
  final bool showDivider;
  final VoidCallback onTap;

  const _NoteRow({
    required this.note,
    required this.colors,
    required this.showDivider,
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

  String get _dateLabel {
    final now = DateTime.now();
    final d = note.date;
    if (d.year == now.year && d.month == now.month && d.day == now.day) {
      final h = d.hour.toString().padLeft(2, '0');
      final m = d.minute.toString().padLeft(2, '0');
      return '$h:$m';
    } else if (now.difference(d).inDays < 7) {
      const days = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
      return days[d.weekday - 1];
    } else {
      final month = d.month.toString().padLeft(2, '0');
      final day = d.day.toString().padLeft(2, '0');
      final year = d.year.toString().substring(2);
      return '$month/$day/$year';
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Material(
          color: colors.surface,
          child: InkWell(
            onTap: onTap,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 12),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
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
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                        if (_snippet.isNotEmpty)
                          Padding(
                            padding: const EdgeInsets.only(top: 2),
                            child: Text(
                              _snippet,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: colors.secondaryText,
                                fontSize: 14,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: 12),
                  Text(
                    _dateLabel,
                    style: TextStyle(
                        color: colors.secondaryText, fontSize: 14),
                  ),
                  const SizedBox(width: 4),
                  Icon(Icons.chevron_right,
                      color: colors.secondaryText, size: 18),
                ],
              ),
            ),
          ),
        ),
        if (showDivider)
          Divider(height: 1, indent: 16, color: colors.divider),
      ],
    );
  }
}
