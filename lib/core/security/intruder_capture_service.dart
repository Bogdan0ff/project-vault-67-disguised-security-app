import 'dart:io';
import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:image/image.dart' as img;
import 'package:path_provider/path_provider.dart';
import 'package:path/path.dart' as p;
import 'package:permission_handler/permission_handler.dart';

class IntruderCaptureService {
  CameraController? _controller;
  bool _isInit = false;

  Future<bool> _requestCameraPermission() async {
    final status = await Permission.camera.status;
    if (status.isGranted) {
      return true;
    }
    
    // Request permission
    final result = await Permission.camera.request();
    return result.isGranted;
  }

  Future<void> initialize() async {
    if (_isInit) return;

    // CRITICAL: Check permission BEFORE touching AVCaptureSession
    final hasPermission = await _requestCameraPermission();
    if (!hasPermission) {
      debugPrint("Camera permission denied - skipping intruder capture init");
      return;
    }

    try {
      final cameras = await availableCameras();
      if (cameras.isEmpty) {
        debugPrint("No cameras available");
        return;
      }

      // Find front camera
      final frontCam = cameras.firstWhere(
        (c) => c.lensDirection == CameraLensDirection.front,
        orElse: () => cameras.first,
      );

      _controller = CameraController(
        frontCam,
        ResolutionPreset.low,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );

      await _controller!.initialize();

      // Disable flash — covert capture; any flash alerts the intruder.
      // Isolated try/catch: some front cameras don't support setFlashMode
      // and would throw, which must not abort the whole init.
      try {
        await _controller!.setFlashMode(FlashMode.off);
      } catch (_) {}

      _isInit = true;
    } catch (e) {
      debugPrint("Camera init failed: $e");
      _isInit = false;
    }
  }

  Future<void> captureIntruder() async {
    // Check permission first before any camera access
    final hasPermission = await _requestCameraPermission();
    if (!hasPermission) {
      debugPrint("Camera permission denied - cannot capture intruder");
      return;
    }
    
    if (!_isInit || _controller == null) {
      await initialize();
    }
    
    if (_controller != null && _controller!.value.isInitialized) {
      try {
        final capturedAt = DateTime.now();
        final image = await _controller!.takePicture();

        // Move to secure non-gallery location
        final appDir = await getApplicationDocumentsDirectory();
        final logDir = Directory(p.join(appDir.path, 'security_logs'));
        if (!await logDir.exists()) await logDir.create();

        final newPath = p.join(
            logDir.path, 'intruder_${capturedAt.millisecondsSinceEpoch}.jpg');

        // Burn a date/time stamp into the pixels so the vault owner can see
        // exactly when the intrusion attempt occurred.
        try {
          final bytes = await image.readAsBytes();
          final decoded = img.decodeJpg(bytes);
          if (decoded != null) {
            // Respect EXIF orientation so the stamp lands at the visual bottom.
            final oriented = img.bakeOrientation(decoded);
            final label = _formatStamp(capturedAt);
            final x = 8;
            final y = oriented.height - 32;
            // Dark shadow for legibility on bright backgrounds.
            img.drawString(oriented, label,
                font: img.arial24,
                x: x + 1,
                y: y + 1,
                color: img.ColorRgb8(0, 0, 0));
            // White text on top.
            img.drawString(oriented, label,
                font: img.arial24,
                x: x,
                y: y,
                color: img.ColorRgb8(255, 255, 255));
            await File(newPath)
                .writeAsBytes(img.encodeJpg(oriented, quality: 90));
          } else {
            // Decode failed — save raw rather than lose the capture.
            await image.saveTo(newPath);
          }
        } catch (e) {
          // Watermark step failed — fall back to raw save.
          debugPrint('Watermark failed, saving raw: $e');
          await image.saveTo(newPath);
        }

        debugPrint('Intruder captured: $newPath');
      } catch (e) {
        debugPrint('Capture failed: $e');
      }
    }
  }

  /// Returns a zero-padded "YYYY-MM-DD HH:MM:SS" string for the stamp.
  String _formatStamp(DateTime d) {
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${d.year}-${pad(d.month)}-${pad(d.day)} '
        '${pad(d.hour)}:${pad(d.minute)}:${pad(d.second)}';
  }

  void dispose() {
    _controller?.dispose();
    _controller = null;
    _isInit = false;
  }
}
