import 'package:flutter/material.dart';

/// Color palette for the Notepad disguise.
/// Mirrors iOS Notes light and dark mode appearances.
///
/// The yellow [accent] is constant across themes (iOS Notes always uses yellow
/// for compose buttons, folder icons, and navigation tints).
class NotepadColors {
  final Color bg;
  final Color surface;
  final Color primaryText;
  final Color secondaryText;
  final Color divider;
  final Color searchBar;
  final Color appBar;

  const NotepadColors({
    required this.bg,
    required this.surface,
    required this.primaryText,
    required this.secondaryText,
    required this.divider,
    required this.searchBar,
    required this.appBar,
  });

  static const light = NotepadColors(
    bg: Color(0xFFF2F2F7),       // iOS system grouped background
    surface: Colors.white,
    primaryText: Color(0xFF1C1C1E),
    secondaryText: Color(0xFF8E8E93),
    divider: Color(0xFFE5E5EA),
    searchBar: Color(0xFFD1D1D6),
    appBar: Colors.white,
  );

  static const dark = NotepadColors(
    bg: Color(0xFF000000),        // iOS Notes dark background
    surface: Color(0xFF1C1C1E),
    primaryText: Colors.white,
    secondaryText: Color(0xFF8E8E93),
    divider: Color(0xFF38383A),
    searchBar: Color(0xFF2C2C2E),
    appBar: Color(0xFF1C1C1E),
  );

  /// iOS Notes yellow — unchanged in both themes.
  static const Color accent = Color(0xFFFFCC00);
}
