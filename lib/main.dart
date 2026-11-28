import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:project_vault_67/core/security/secure_overlay.dart';
import 'package:project_vault_67/core/utils/panic_flip_provider.dart';
import 'package:project_vault_67/features/disguise/view/calculator_screen.dart';
import 'package:project_vault_67/features/disguise/view/notepad_screen.dart';
import 'package:project_vault_67/features/settings/data/settings_repository.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';

final navigatorKey = GlobalKey<NavigatorState>();

void main() {
  // Catch all Flutter framework errors
  FlutterError.onError = (FlutterErrorDetails details) {
    debugPrint('==== FLUTTER ERROR ====');
    debugPrint(details.toString());
  };

  runZonedGuarded(() {
    WidgetsFlutterBinding.ensureInitialized();
    runApp(const ProviderScope(child: MyApp()));
  }, (error, stack) {
    debugPrint('==== UNHANDLED ERROR ====');
    debugPrint('Error: $error');
    debugPrint('Stack: $stack');
  });
}

class MyApp extends ConsumerWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Initialize panic flip provider with navigator key - DEFER to post-frame
    WidgetsBinding.instance.addPostFrameCallback((_) {
      try {
        ref.read(panicFlipProvider.notifier).initialize(navigatorKey);
      } catch (e) {
        debugPrint('PanicFlipProvider init error: $e');
      }
    });

    return MaterialApp(
      title: 'Calculator', // App Store / launcher name stays neutral
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.deepPurple),
        useMaterial3: true,
      ),
      navigatorKey: navigatorKey,
      builder: (context, child) =>
          SecureOverlay(navigatorKey: navigatorKey, child: child!),
      home: const _DisguiseGate(),
      debugShowCheckedModeBanner: false,
    );
  }
}

/// Routes to the correct disguise screen without flashing the wrong one.
///
/// Watches [settingsProvider] directly — its state is updated synchronously
/// whenever the disguise changes in Settings, so this gate always reflects
/// the current selection immediately.  The [isLoaded] flag gates display
/// until the async secure-storage read completes (preventing a calculator
/// flash while loading for Notes users).
class _DisguiseGate extends ConsumerWidget {
  const _DisguiseGate();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    if (!settings.isLoaded) {
      return const Scaffold(backgroundColor: Colors.black);
    }
    return settings.disguiseType == DisguiseType.notes
        ? const NotepadScreen()
        : const CalculatorScreen();
  }
}
