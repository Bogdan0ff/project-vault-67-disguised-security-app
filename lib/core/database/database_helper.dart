import 'dart:convert';
import 'package:path/path.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import 'package:project_vault_67/core/security/key_manager.dart';

enum VaultType { master, decoy }

class DatabaseHelper {
  final KeyManager _keyManager;
  Database? _database;
  VaultType _currentType = VaultType.master;

  DatabaseHelper(this._keyManager);

  VaultType get currentType => _currentType;

  Future<Database> get database async {
    if (_database != null && _database!.isOpen) return _database!;
    throw Exception("Database not initialized. Call openVault() first.");
  }

  Future<void> openVault(VaultType type) async {
    if (_database != null) {
      if (_currentType == type && _database!.isOpen) return;
      await _database!.close();
    }
    _currentType = type;

    final dbPath = await getDatabasesPath();
    final filename = type == VaultType.master ? 'vault.db' : 'decoy_vault.db';
    final path = join(dbPath, filename);

    final key = type == VaultType.master
        ? await _keyManager.getMasterKey()
        : await _keyManager.getDecoyKey();

    final keyBytes = await key.extractBytes();
    final password = base64Encode(keyBytes);

    _database = await openDatabase(
      path,
      password: password,
      version: 3,
      onCreate: (db, version) async {
        await db.execute('''
          CREATE TABLE folders (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            name TEXT NOT NULL,
            created_at INTEGER NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE files (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            path TEXT NOT NULL,
            type TEXT NOT NULL,
            original_name TEXT,
            thumbnail_path TEXT,
            created_at INTEGER NOT NULL,
            folder_id INTEGER REFERENCES folders(id) ON DELETE SET NULL,
            is_favorite INTEGER NOT NULL DEFAULT 0
          )
        ''');
        await db.execute('''
          CREATE TABLE settings (
            key TEXT PRIMARY KEY,
            value TEXT
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS folders (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              name TEXT NOT NULL,
              created_at INTEGER NOT NULL
            )
          ''');
          await db.execute(
            'ALTER TABLE files ADD COLUMN folder_id INTEGER REFERENCES folders(id) ON DELETE SET NULL',
          );
        }
        if (oldVersion < 3) {
          await db.execute(
            'ALTER TABLE files ADD COLUMN is_favorite INTEGER NOT NULL DEFAULT 0',
          );
        }
      },
    );
  }

  Future<void> closeVault() async {
    if (_database != null) {
      await _database!.close();
      _database = null;
    }
  }

  // ── Files ─────────────────────────────────────────────────────────────────

  Future<int> insertFile(Map<String, dynamic> fileData) async {
    final db = await database;
    return db.insert('files', fileData);
  }

  /// Returns files at [folderId] (null = root / unorganised).
  Future<List<Map<String, dynamic>>> getFiles({int? folderId}) async {
    final db = await database;
    if (folderId == null) {
      return db.query(
        'files',
        where: 'folder_id IS NULL',
        orderBy: 'created_at DESC',
      );
    }
    return db.query(
      'files',
      where: 'folder_id = ?',
      whereArgs: [folderId],
      orderBy: 'created_at DESC',
    );
  }

  /// Moves [fileIds] into [folderId] (null = root).
  Future<void> moveFiles(List<int> fileIds, int? folderId) async {
    if (fileIds.isEmpty) return;
    final db = await database;
    final placeholders = List.filled(fileIds.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE files SET folder_id = ? WHERE id IN ($placeholders)',
      [folderId, ...fileIds],
    );
  }

  /// Marks [fileIds] as favourite (1) or not (0) in one batch UPDATE.
  Future<void> setFavorite(List<int> fileIds, bool favorite) async {
    if (fileIds.isEmpty) return;
    final db = await database;
    final ph = List.filled(fileIds.length, '?').join(',');
    await db.rawUpdate(
      'UPDATE files SET is_favorite = ? WHERE id IN ($ph)',
      [favorite ? 1 : 0, ...fileIds],
    );
  }

  // ── Folders ───────────────────────────────────────────────────────────────

  Future<int> insertFolder(String name) async {
    final db = await database;
    return db.insert('folders', {
      'name': name,
      'created_at': DateTime.now().millisecondsSinceEpoch,
    });
  }

  Future<List<Map<String, dynamic>>> getFolders() async {
    final db = await database;
    return db.query('folders', orderBy: 'created_at ASC');
  }

  Future<void> renameFolder(int id, String newName) async {
    final db = await database;
    await db.update('folders', {'name': newName},
        where: 'id = ?', whereArgs: [id]);
  }

  /// Deletes a folder; files inside are moved to root (folder_id = NULL).
  Future<void> deleteFolder(int id) async {
    final db = await database;
    await db.update('files', {'folder_id': null},
        where: 'folder_id = ?', whereArgs: [id]);
    await db.delete('folders', where: 'id = ?', whereArgs: [id]);
  }

  /// Number of files inside [folderId].
  Future<int> fileCountInFolder(int folderId) async {
    final db = await database;
    final result = await db.rawQuery(
      'SELECT COUNT(*) as c FROM files WHERE folder_id = ?',
      [folderId],
    );
    return (result.first['c'] as int?) ?? 0;
  }
}
