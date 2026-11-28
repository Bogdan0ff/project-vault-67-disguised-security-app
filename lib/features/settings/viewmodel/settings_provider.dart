import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/legacy.dart';
import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/features/settings/data/settings_repository.dart';

/// Provider to track the current vault type for security isolation
final currentVaultTypeProvider = StateProvider<VaultType>((ref) => VaultType.master);

class SettingsNotifier extends Notifier<AppSettings> {
  late final SettingsRepository _repository;

  @override
  AppSettings build() {
    _repository = SettingsRepository();
    _loadSettings();
    return AppSettings();
  }

  Future<void> _loadSettings() async {
    try {
      final loaded = await _repository.loadSettings();
      state = loaded.copyWith(isLoaded: true);
    } catch (e) {
      debugPrint('Failed to load settings: $e');
      state = state.copyWith(isLoaded: true);
    }
  }

  /// Returns true if currently in decoy vault mode
  bool get isDecoyMode {
    try {
      return ref.read(currentVaultTypeProvider) == VaultType.decoy;
    } catch (e) {
      return false;
    }
  }

  /// Returns the current vault type
  VaultType get currentVaultType {
    try {
      return ref.read(currentVaultTypeProvider);
    } catch (e) {
      return VaultType.master;
    }
  }

  Future<void> updateDisguise(DisguiseType type) async {
    final previousSettings = state;
    state = state.copyWith(disguiseType: type);
    await _repository.saveSettings(
      state,
      currentVaultType: currentVaultType,
      previousSettings: previousSettings,
    );
    // Invalidate the one-shot launch provider so _DisguiseGate rebuilds to
    // the new disguise the moment the vault is exited (no app restart needed).
    ref.invalidate(initialDisguiseProvider);
  }

  /// Updates the Master PIN
  /// Throws [SecurityException] if called from Decoy Vault
  Future<void> updateMasterCode(String code) async {
    if (isDecoyMode) {
      throw SecurityException(
        'Cannot modify Master PIN from Decoy Vault. Access denied.',
      );
    }
    
    final previousSettings = state;
    state = state.copyWith(masterCode: code);
    await _repository.saveSettings(
      state,
      currentVaultType: currentVaultType,
      previousSettings: previousSettings,
    );
  }

  Future<void> updateDecoyCode(String code) async {
    final previousSettings = state;
    state = state.copyWith(decoyCode: code);
    await _repository.saveSettings(
      state,
      currentVaultType: currentVaultType,
      previousSettings: previousSettings,
    );
  }

  /// Updates Panic Flip setting
  /// Throws [SecurityException] if called from Decoy Vault
  Future<void> updatePanicFlip(bool enabled) async {
    if (isDecoyMode) {
      throw SecurityException(
        'Cannot modify system hardening settings from Decoy Vault. Access denied.',
      );
    }
    
    final previousSettings = state;
    state = state.copyWith(panicFlipEnabled: enabled);
    await _repository.saveSettings(
      state,
      currentVaultType: currentVaultType,
      previousSettings: previousSettings,
    );
  }

  /// Updates Intruder Selfie setting
  /// Throws [SecurityException] if called from Decoy Vault
  Future<void> updateIntruderSelfie(bool enabled) async {
    if (isDecoyMode) {
      throw SecurityException(
        'Cannot modify system hardening settings from Decoy Vault. Access denied.',
      );
    }

    final previousSettings = state;
    state = state.copyWith(intruderSelfieEnabled: enabled);
    await _repository.saveSettings(
      state,
      currentVaultType: currentVaultType,
      previousSettings: previousSettings,
    );
  }

  /// Toggles the Notepad disguise between light and dark mode.
  /// Not security-guarded — purely a cosmetic preference.
  Future<void> updateNotepadDarkMode(bool enabled) async {
    final previousSettings = state;
    state = state.copyWith(notepadDarkMode: enabled);
    await _repository.saveSettings(
      state,
      currentVaultType: currentVaultType,
      previousSettings: previousSettings,
    );
  }
}

final settingsProvider = NotifierProvider<SettingsNotifier, AppSettings>(() {
  return SettingsNotifier();
});

/// One-shot FutureProvider that reads the persisted disguise type directly
/// from secure storage at app launch — before [settingsProvider]'s async load
/// completes.  Used by [_DisguiseGate] in main.dart so the correct disguise
/// screen is shown on the very first frame without a calculator flash.
final initialDisguiseProvider = FutureProvider<DisguiseType>((ref) async {
  final settings = await SettingsRepository().loadSettings();
  return settings.disguiseType;
});
