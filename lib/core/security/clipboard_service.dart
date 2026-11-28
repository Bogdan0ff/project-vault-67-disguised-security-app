import 'dart:async';
import 'package:flutter/services.dart';

class ClipboardSecurityService {
  Timer? _clearTimer;
  static const Duration _clearDelay = Duration(seconds: 60);

  void copySecurely(String text) {
    Clipboard.setData(ClipboardData(text: text)).then((_) {
      _startClearTimer();
    });
  }

  void _startClearTimer() {
    _clearTimer?.cancel();
    _clearTimer = Timer(_clearDelay, () {
      Clipboard.setData(const ClipboardData(text: ''));
    });
  }
}
