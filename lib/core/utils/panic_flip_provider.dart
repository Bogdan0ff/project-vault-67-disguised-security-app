import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:sensors_plus/sensors_plus.dart';
import 'package:project_vault_67/features/settings/viewmodel/settings_provider.dart';

class PanicFlipState {
  final bool isFaceDown;
  final DateTime? lastTrigger;
  
  PanicFlipState({
    this.isFaceDown = false,
    this.lastTrigger,
  });
  
  PanicFlipState copyWith({bool? isFaceDown, DateTime? lastTrigger}) {
    return PanicFlipState(
      isFaceDown: isFaceDown ?? this.isFaceDown,
      lastTrigger: lastTrigger ?? this.lastTrigger,
    );
  }
}

class PanicFlipNotifier extends Notifier<PanicFlipState> {
  StreamSubscription<AccelerometerEvent>? _subscription;
  GlobalKey<NavigatorState>? _navigatorKey;
  
  // Debouncing and stability
  static const Duration _cooldownDuration = Duration(seconds: 2);
  static const Duration _stabilityDuration = Duration(milliseconds: 300);
  static const double _faceDownThreshold = -8.0;
  static const int _sampleSize = 5;
  
  final List<double> _zReadings = [];
  Timer? _stabilityTimer;
  bool _isInCooldown = false;

  @override
  PanicFlipState build() {
    return PanicFlipState();
  }
  
  void initialize(GlobalKey<NavigatorState> navigatorKey) {
    _navigatorKey = navigatorKey;
  }
  
  void startListening() {
    if (_subscription != null) return; // Already listening
    
    _zReadings.clear();
    _stabilityTimer?.cancel();
    _isInCooldown = false;
    
    _subscription = accelerometerEventStream().listen((AccelerometerEvent event) {
      _processSensorEvent(event);
    });
  }
  
  void stopListening() {
    _subscription?.cancel();
    _subscription = null;
    _stabilityTimer?.cancel();
    _zReadings.clear();
    _isInCooldown = false;
  }
  
  void _processSensorEvent(AccelerometerEvent event) {
    // Skip if in cooldown
    if (_isInCooldown) return;
    
    // Add reading to buffer
    _zReadings.add(event.z);
    if (_zReadings.length > _sampleSize) {
      _zReadings.removeAt(0);
    }
    
    // Need at least 3 samples for averaging
    if (_zReadings.length < 3) return;
    
    // Calculate average
    final avgZ = _zReadings.reduce((a, b) => a + b) / _zReadings.length;
    
    // Check if face down
    final isFaceDown = avgZ < _faceDownThreshold;
    
    if (isFaceDown && !state.isFaceDown) {
      // Transition to face down - start stability timer
      _stabilityTimer?.cancel();
      _stabilityTimer = Timer(_stabilityDuration, () {
        // Still face down after stability period - check if enabled and trigger
        final settings = ref.read(settingsProvider);
        if (settings.panicFlipEnabled) {
          _triggerPanic();
        }
      });
      
      state = state.copyWith(isFaceDown: true);
    } else if (!isFaceDown && state.isFaceDown) {
      // Face up again - cancel pending trigger
      _stabilityTimer?.cancel();
      state = state.copyWith(isFaceDown: false);
    }
  }
  
  void _triggerPanic() {
    // Enter cooldown
    _isInCooldown = true;
    
    // Record trigger time
    state = state.copyWith(lastTrigger: DateTime.now());
    
    // Navigate to calculator (clear entire stack)
    if (_navigatorKey?.currentState != null) {
      _navigatorKey!.currentState!.popUntil((route) => route.isFirst);
    }
    
    // Reset cooldown after duration
    Timer(_cooldownDuration, () {
      _isInCooldown = false;
      state = state.copyWith(isFaceDown: false);
      _zReadings.clear();
    });
  }
}

final panicFlipProvider = NotifierProvider<PanicFlipNotifier, PanicFlipState>(() {
  return PanicFlipNotifier();
});
