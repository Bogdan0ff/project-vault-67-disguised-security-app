import 'dart:convert';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:project_vault_67/core/database/database_helper.dart';

enum DisguiseType { calculator, weather, notes }

/// Exception thrown when an unauthorized security operation is attempted
class SecurityException implements Exception {
  final String message;
  SecurityException(this.message);
  
  @override
  String toString() => 'SecurityException: $message';
}

class AppSettings {
  final DisguiseType disguiseType;
  final String masterCode;
  final String decoyCode;
  final bool panicFlipEnabled;
  final bool intruderSelfieEnabled;
  final bool notepadDarkMode;
  // Runtime-only — never persisted. False until the async storage load
  // completes, so _DisguiseGate can distinguish "not yet loaded" from
  // "loaded with the default calculator disguise".
  final bool isLoaded;

  AppSettings({
    this.disguiseType = DisguiseType.calculator,
    this.masterCode = '77+88',
    this.decoyCode = '11+22',
    this.panicFlipEnabled = true,
    this.intruderSelfieEnabled = true,
    this.notepadDarkMode = false,
    this.isLoaded = false,
  });

  AppSettings copyWith({
    DisguiseType? disguiseType,
    String? masterCode,
    String? decoyCode,
    bool? panicFlipEnabled,
    bool? intruderSelfieEnabled,
    bool? notepadDarkMode,
    bool? isLoaded,
  }) {
    return AppSettings(
      disguiseType: disguiseType ?? this.disguiseType,
      masterCode: masterCode ?? this.masterCode,
      decoyCode: decoyCode ?? this.decoyCode,
      panicFlipEnabled: panicFlipEnabled ?? this.panicFlipEnabled,
      intruderSelfieEnabled: intruderSelfieEnabled ?? this.intruderSelfieEnabled,
      notepadDarkMode: notepadDarkMode ?? this.notepadDarkMode,
      isLoaded: isLoaded ?? this.isLoaded,
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'disguiseType': disguiseType.name,
      'masterCode': masterCode,
      'decoyCode': decoyCode,
      'panicFlipEnabled': panicFlipEnabled,
      'intruderSelfieEnabled': intruderSelfieEnabled,
      'notepadDarkMode': notepadDarkMode,
    };
  }

  factory AppSettings.fromMap(Map<String, dynamic> map) {
    return AppSettings(
      disguiseType: DisguiseType.values.firstWhere(
        (e) => e.name == map['disguiseType'],
        orElse: () => DisguiseType.calculator,
      ),
      masterCode: map['masterCode'] ?? '77+88',
      decoyCode: map['decoyCode'] ?? '11+22',
      panicFlipEnabled: map['panicFlipEnabled'] ?? true,
      intruderSelfieEnabled: map['intruderSelfieEnabled'] ?? true,
      notepadDarkMode: map['notepadDarkMode'] ?? false,
    );
  }

  String toJson() => json.encode(toMap());

  factory AppSettings.fromJson(String source) => AppSettings.fromMap(json.decode(source));
}

class SettingsRepository {
  final FlutterSecureStorage _storage = const FlutterSecureStorage();
  static const String _key = 'vault_settings_v1';

  /// Saves settings with security validation
  /// Throws [SecurityException] if attempting to modify master settings from decoy vault
  Future<void> saveSettings(
    AppSettings settings, {
    VaultType? currentVaultType,
    AppSettings? previousSettings,
  }) async {
    // SECURITY: Validate Master PIN modification
    if (currentVaultType == VaultType.decoy && previousSettings != null) {
      if (settings.masterCode != previousSettings.masterCode) {
        throw SecurityException(
          'SECURITY VIOLATION: Cannot modify Master PIN from Decoy Vault. '
          'Access denied.',
        );
      }
      
      // Prevent modification of panic flip and intruder selfie from decoy
      if (settings.panicFlipEnabled != previousSettings.panicFlipEnabled ||
          settings.intruderSelfieEnabled != previousSettings.intruderSelfieEnabled) {
        throw SecurityException(
          'SECURITY VIOLATION: Cannot modify system hardening settings from Decoy Vault. '
          'Access denied.',
        );
      }
    }
    
    await _storage.write(key: _key, value: settings.toJson());
  }

  Future<AppSettings> loadSettings() async {
    final json = await _storage.read(key: _key);
    if (json == null) return AppSettings();
    try {
      return AppSettings.fromJson(json);
    } catch (e) {
      return AppSettings();
    }
  }
}
