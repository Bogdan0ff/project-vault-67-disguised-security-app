import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/core/security/intruder_capture_service.dart';
import 'package:project_vault_67/features/settings/data/settings_repository.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';

// ── In-memory folder model ─────────────────────────────────────────────────

/// A single in-memory folder.  Never persisted to disk.
class FakeFolder {
  final String id;
  final String name;

  FakeFolder({required this.id, required this.name});

  FakeFolder copyWith({String? name}) =>
      FakeFolder(id: id, name: name ?? this.name);
}

// ── In-memory note model ───────────────────────────────────────────────────

/// A single in-memory note.  Never persisted to disk.
class FakeNote {
  final String id;
  final String text;
  final DateTime date;
  final String? folderId;

  FakeNote({
    required this.id,
    required this.text,
    required this.date,
    this.folderId,
  });

  /// [newFolderId] reassigns the folder.  [clearFolderId] explicitly sets
  /// folderId to null (unfiled).  Omitting both leaves the current folderId.
  FakeNote copyWith({
    String? text,
    String? newFolderId,
    bool clearFolderId = false,
  }) {
    return FakeNote(
      id: id,
      text: text ?? this.text,
      date: date,
      folderId: clearFolderId ? null : (newFolderId ?? folderId),
    );
  }
}

// ── State ──────────────────────────────────────────────────────────────────

class NotepadState {
  final List<FakeNote> notes;
  final List<FakeFolder> folders;
  final bool isVaultUnlocked;
  final VaultType vaultType;

  NotepadState({
    required this.notes,
    required this.folders,
    this.isVaultUnlocked = false,
    this.vaultType = VaultType.master,
  });

  NotepadState copyWith({
    List<FakeNote>? notes,
    List<FakeFolder>? folders,
    bool? isVaultUnlocked,
    VaultType? vaultType,
  }) {
    return NotepadState(
      notes: notes ?? this.notes,
      folders: folders ?? this.folders,
      isVaultUnlocked: isVaultUnlocked ?? this.isVaultUnlocked,
      vaultType: vaultType ?? this.vaultType,
    );
  }
}

// ── ViewModel ─────────────────────────────────────────────────────────────

class NotepadViewModel extends Notifier<NotepadState> {
  int _failedAttempts = 0;
  final IntruderCaptureService _intruderService = IntruderCaptureService();

  @override
  NotepadState build() {
    // Seed a few innocuous folders and notes.  Fixed dates/text — in-memory only.
    final folders = [
      FakeFolder(id: 'f_personal', name: 'Personal'),
      FakeFolder(id: 'f_work', name: 'Work'),
    ];
    final notes = [
      FakeNote(
        id: 'n_1',
        text: 'Grocery List\n\nMilk\nEggs\nBread\nApples\nOlive oil',
        date: DateTime(2026, 6, 10, 14, 30),
        folderId: 'f_personal',
      ),
      FakeNote(
        id: 'n_2',
        text: 'Ideas\n\n- Start a morning routine\n- Read more books\n- Learn something new each week',
        date: DateTime(2026, 6, 8, 9, 0),
      ),
      FakeNote(
        id: 'n_3',
        text: 'Meeting Notes\n\nQ3 goals review — follow up on action items by end of month.',
        date: DateTime(2026, 5, 28, 11, 15),
        folderId: 'f_work',
      ),
    ];
    return NotepadState(notes: notes, folders: folders);
  }

  // ── Public API ────────────────────────────────────────────────────────────

  /// Appends a new empty note and returns its id (so the caller can open the
  /// editor for the new note immediately).
  String addNote({String? folderId}) {
    final id = 'note_${DateTime.now().millisecondsSinceEpoch}';
    final note =
        FakeNote(id: id, text: '', date: DateTime.now(), folderId: folderId);
    state = state.copyWith(notes: [note, ...state.notes]);
    return id;
  }

