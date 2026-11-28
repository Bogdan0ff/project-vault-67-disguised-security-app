import 'dart:io';
import 'dart:typed_data';
import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/core/security/encryption_service.dart';
import 'package:project_vault_67/core/server/streaming_server.dart';
import 'package:uuid/uuid.dart';
import 'package:video_thumbnail/video_thumbnail.dart';
import 'package:flutter_image_compress/flutter_image_compress.dart';
import 'package:path/path.dart' as p;

class MediaVaultManager {
  final EncryptionService _encryptionService;
  final DatabaseHelper _dbHelper;
  final Uuid _uuid = const Uuid();
  StreamingServer? _server;

  // ── Thumbnail cache ───────────────────────────────────────────────────────
  // Keeps decrypted thumbnail bytes in memory so grid rebuilds (selection
  // toggles, drag-select setState) never re-decrypt already-visible tiles.
  // Cleared on vault open/wipe to prevent cross-vault leakage.
  final Map<String, Uint8List> _thumbCache = {};
  static const int _thumbCacheMaxSize = 300;

  /// Synchronous peek — returns cached bytes if available, null otherwise.
  Uint8List? peekThumbnail(String path) => _thumbCache[path];

  /// Clears the in-memory thumbnail cache.  Must be called whenever the
  /// active vault changes (openVault / wipeDecoyVault) for security isolation.
  void clearThumbCache() => _thumbCache.clear();

  MediaVaultManager(this._encryptionService, this._dbHelper);
  
  // Start server on demand
  Future<String> startServer() async {
    _server ??= StreamingServer(_encryptionService);
    await _server!.start();
    return 'http://127.0.0.1:${_server!.port}';
  }
  
  Future<void> stopServer() async {
    await _server?.stop();
    _server = null;
  }

  /// Resolves a DB-stored path to an absolute filesystem path.
  /// Handles three cases:
  ///   1. New relative paths (e.g. "vault/file.enc") — prepend current appDir.
  ///   2. Legacy absolute paths where the file still exists — return as-is.
  ///   3. Legacy absolute paths with a stale container UUID — extract the
  ///      relative portion after "/Documents/" and re-resolve against current appDir.
  Future<String> resolveAbsolutePath(String storedPath) async {
    if (!p.isAbsolute(storedPath)) {
      final appDir = await getApplicationDocumentsDirectory();
      return p.join(appDir.path, storedPath);
    }
    if (await File(storedPath).exists()) return storedPath;
    const marker = '/Documents/';
    final idx = storedPath.indexOf(marker);
    if (idx >= 0) {
      final relative = storedPath.substring(idx + marker.length);
      final appDir = await getApplicationDocumentsDirectory();
      return p.join(appDir.path, relative);
    }
    return storedPath;
  }

