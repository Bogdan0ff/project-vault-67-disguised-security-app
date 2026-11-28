import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:sensors_plus/sensors_plus.dart';

class SensorManager {
  StreamSubscription<AccelerometerEvent>? _subscription;
  final VoidCallback onPanic;

  SensorManager({required this.onPanic});

  void startListening() {
    _subscription = accelerometerEventStream().listen((AccelerometerEvent event) {
      // Logic for Face Down
      // Z-axis is approx -9.8 when screen is facing up, +9.8 when facing down (or vice versa depending on device)
      // Actually standard: Z is +9.8 when lying on table face up.
      // Z is -9.8 when lying on table face down.
      // We check if Z < -8.0 (allow some tilt).
      
      if (event.z < -8.0) {
        onPanic();
      }
    });
  }

  void stopListening() {
    _subscription?.cancel();
    _subscription = null;
  }
}