  /// Called on every keystroke in the note editor.
  /// Checks each line of [text] against master/decoy codes; unlocks the vault
  /// instantly when any line matches (fix for bug #5 — whole-note compare).
  void onNoteChanged(String id, String text) {
    // Update note text in state.
    final updated = state.notes
        .map((n) => n.id == id ? n.copyWith(text: text) : n)
        .toList();
    state = state.copyWith(notes: updated);

    // Live per-line vault-code check.
    final settings = ref.read(settingsProvider);
    final match = _matchedCode(text, settings);
    if (match != null) {
      _failedAttempts = 0;
      // Clear the matched note's text so the PIN is not visible on return.
      final cleared = state.notes
          .map((n) => n.id == id ? n.copyWith(text: '') : n)
          .toList();
      state = state.copyWith(
        notes: cleared,
        isVaultUnlocked: true,
        vaultType: match,
      );
    }
  }

  /// Called when a note editor is closed (back gesture or Done button).
  /// Any non-empty note whose content did not unlock the vault is treated as a
  /// failed attempt (fix for bug #6 — the previous probe-regex almost never fired).
  Future<void> onNoteClosed(String text) async {
    final trimmed = text.trim();
    if (trimmed.isEmpty) return;

    final settings = ref.read(settingsProvider);
    // Note already unlocked via onNoteChanged — no strike.
    if (_matchedCode(text, settings) != null) return;

    await _handleFailedAttempt();
  }

  /// Resets the vault-unlock flag after the navigation has been initiated.
  void resetLock() {
    state = state.copyWith(isVaultUnlocked: false);
  }

  // ── Folder management ─────────────────────────────────────────────────────

  String createFolder(String name) {
    final id = 'folder_${DateTime.now().millisecondsSinceEpoch}';
    final folder = FakeFolder(id: id, name: name.trim());
    state = state.copyWith(folders: [...state.folders, folder]);
    return id;
  }

  void renameFolder(String id, String name) {
    final updated = state.folders
        .map((f) => f.id == id ? f.copyWith(name: name.trim()) : f)
        .toList();
    state = state.copyWith(folders: updated);
  }

  void deleteFolder(String id) {
    // Notes in the deleted folder become unfiled (All Notes).
    final updatedNotes = state.notes
        .map(
            (n) => n.folderId == id ? n.copyWith(clearFolderId: true) : n)
        .toList();
    final updatedFolders =
        state.folders.where((f) => f.id != id).toList();
    state = state.copyWith(notes: updatedNotes, folders: updatedFolders);
  }

  // ── Note management ───────────────────────────────────────────────────────

  // ── Query helpers ─────────────────────────────────────────────────────────

  /// All notes in [folderId]; null means "All Notes" (unfiled + all folders).
  List<FakeNote> notesIn(String? folderId) {
    if (folderId == null) return state.notes;
    return state.notes.where((n) => n.folderId == folderId).toList();
  }

  /// Notes matching [query] (case-insensitive) in [folderId] (null = all).
  List<FakeNote> filteredNotes(String? folderId, String query) {
    final notes = notesIn(folderId);
    if (query.trim().isEmpty) return notes;
    final q = query.toLowerCase();
    return notes.where((n) => n.text.toLowerCase().contains(q)).toList();
  }

  // ── Internal ──────────────────────────────────────────────────────────────

  /// Returns the matching [VaultType] if any line of [text] equals a stored
  /// code (master checked before decoy), otherwise null.
  VaultType? _matchedCode(String text, AppSettings s) {
    for (final line in text.split('\n')) {
      final t = line.trim();
      if (t.isEmpty) continue;
      if (t == s.masterCode) return VaultType.master;
      if (t == s.decoyCode) return VaultType.decoy;
    }
    return null;
  }

  Future<void> _handleFailedAttempt() async {
    final settings = ref.read(settingsProvider);
    if (!settings.intruderSelfieEnabled) return;

    _failedAttempts++;
    if (_failedAttempts >= 3) {
      await _intruderService.captureIntruder();
      _failedAttempts = 0;
    }
  }
}

final notepadProvider =
    NotifierProvider<NotepadViewModel, NotepadState>(() {
  return NotepadViewModel();
});