  /// Imports a list of assets from PhotoManager.
  /// 
  /// 1. Reads origin file.
  /// 2. Generates thumbnail.
  /// 3. Encrypts both.
  /// 4. Saves to Vault dir.
  /// 5. Deletes original (prompts user).
  Future<List<String>> importAssets(List<AssetEntity> assets,
      {int? folderId}) async {
    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/vault');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }

    List<String> importedIds = [];

    for (var asset in assets) {
      File? originalFile = await asset.file;
      if (originalFile == null) continue;

      try {
        final id = _uuid.v4();
        final ext = p.extension(originalFile.path);
        // Use .enc for images, .vid.enc for videos to distinguish if needed, but type DB column handles it.
        final encryptedFilename = '$id$ext.enc';
        final encryptedPath = p.join(vaultDir.path, encryptedFilename);
        
        File fileToEncrypt = originalFile;
        bool shouldCleanupTemp = false;

        // Strip Metadata for Images
        if (asset.type == AssetType.image) {
          final tempDir = await getTemporaryDirectory();
          final targetPath = p.join(tempDir.path, '${id}_clean.jpg');
          
          // Re-encode to strip EXIF.  Cap at 4096 px on the longest edge to
          // avoid OOM on 48 MP / 150 MB decoded RAW frames.
          final cleanFile = await FlutterImageCompress.compressAndGetFile(
            originalFile.absolute.path,
            targetPath,
            quality: 95,
            minWidth: 4096,
            minHeight: 4096,
            keepExif: false,
          );
          
          if (cleanFile != null) {
            fileToEncrypt = File(cleanFile.path);
            shouldCleanupTemp = true;
          }
        }

        // 1. Encrypt File (Clean or Original)
        await _encryptionService.encryptFile(
          fileToEncrypt, 
          encryptedPath, 
          deleteOriginal: false // We handle deletion logic below/outside
        );
        
        if (shouldCleanupTemp) {
          try { await fileToEncrypt.delete(); } catch (_) {}
        }

        // 2. Generate & Encrypt Thumbnail
        final thumbData = await _generateThumbnail(originalFile, asset.type);
        String? thumbPath;
        
        if (thumbData != null) {
          final thumbFilename = '${id}_thumb.jpg.enc';
          final thumbFilePath = p.join(vaultDir.path, thumbFilename);
          final thumbFile = File(p.join(vaultDir.path, '${id}_thumb.tmp'));
          await thumbFile.writeAsBytes(thumbData);
          
          await _encryptionService.encryptFile(
             thumbFile,
             thumbFilePath,
             deleteOriginal: true
          );
          thumbPath = thumbFilePath;
        }

        // 3. Save Metadata — store paths relative to appDir so they survive
        //    iOS container UUID rotation on reinstall/update.
        await _dbHelper.insertFile({
          'path': p.relative(encryptedPath, from: appDir.path),
          'type': asset.type == AssetType.video ? 'video' : 'image',
          'original_name': asset.title,
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'thumbnail_path': thumbPath != null ? p.relative(thumbPath, from: appDir.path) : null,
          if (folderId != null) 'folder_id': folderId,
        });

        // 4. Request Deletion
        importedIds.add(asset.id);

      } catch (e) {
        debugPrint('Error importing asset ${asset.id}: $e');
      }
    }

    // 5. Trigger System Prompt
    if (importedIds.isNotEmpty) {
      await PhotoManager.editor.deleteWithIds(importedIds);
    }
    
    return importedIds;
  }
  
  Future<Uint8List?> _generateThumbnail(File file, AssetType type) async {
    try {
      if (type == AssetType.video) {
        final uint8list = await VideoThumbnail.thumbnailData(
          video: file.path,
          imageFormat: ImageFormat.JPEG,
          maxWidth: 300, 
          quality: 75,
        );
        return uint8list;
      } else {
        // Image
        final result = await FlutterImageCompress.compressWithFile(
          file.absolute.path,
          minWidth: 300,
          minHeight: 300,
          quality: 70,
        );
        return result;
      }
    } catch (e) {
      debugPrint('Error generating thumbnail: $e');
      return null;
    }
  }

  /// Decrypts thumbnail for display (Memory only).
  /// Results are cached in [_thumbCache] so repeated calls (e.g. on grid
  /// rebuild after a selection toggle) return instantly without re-decrypting.
  Future<Uint8List?> getDecryptedThumbnail(String encryptedThumbPath) async {
    // Return cached bytes immediately if available.
    final cached = _thumbCache[encryptedThumbPath];
    if (cached != null) return cached;

    final file = File(await resolveAbsolutePath(encryptedThumbPath));
    if (!await file.exists()) return null;
    final data = await _encryptionService.decryptFile(file);
    // decryptFile returns non-nullable Uint8List; always cache on success.
    // Simple LRU: evict the oldest entry when the cap is reached.
    if (_thumbCache.length >= _thumbCacheMaxSize) {
      _thumbCache.remove(_thumbCache.keys.first);
    }
    _thumbCache[encryptedThumbPath] = data;
    return data;
  }

  /// Decrypts full media for display (Memory only - CAREFUL with large videos)
  Future<Uint8List> getDecryptedMedia(String encryptedPath) async {
    final file = File(await resolveAbsolutePath(encryptedPath));
    return await _encryptionService.decryptFile(file);
  }

