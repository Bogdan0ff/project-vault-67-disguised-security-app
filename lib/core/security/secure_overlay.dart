import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/features/vault/viewmodel/vault_viewmodel.dart';

class SecureOverlay extends ConsumerStatefulWidget {
  final Widget child;

  // Pass the app-level NavigatorKey so we can pop routes from outside the tree.
  final GlobalKey<NavigatorState>? navigatorKey;

  const SecureOverlay({
    super.key,
    required this.child,
    this.navigatorKey,
  });

  @override
  ConsumerState<SecureOverlay> createState() => _SecureOverlayState();
}

class _SecureOverlayState extends ConsumerState<SecureOverlay>
    with WidgetsBindingObserver {
  bool _isSecure = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    switch (state) {
      case AppLifecycleState.inactive:
        // App is losing focus (notification pull-down, incoming call, app switcher
        // gesture starting). Show blur immediately so the OS snapshot is blurred.
        setState(() => _isSecure = true);

      case AppLifecycleState.paused:
        // App is fully in background. Lock the vault: pop to calculator and
        // discard the in-memory file list so re-entry always requires the PIN.
        widget.navigatorKey?.currentState?.popUntil((route) => route.isFirst);
        try {
          ref.invalidate(vaultProvider);
        } catch (_) {}
        setState(() => _isSecure = true);

      case AppLifecycleState.resumed:
        setState(() => _isSecure = false);

      default:
        break;
    }
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        if (_isSecure)
          Positioned.fill(
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
              child: Container(
                color: Colors.black.withValues(alpha: 0.9),
                child: const Center(
                  child: Icon(Icons.lock, size: 80, color: Colors.white24),
                ),
              ),
            ),
          ),
      ],
    );
  }
}
