import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Shared selection state for the gallery.
///
/// Lives in a provider so both [GalleryScreen] (which renders the grid +
/// selection bar) and [VaultScreen] (which owns the AppBar Select/Cancel
/// button) can read and mutate it without needing a GlobalKey or a callback
/// drilled through widget constructors.
class GallerySelection {
  final bool active;
  final Set<int> ids;

  const GallerySelection({this.active = false, this.ids = const {}});
}

class GallerySelectionNotifier extends Notifier<GallerySelection> {
  @override
  GallerySelection build() => const GallerySelection();

  /// Enter selection mode (no items selected yet).
  void enter() => state = const GallerySelection(active: true);

  /// Exit selection mode and clear all selections.
  void exit() => state = const GallerySelection();

  /// Toggle one file in/out of the selection set.
  /// Stays active even when 0 items are selected — the user must tap
  /// Cancel or the app bar button to leave selection mode.
  void toggle(int id) {
    final s = Set<int>.from(state.ids);
    if (s.contains(id)) {
      s.remove(id);
    } else {
      s.add(id);
    }
    state = GallerySelection(active: true, ids: s);
  }
}

final gallerySelectionProvider =
    NotifierProvider<GallerySelectionNotifier, GallerySelection>(
        GallerySelectionNotifier.new);