  /// Wipes all files and database records for the decoy vault.
  ///
  /// Called from the master vault context (Settings), so we must restore
  /// the caller's vault connection afterwards instead of leaving it closed.
  Future<void> wipeDecoyVault() async {
    // Remember which vault the caller had open so we can restore it at the end.
    final previousType = _dbHelper.currentType;

    // 1. Switch to the decoy database (closes the currently-open vault).
    await _dbHelper.openVault(VaultType.decoy);
    final db = await _dbHelper.database;

    // 2. Delete encrypted blobs for ALL files — including those inside folders.
    //    getFiles() only returns root files (folder_id IS NULL), so query directly.
    final allFiles = await db.query('files');
    for (final fileData in allFiles) {
      final mediaPath = fileData['path'] as String?;
      final thumbPath = fileData['thumbnail_path'] as String?;

      if (mediaPath != null) {
        final file = File(await resolveAbsolutePath(mediaPath));
        if (await file.exists()) await file.delete();
      }

      if (thumbPath != null) {
        final file = File(await resolveAbsolutePath(thumbPath));
        if (await file.exists()) await file.delete();
      }
    }

    // 3. Clear all database records — files AND folders.
    await db.delete('files');
    await db.delete('folders');

    // 4. Restore the caller's vault connection.
    //    For master vault: re-opens vault.db so the gallery stays populated.
    //    For decoy vault (no current UI path): openVault early-returns (same type).
    await _dbHelper.openVault(previousType);
  }

  /// Replaces an encrypted file with new content (for editing)
  /// 1. Encrypt new bytes to temp file
  /// 2. Delete old encrypted file
  /// 3. Rename temp to original path
  /// 4. Generate new thumbnail
  /// 5. Update database record
  Future<void> replaceEncryptedMedia(String storedPath, Uint8List newBytes) async {
    final appDir = await getApplicationDocumentsDirectory();
    final vaultDir = Directory('${appDir.path}/vault');
    final absolutePath = await resolveAbsolutePath(storedPath);

    final tempPath = '$absolutePath.tmp';
    final tempFile = File('${vaultDir.path}/temp_edit.bin');
    await tempFile.writeAsBytes(newBytes);

    try {
      await _encryptionService.encryptFile(tempFile, tempPath, deleteOriginal: true);

      final oldFile = File(absolutePath);
      if (await oldFile.exists()) await oldFile.delete();

      await File(tempPath).rename(absolutePath);

      final thumbData = await _generateThumbnailFromBytes(newBytes);
      if (thumbData != null) {
        final db = await _dbHelper.database;
        // Query using the stored path (relative or legacy absolute) as it appears in the DB
        final records = await db.query(
          'files',
          where: 'path = ?',
          whereArgs: [storedPath],
        );

        if (records.isNotEmpty) {
          final existingThumbStored = records.first['thumbnail_path'] as String?;
          if (existingThumbStored != null) {
            final absoluteThumb = await resolveAbsolutePath(existingThumbStored);
            final thumbTempFile = File('${vaultDir.path}/thumb_temp.bin');
            await thumbTempFile.writeAsBytes(thumbData);
            await _encryptionService.encryptFile(
              thumbTempFile,
              absoluteThumb,
              deleteOriginal: true,
            );
          }

          await db.update(
            'files',
            {'created_at': DateTime.now().millisecondsSinceEpoch},
            where: 'path = ?',
            whereArgs: [storedPath],
          );
        }
      }
    } catch (e) {
      final tempFile2 = File(tempPath);
      if (await tempFile2.exists()) await tempFile2.delete();
      rethrow;
    }
  }
  
  /// Generates thumbnail from in-memory bytes
  Future<Uint8List?> _generateThumbnailFromBytes(Uint8List bytes) async {
    try {
      final result = await FlutterImageCompress.compressWithList(
        bytes,
        minWidth: 300,
        minHeight: 300,
        quality: 70,
      );
      return result;
    } catch (e) {
      debugPrint('Error generating thumbnail from bytes: $e');
      return null;
    }
  }

