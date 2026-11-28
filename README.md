# Project Vault 67: a disguised media vault (Flutter)

A personal project exploring app-level security design on mobile. The app presents itself as a working calculator (or a notepad) and opens one of two separately encrypted media vaults, a master vault or a decoy vault, depending on the code typed.

**This is an educational project. It has not been security audited and should not be used to protect anything that matters.**

## Stack

Flutter and Dart (SDK ^3.10), Riverpod, `cryptography` (AES-GCM), `sqflite_sqlcipher`, `flutter_secure_storage`, `camera`, `shelf`, `video_player`/`chewie`, `flutter_image_compress`, `photo_manager`, `sensors_plus`. About 29 Dart files and 8,000 lines in `lib/`; the rest is Flutter platform scaffolding.

## What it does

- Calculator disguise (math evaluated with `math_expressions`) and a notepad disguise; entering the configured code opens the vault.
- Two vaults with separate database files and separate 256-bit keys, so the decoy vault holds different content. Settings cannot be changed from inside the decoy vault.
- Media files encrypted in 512 KB chunks with AES-256-GCM (per-chunk nonce and authentication tag), run in background isolates. Chunking allows random-access decryption for seeking in video.
- SQLCipher-encrypted database; per-vault keys are generated at runtime and kept in the OS keystore (Keychain / Android Keystore).
- Video playback through a small HTTP server that decrypts on the fly with range requests. **The server binds to the loopback interface (127.0.0.1) only**; it is not reachable from the local network.
- Intruder capture: after 3 failed unlock attempts (if enabled) the front camera saves a time-stamped photo.
- Gallery with thumbnails, image compression and EXIF stripping on import, and a "panic flip" (face-down) gesture that closes the vault.

## Honest limitations

- **Unlock codes are compared as plain strings and stored unhashed in secure storage.** The repository contains an Argon2id PIN-hashing service with a constant-time compare (`lib/core/security/auth_service.dart`), but it is **not wired into the app**; treat it as unfinished work, not a working feature.
- Default unlock codes are defined in `lib/features/settings/data/settings_repository.dart`. They are demo defaults; change them in Settings before any real use.
- Intruder photos are stored as plain image files (not encrypted).
- No automated tests. The default Flutter template test was removed from this repository because it does not match the app.
- Not published to any app store; no users.
- Built with AI coding assistants; I reviewed and can explain the design (key handling, chunked AES-GCM, the dual-vault structure).

## Run

```bash
flutter pub get
flutter run          # needs a device or simulator with camera/photo permissions
```

Platform folders (`android/`, `ios/`, `macos/`, `linux/`, `windows/`, `web/`) are the standard Flutter scaffolding. The iOS development team is left blank; select your own team in Xcode to build for a device.
