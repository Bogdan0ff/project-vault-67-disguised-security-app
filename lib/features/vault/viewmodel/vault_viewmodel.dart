import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:photo_manager/photo_manager.dart';
import 'package:project_vault_67/core/database/database_helper.dart';
import 'package:project_vault_67/core/security/encryption_service.dart';
import 'package:project_vault_67/core/security/key_manager.dart';
import 'package:project_vault_67/features/vault/data/media_vault_manager.dart';

// ── Models ────────────────────────────────────────────────────────────────

class VaultFile {
  final int id;
  final String path;
  final String type;
  final String? originalName;
  final String? thumbnailPath;
  final DateTime createdAt;
  final int? folderId;
  final bool isFavorite;

  VaultFile({
    required this.id,
    required this.path,
    required this.type,
    this.originalName,
    this.thumbnailPath,
    required this.createdAt,
    this.folderId,
    this.isFavorite = false,
  });

  factory VaultFile.fromMap(Map<String, dynamic> map) {
    return VaultFile(
      id: map['id'],
      path: map['path'],
      type: map['type'],
      originalName: map['original_name'],
      thumbnailPath: map['thumbnail_path'],
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['created_at']),
      folderId: map['folder_id'] as int?,
      isFavorite: (map['is_favorite'] ?? 0) == 1,
    );
  }
}

class VaultFolder {
  final int id;
  final String name;
  final DateTime createdAt;
  final int itemCount; // loaded separately for display

  const VaultFolder({
    required this.id,
    required this.name,
    required this.createdAt,
    this.itemCount = 0,
  });

  factory VaultFolder.fromMap(Map<String, dynamic> map, {int itemCount = 0}) {
    return VaultFolder(
      id: map['id'],
      name: map['name'],
      createdAt: DateTime.fromMillisecondsSinceEpoch(map['created_at']),
      itemCount: itemCount,
    );
  }

  VaultFolder copyWith({String? name, int? itemCount}) => VaultFolder(
        id: id,
        name: name ?? this.name,
        createdAt: createdAt,
        itemCount: itemCount ?? this.itemCount,
      );
}

/// The combined state for the gallery: current folder context + contents.
class VaultContents {
  final List<VaultFolder> folders; // sub-folders at current level
  final List<VaultFile> files;     // files at current level
  final int? currentFolderId;      // null = root
  final String? currentFolderName;

  const VaultContents({
    this.folders = const [],
    this.files = const [],
    this.currentFolderId,
    this.currentFolderName,
  });

  bool get isAtRoot => currentFolderId == null;

  /// Convenience: all files (used by photo-detail swipe).
  List<VaultFile> get allFiles => files;
}

// ── ViewModel ────────────────────────────────────────────────────────────

class VaultViewModel extends Notifier<VaultContents> {
  late final DatabaseHelper _dbHelper;
  late final MediaVaultManager _mediaManager;

  VaultViewModel(this._dbHelper, this._mediaManager);

  @override
  VaultContents build() => const VaultContents();

  // ── Vault open ───────────────────────────────────────────────────────────

  Future<void> openVault(VaultType type) async {
    // Flush cached thumbnails before switching vaults so master and decoy
    // content can never bleed into each other's in-memory cache.
    _mediaManager.clearThumbCache();
    await _dbHelper.openVault(type);
    if (type == VaultType.master) {
      await _mediaManager.ingestIntruderSelfies();
    }
    await _loadContents(null);
  }

  // ── Navigation ───────────────────────────────────────────────────────────

  Future<void> navigateToFolder(VaultFolder folder) =>
      _loadContents(folder.id, folderName: folder.name);

  Future<void> navigateToRoot() => _loadContents(null);

  // ── Load ─────────────────────────────────────────────────────────────────

  Future<void> loadFiles() => _loadContents(state.currentFolderId,
      folderName: state.currentFolderName);

  Future<void> _loadContents(int? folderId, {String? folderName}) async {
    try {
      final folderMaps = folderId == null ? await _dbHelper.getFolders() : [];
      final fileMaps = await _dbHelper.getFiles(folderId: folderId);

      // Attach item counts to folders (root level only).
      final folders = await Future.wait(
        folderMaps.map((m) async {
          final count = await _dbHelper.fileCountInFolder(m['id'] as int);
          return VaultFolder.fromMap(m, itemCount: count);
        }),
      );

      state = VaultContents(
        folders: folders,
        files: fileMaps.map(VaultFile.fromMap).toList(),
        currentFolderId: folderId,
        currentFolderName: folderName,
      );
    } catch (_) {
      state = VaultContents(
          currentFolderId: folderId, currentFolderName: folderName);
    }
  }

  // ── Folder operations ─────────────────────────────────────────────────────

  Future<VaultFolder> createFolder(String name) async {
    final id = await _dbHelper.insertFolder(name.trim());
    await _loadContents(state.currentFolderId,
        folderName: state.currentFolderName);
    return state.folders.firstWhere((f) => f.id == id);
  }

  Future<void> renameFolder(VaultFolder folder, String newName) async {
    await _dbHelper.renameFolder(folder.id, newName.trim());
    await _loadContents(state.currentFolderId,
        folderName: state.currentFolderName);
  }

  /// Deletes folder; its files are moved to root automatically (DB ON DELETE SET NULL).
  Future<void> deleteFolder(VaultFolder folder) async {
    await _dbHelper.deleteFolder(folder.id);
    await _loadContents(state.currentFolderId,
        folderName: state.currentFolderName);
  }

  // ── File operations ───────────────────────────────────────────────────────

  Future<void> moveFilesToFolder(List<VaultFile> files, int? folderId) async {
    await _dbHelper.moveFiles(files.map((f) => f.id).toList(), folderId);
    await _loadContents(state.currentFolderId,
        folderName: state.currentFolderName);
  }

  Future<void> setFavorite(List<VaultFile> files, bool favorite) async {
    await _dbHelper.setFavorite(files.map((f) => f.id).toList(), favorite);
    await _loadContents(state.currentFolderId,
        folderName: state.currentFolderName);
  }

  Future<void> wipeDecoyVault() async {
    // Flush the thumbnail cache before wiping so decoy plaintext bytes
    // cannot survive in memory after the encrypted blobs are deleted.
    _mediaManager.clearThumbCache();
    // mediaManager restores the caller's vault connection before returning,
    // so currentType reflects the *actual* open vault — not the decoy.
    // The gallery is only blanked when the user was genuinely in the decoy.
    await _mediaManager.wipeDecoyVault();
    if (_dbHelper.currentType == VaultType.decoy) {
      state = const VaultContents();
    }
  }

  MediaVaultManager get mediaManager => _mediaManager;

  Future<void> importGallery() async {
    await PhotoManager.requestPermissionExtend();
  }
}

// ── Provider ─────────────────────────────────────────────────────────────

final vaultProvider =
    NotifierProvider<VaultViewModel, VaultContents>(() {
  final keyManager = KeyManager();
  final encryptionService = EncryptionService(keyManager);
  final dbHelper = DatabaseHelper(keyManager);
  final mediaManager = MediaVaultManager(encryptionService, dbHelper);
  return VaultViewModel(dbHelper, mediaManager);
});
