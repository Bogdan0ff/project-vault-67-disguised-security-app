import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/core/utils/panic_flip_provider.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';
import 'package:project_vault_67/features/settings/view/settings_screen.dart';
import 'package:project_vault_67/features/vault/view/gallery_screen.dart';
import 'package:project_vault_67/features/vault/viewmodel/gallery_selection_provider.dart';
import 'package:project_vault_67/features/vault/viewmodel/vault_viewmodel.dart';

class VaultScreen extends ConsumerStatefulWidget {
  final VaultType vaultType;
  const VaultScreen({super.key, required this.vaultType});

  @override
  ConsumerState<VaultScreen> createState() => _VaultScreenState();
}

class _VaultScreenState extends ConsumerState<VaultScreen> {
  @override
  void initState() {
    super.initState();
    
    // CRITICAL: Set the current vault type for security isolation
    WidgetsBinding.instance.addPostFrameCallback((_) {
      ref.read(currentVaultTypeProvider.notifier).state = widget.vaultType;
    });
    
    // Start panic flip sensor
    ref.read(panicFlipProvider.notifier).startListening();
    
    // Initialize Vault with correct type
    WidgetsBinding.instance.addPostFrameCallback((_) {
       ref.read(vaultProvider.notifier).openVault(widget.vaultType);
    });
  }

  @override
  void dispose() {
    // Stop panic flip sensor
    ref.read(panicFlipProvider.notifier).stopListening();
    
    // Reset vault type to master when leaving (safety measure)
    // Note: This runs on dispose, so we're safe to access ref here
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDecoy = widget.vaultType == VaultType.decoy;
    
    return Scaffold(
      backgroundColor: const Color(0xFF000000),
      appBar: AppBar(
        title: Text(
          isDecoy ? 'My Files' : 'Secret Vault',
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w600,
          ),
        ),
        backgroundColor: const Color(0xFF1a1a1a),
        foregroundColor: Colors.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.white),
        actions: [
          // Select / Cancel toggle — visible in both master and decoy vaults.
          Builder(builder: (context) {
            final selection = ref.watch(gallerySelectionProvider);
            final selectionNotifier =
                ref.read(gallerySelectionProvider.notifier);
            if (selection.active) {
              return TextButton(
                onPressed: selectionNotifier.exit,
                child: const Text('Cancel',
                    style: TextStyle(color: Colors.blue, fontSize: 15)),
              );
            }
            return TextButton(
              onPressed: selectionNotifier.enter,
              child: const Text('Select',
                  style: TextStyle(color: Colors.blue, fontSize: 15)),
            );
          }),
          // SECURITY: Settings icon visible ONLY in Master vault
          if (!isDecoy) ...[
            IconButton(
              icon: const Icon(Icons.settings, color: Colors.white70),
              onPressed: () {
                HapticFeedback.lightImpact();
                Navigator.of(context).push(
                  MaterialPageRoute(builder: (_) => const SettingsScreen()),
                );
              },
            ),
            // Security badge for master vault
            Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Icon(
                Icons.verified_user,
                color: Colors.green[400],
                size: 20,
              ),
            ),
          ],
        ],
      ),
      body: const GalleryScreen(),
    );
  }
}
