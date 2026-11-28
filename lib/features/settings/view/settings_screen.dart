import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/features/settings/data/settings_repository.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';
import 'package:project_vault_67/features/vault/viewmodel/vault_viewmodel.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final currentVaultType = ref.watch(currentVaultTypeProvider);
    final isDecoyMode = currentVaultType == VaultType.decoy;

    return Scaffold(
      backgroundColor: Colors.black,
      appBar: AppBar(
        backgroundColor: Colors.black,
        title: Text(
          isDecoyMode ? 'Settings (Limited)' : 'Settings',
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.bold),
        ),
        leading: IconButton(
          icon: const Icon(Icons.arrow_back_ios_new, color: Colors.blue),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),
      body: ListView(
        children: [
          // Show decoy mode warning banner
          if (isDecoyMode)
            Container(
              margin: const EdgeInsets.all(16),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.orange.withAlpha(40),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: Colors.orange.withAlpha(100)),
              ),
              child: const Row(
                children: [
                  Icon(Icons.info_outline, color: Colors.orange, size: 20),
                  SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      'Limited access: Some settings are hidden in Decoy mode',
                      style: TextStyle(color: Colors.orange, fontSize: 13),
                    ),
                  ),
                ],
              ),
            ),

          _buildSectionHeader('DISGUISE'),
          _buildSettingsTile(
            title: 'App Disguise',
            subtitle: _disguiseLabel(settings.disguiseType),
            leading: Icons.masks,
            onTap: () => _showDisguisePicker(context, ref),
          ),
          
          _buildSectionHeader('SECURITY'),
          
          // Master PIN - HIDDEN in decoy mode
          if (!isDecoyMode)
            _buildSettingsTile(
              title: 'Master PIN',
              subtitle: '••••',
              leading: Icons.lock,
              onTap: () => _showChangePinDialog(context, ref, true),
            ),
          
          // Decoy PIN - always visible
          _buildSettingsTile(
            title: 'Decoy PIN',
            subtitle: '••••',
            leading: Icons.lock_open,
            onTap: () => _showChangePinDialog(context, ref, false),
          ),
          
          // Hardware Triggers - HIDDEN in decoy mode
          if (!isDecoyMode) ...[
            _buildSectionHeader('HARDWARE TRIGGERS'),
            _buildSwitchTile(
              title: 'Panic Flip',
              subtitle: 'Flip phone face down to exit vault',
              value: settings.panicFlipEnabled,
              onChanged: (val) => _updateWithSecurityCheck(
                context,
                () => ref.read(settingsProvider.notifier).updatePanicFlip(val),
              ),
            ),
            _buildSwitchTile(
              title: 'Intruder Selfie',
              subtitle: 'Capture photo after 3 failed attempts',
              value: settings.intruderSelfieEnabled,
              onChanged: (val) => _updateWithSecurityCheck(
                context,
                () => ref.read(settingsProvider.notifier).updateIntruderSelfie(val),
              ),
            ),
          ],
          
          _buildSectionHeader('VAULT MANAGEMENT'),
          ListTile(
            title: const Text(
              'Clear Decoy Vault',
              style: TextStyle(color: Colors.red),
            ),
            subtitle: const Text(
              'Immediately wipe all decoy files',
              style: TextStyle(color: Colors.grey, fontSize: 12),
            ),
            onTap: () => _showClearDecoyConfirmation(context, ref),
          ),
        ],
      ),
    );
  }

  /// Wraps settings updates with security exception handling
  Future<void> _updateWithSecurityCheck(
    BuildContext context,
    Future<void> Function() updateFn,
  ) async {
    try {
      await updateFn();
    } on SecurityException catch (e) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Row(
              children: [
                const Icon(Icons.security, color: Colors.white),
                const SizedBox(width: 12),
                Expanded(child: Text(e.message)),
              ],
            ),
            backgroundColor: Colors.red[700],
            duration: const Duration(seconds: 3),
          ),
        );
      }
    }
  }

  String _disguiseLabel(DisguiseType type) {
    if (type == DisguiseType.notes) return 'Notepad';
    if (type == DisguiseType.weather) return 'Weather';
    return 'Calculator';
  }

  Widget _buildSectionHeader(String title) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 24, 16, 8),
      child: Text(
        title,
        style: const TextStyle(
          color: Colors.grey,
          fontSize: 13,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }

  Widget _buildSettingsTile({
    required String title,
    required String subtitle,
    required IconData leading,
    required VoidCallback onTap,
  }) {
    return ListTile(
      leading: Icon(leading, color: Colors.white70),
      title: Text(title, style: const TextStyle(color: Colors.white)),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(subtitle, style: const TextStyle(color: Colors.grey)),
          const Icon(Icons.chevron_right, color: Colors.grey),
        ],
      ),
      onTap: () {
        HapticFeedback.lightImpact();
        onTap();
      },
    );
  }

  Widget _buildSwitchTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return ListTile(
      title: Text(title, style: const TextStyle(color: Colors.white)),
      subtitle: Text(subtitle, style: const TextStyle(color: Colors.grey, fontSize: 12)),
      trailing: Switch.adaptive(
        value: value,
        onChanged: (val) {
          HapticFeedback.lightImpact();
          onChanged(val);
        },
        activeColor: Colors.green,
      ),
    );
  }

  void _showDisguisePicker(BuildContext context, WidgetRef ref) {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF1C1C1E),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (context) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Select Disguise',
                  style: TextStyle(color: Colors.white, fontSize: 18, fontWeight: FontWeight.bold),
                ),
              ),
              ListTile(
                leading: const Icon(Icons.calculate, color: Colors.white),
                title: const Text('Calculator (iOS 18 Style)', style: TextStyle(color: Colors.white)),
                onTap: () {
                  ref.read(settingsProvider.notifier).updateDisguise(DisguiseType.calculator);
                  Navigator.pop(context);
                },
              ),
              const Divider(height: 1, color: Color(0xFF3A3A3C)),
              ListTile(
                leading: const Icon(Icons.sticky_note_2_outlined, color: Colors.white),
                title: const Text('Notepad (iOS Notes Style)', style: TextStyle(color: Colors.white)),
                subtitle: const Text(
                  'Type your PIN into any note to unlock',
                  style: TextStyle(color: Color(0xFF8E8E93), fontSize: 12),
                ),
                onTap: () {
                  ref.read(settingsProvider.notifier).updateDisguise(DisguiseType.notes);
                  Navigator.pop(context);
                },
              ),
            ],
          ),
        );
      },
    );
  }

  void _showChangePinDialog(BuildContext context, WidgetRef ref, bool isMaster) {
    final currentVaultType = ref.read(currentVaultTypeProvider);
    
    // Double-check: prevent Master PIN dialog in decoy mode
    if (isMaster && currentVaultType == VaultType.decoy) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: const Row(
            children: [
              Icon(Icons.security, color: Colors.white),
              SizedBox(width: 12),
              Text('Master PIN cannot be changed from Decoy Vault'),
            ],
          ),
          backgroundColor: Colors.red[700],
        ),
      );
      return;
    }
    
    final controller = TextEditingController();
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1C1C1E),
        title: Text('Change ${isMaster ? 'Master' : 'Decoy'} PIN', style: const TextStyle(color: Colors.white)),
        content: TextField(
          controller: controller,
          style: const TextStyle(color: Colors.white),
          decoration: const InputDecoration(
            hintText: 'Enter new code (e.g. 77+88)',
            hintStyle: TextStyle(color: Colors.grey),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              if (controller.text.isNotEmpty) {
                try {
                  if (isMaster) {
                    await ref.read(settingsProvider.notifier).updateMasterCode(controller.text);
                  } else {
                    await ref.read(settingsProvider.notifier).updateDecoyCode(controller.text);
                  }
                  if (context.mounted) Navigator.pop(context);
                } on SecurityException catch (e) {
                  if (context.mounted) {
                    Navigator.pop(context);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(e.message),
                        backgroundColor: Colors.red[700],
                      ),
                    );
                  }
                }
              }
            },
            child: const Text('Save'),
          ),
        ],
      ),
    );
  }

  void _showClearDecoyConfirmation(BuildContext context, WidgetRef ref) {
    showDialog(
      context: context,
      builder: (context) => AlertDialog(
        backgroundColor: const Color(0xFF1C1C1E),
        title: const Text('Clear Decoy Vault', style: TextStyle(color: Colors.white)),
        content: const Text(
          'This will permanently delete all files in the decoy vault. This action cannot be undone.',
          style: TextStyle(color: Colors.grey),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () async {
              await ref.read(vaultProvider.notifier).wipeDecoyVault();
              if (context.mounted) {
                Navigator.pop(context);
                ScaffoldMessenger.of(context).showSnackBar(
                  const SnackBar(content: Text('Decoy vault cleared')),
                );
              }
            },
            child: const Text('Clear', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );
  }
}
