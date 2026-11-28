import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/disguise/view/notepad_theme.dart';
import 'package:project_vault_67/features/disguise/viewmodel/notepad_viewmodel.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';

/// Full-screen note editor — the PIN entry surface for the Notepad disguise.
///
/// Every keystroke calls [NotepadViewModel.onNoteChanged], which performs a
/// live per-line vault-code check.  The instant any line equals the master or
/// decoy PIN the vault unlocks (handled by the [NotepadScreen] listener).
///
/// Closing the editor (back gesture or "Done" button) calls [onNoteClosed]
/// exactly once for the intruder-selfie check.
class NoteEditorScreen extends ConsumerStatefulWidget {
  final String noteId;
  final bool autofocus;

  const NoteEditorScreen({
    super.key,
    required this.noteId,
    this.autofocus = false,
  });

  @override
  ConsumerState<NoteEditorScreen> createState() => _NoteEditorScreenState();
}

class _NoteEditorScreenState extends ConsumerState<NoteEditorScreen> {
  late final TextEditingController _controller;
  bool _closeFired = false;

  @override
  void initState() {
    super.initState();
    // Seed the controller from the current in-memory note text.
    final notes = ref.read(notepadProvider).notes;
    final note = notes.firstWhere(
      (n) => n.id == widget.noteId,
      orElse: () =>
          FakeNote(id: widget.noteId, text: '', date: DateTime.now()),
    );
    _controller = TextEditingController(text: note.text);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  // ── Intruder close — fires exactly once per editor session ──────────────

  void _handleClose() {
    if (_closeFired) return;
    _closeFired = true;
    ref.read(notepadProvider.notifier).onNoteClosed(_controller.text);
  }

  @override
  Widget build(BuildContext context) {
    final isDark = ref.watch(settingsProvider).notepadDarkMode;
    final colors = isDark ? NotepadColors.dark : NotepadColors.light;

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: isDark ? SystemUiOverlayStyle.light : SystemUiOverlayStyle.dark,
      child: PopScope(
      // Called when the user swipes back or taps the back arrow.
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) _handleClose();
      },
      child: Scaffold(
        backgroundColor: colors.surface,
        appBar: AppBar(
          backgroundColor: colors.appBar,
          surfaceTintColor: Colors.transparent,
          elevation: 0,
          leading: TextButton(
            onPressed: () {
              HapticFeedback.lightImpact();
              _handleClose();
              Navigator.of(context).pop();
            },
            child: Row(
              children: [
                const Icon(Icons.chevron_left,
                    color: NotepadColors.accent, size: 22),
                Text(
                  'Notes',
                  style: TextStyle(
                    color: NotepadColors.accent,
                    fontSize: 16,
                  ),
                ),
              ],
            ),
          ),
          leadingWidth: 100,
          actions: [
            TextButton(
              onPressed: () {
                HapticFeedback.lightImpact();
                _handleClose();
                Navigator.of(context).pop();
              },
              child: const Text(
                'Done',
                style: TextStyle(
                  color: NotepadColors.accent,
                  fontSize: 16,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
        body: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 0),
          child: _NotesTextField(
            controller: _controller,
            noteId: widget.noteId,
            autofocus: widget.autofocus,
            colors: colors,
          ),
        ),
      ),
      ),
    );
  }
}

// ── Notes-style text field ─────────────────────────────────────────────────

class _NotesTextField extends ConsumerStatefulWidget {
  final TextEditingController controller;
  final String noteId;
  final bool autofocus;
  final NotepadColors colors;

  const _NotesTextField({
    required this.controller,
    required this.noteId,
    required this.autofocus,
    required this.colors,
  });

  @override
  ConsumerState<_NotesTextField> createState() => _NotesTextFieldState();
}

class _NotesTextFieldState extends ConsumerState<_NotesTextField> {
  @override
  Widget build(BuildContext context) {
    return TextField(
      controller: widget.controller,
      autofocus: widget.autofocus,
      maxLines: null,
      expands: true,
      keyboardType: TextInputType.multiline,
      textInputAction: TextInputAction.newline,
      style: TextStyle(
        color: widget.colors.primaryText,
        fontSize: 16,
        height: 1.5,
      ),
      decoration: InputDecoration(
        border: InputBorder.none,
        hintText: 'Note',
        hintStyle: TextStyle(color: widget.colors.secondaryText),
        contentPadding: const EdgeInsets.symmetric(vertical: 12),
      ),
      onChanged: (text) {
        ref
            .read(notepadProvider.notifier)
            .onNoteChanged(widget.noteId, text);
      },
    );
  }
}