  /// Ingests any plaintext intruder selfies from security_logs into the master vault.
  /// Called on master vault open — encrypts, thumbnails, registers in DB, then deletes plaintext.
  Future<void> ingestIntruderSelfies() async {
    final appDir = await getApplicationDocumentsDirectory();
    final logDir = Directory(p.join(appDir.path, 'security_logs'));
    if (!await logDir.exists()) return;

    final vaultDir = Directory('${appDir.path}/vault');
    if (!await vaultDir.exists()) {
      await vaultDir.create(recursive: true);
    }

    // Evict oldest photos beyond a 50-file cap so security_logs/ never fills
    // the device — vault open is the only cleanup opportunity.
    const _maxIntruderPhotos = 50;
    final allEntries = await logDir.list().toList();
    final jpgFiles = allEntries
        .whereType<File>()
        .where((f) => f.path.endsWith('.jpg'))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path)); // filename has timestamp → oldest first
    if (jpgFiles.length > _maxIntruderPhotos) {
      for (final old in jpgFiles.sublist(0, jpgFiles.length - _maxIntruderPhotos)) {
        try { await old.delete(); } catch (_) {}
      }
    }

    final entries = await logDir.list().toList();
    for (final entry in entries) {
      if (entry is! File || !entry.path.endsWith('.jpg')) continue;

      try {
        final id = _uuid.v4();
        final encryptedPath = p.join(vaultDir.path, '$id.jpg.enc');

        await _encryptionService.encryptFile(entry, encryptedPath, deleteOriginal: false);

        final thumbData = await FlutterImageCompress.compressWithFile(
          entry.absolute.path,
          minWidth: 300,
          minHeight: 300,
          quality: 70,
        );

        String? thumbPath;
        if (thumbData != null) {
          final thumbFilePath = p.join(vaultDir.path, '${id}_thumb.jpg.enc');
          final thumbTempFile = File(p.join(vaultDir.path, '${id}_thumb.tmp'));
          await thumbTempFile.writeAsBytes(thumbData);
          await _encryptionService.encryptFile(thumbTempFile, thumbFilePath, deleteOriginal: true);
          thumbPath = thumbFilePath;
        }

        await _dbHelper.insertFile({
          'path': p.relative(encryptedPath, from: appDir.path),
          'type': 'intruder_selfie',
          'original_name': p.basename(entry.path),
          'created_at': DateTime.now().millisecondsSinceEpoch,
          'thumbnail_path': thumbPath != null ? p.relative(thumbPath, from: appDir.path) : null,
        });

        await entry.delete();
        debugPrint('Ingested intruder selfie: ${entry.path}');
      } catch (e) {
        debugPrint('Failed to ingest intruder selfie ${entry.path}: $e');
      }
    }
  }

  /// Deletes a vault file and its thumbnail
  Future<void> deleteFile(dynamic file) async {
    // Extract path from VaultFile or use string directly
    final String filePath;
    final String? thumbPath;
    final int? fileId;
    
    if (file is Map) {
      filePath = file['path'] as String;
      thumbPath = file['thumbnail_path'] as String?;
      fileId = file['id'] as int?;
    } else {
      // Assume VaultFile-like object with properties
      filePath = file.path as String;
      thumbPath = file.thumbnailPath as String?;
      fileId = file.id as int?;
    }
    
    // Delete encrypted media file
    final mediaFile = File(await resolveAbsolutePath(filePath));
    if (await mediaFile.exists()) await mediaFile.delete();

    // Delete thumbnail if exists
    if (thumbPath != null) {
      final thumbFile = File(await resolveAbsolutePath(thumbPath));
      if (await thumbFile.exists()) await thumbFile.delete();
    }
    
    // Remove from database
    if (fileId != null) {
      final db = await _dbHelper.database;
      await db.delete('files', where: 'id = ?', whereArgs: [fileId]);
    }
  }
}
