import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';
import 'key_manager.dart';

// ---------------------------------------------------------------------------
// Isolate-safe helpers (top-level, no Flutter channel dependencies)
// ---------------------------------------------------------------------------

typedef _EncryptParams = ({
  String inputPath,
  String outputPath,
  bool deleteOriginal,
  List<int> keyBytes,
});

typedef _DecryptParams = ({
  String absolutePath,
  List<int> keyBytes,
});

/// Runs inside a worker isolate — no Flutter or platform-channel access.
Future<void> _encryptFileIsolate(_EncryptParams p) async {
  const chunkSize = 512 * 1024;
  final algorithm = AesGcm.with256bits();
  final secretKey = SecretKey(p.keyBytes);

  final raf = await File(p.inputPath).open();
  final outRaf = await File(p.outputPath).open(mode: FileMode.write);
  final buffer = Uint8List(chunkSize);
  int bytesRead;

  try {
    while ((bytesRead = await raf.readInto(buffer)) > 0) {
      final chunk =
          bytesRead == chunkSize ? buffer : buffer.sublist(0, bytesRead);
      final secretBox = await algorithm.encrypt(chunk, secretKey: secretKey);
      await outRaf.writeFrom(secretBox.concatenation());
    }
  } finally {
    await raf.close();
    await outRaf.close();
  }

  if (p.deleteOriginal) await File(p.inputPath).delete();
}

/// Runs inside a worker isolate — no Flutter or platform-channel access.
Future<Uint8List> _decryptFileIsolate(_DecryptParams p) async {
  const chunkSize = 512 * 1024;
  const overhead = 28; // 12 nonce + 16 MAC
  const encryptedChunkSize = chunkSize + overhead;

  final algorithm = AesGcm.with256bits();
  final secretKey = SecretKey(p.keyBytes);
  final output = BytesBuilder();
  final raf = await File(p.absolutePath).open();
  final buffer = Uint8List(encryptedChunkSize);

  try {
    int bytesRead;
    while ((bytesRead = await raf.readInto(buffer)) > 0) {
      final chunkBytes = buffer.sublist(0, bytesRead);
      final secretBox = SecretBox.fromConcatenation(
        chunkBytes,
        nonceLength: 12,
        macLength: 16,
      );
      final decrypted =
          await algorithm.decrypt(secretBox, secretKey: secretKey);
      output.add(decrypted);
    }
  } finally {
    await raf.close();
  }

  return output.toBytes();
}

// ---------------------------------------------------------------------------
// Public service
// ---------------------------------------------------------------------------

class EncryptionService {
  final KeyManager _keyManager;
  final AesGcm _algorithm = AesGcm.with256bits();
  static const int _chunkSize = 512 * 1024; // 512 KB chunks
  // 12-byte nonce + 16-byte MAC per chunk
  static const int _overhead = 28;

  EncryptionService(this._keyManager);

  /// Encrypts bytes and returns the concatenated [Nonce + Ciphertext + Mac].
  Future<Uint8List> encryptData(Uint8List data) async {
    final secretKey = await _keyManager.getMasterKey();
    final secretBox = await _algorithm.encrypt(data, secretKey: secretKey);
    return secretBox.concatenation();
  }

  /// Decrypts concatenated bytes [Nonce + Ciphertext + Mac].
  Future<Uint8List> decryptData(Uint8List encryptedData) async {
    final secretKey = await _keyManager.getMasterKey();
    final secretBox = SecretBox.fromConcatenation(
      encryptedData,
      nonceLength: 12,
      macLength: 16,
    );
    final decrypted = await _algorithm.decrypt(secretBox, secretKey: secretKey);
    return Uint8List.fromList(decrypted);
  }

  /// Encrypts [originalFile] in 512 KB AES-GCM chunks, writing to [newPath].
  /// Runs in a worker isolate so the main thread stays responsive for large files.
  Future<File> encryptFile(
    File originalFile,
    String newPath, {
    bool deleteOriginal = false,
  }) async {
    final keyBytes = await (await _keyManager.getMasterKey()).extractBytes();
    await Isolate.run(() => _encryptFileIsolate((
          inputPath: originalFile.absolute.path,
          outputPath: newPath,
          deleteOriginal: deleteOriginal,
          keyBytes: keyBytes,
        )));
    return File(newPath);
  }

  /// Decrypts a file encrypted by [encryptFile] (chunked AES-GCM).
  /// Runs in a worker isolate so the main thread stays responsive for large files.
  Future<Uint8List> decryptFile(File encryptedFile) async {
    final keyBytes = await (await _keyManager.getMasterKey()).extractBytes();
    return Isolate.run(() => _decryptFileIsolate((
          absolutePath: encryptedFile.absolute.path,
          keyBytes: keyBytes,
        )));
  }

  /// Streaming decryption for range-request video playback.
  ///
  /// [start] / [end] are byte offsets in the *virtual* decrypted stream.
  /// Exactly (end - start + 1) bytes are yielded when [end] is provided.
  Stream<List<int>> decryptStream(
    File encryptedFile,
    int start, [
    int? end,
  ]) async* {
    final secretKey = await _keyManager.getMasterKey();
    final fileSize = await encryptedFile.length();
    final encryptedChunkSize = _chunkSize + _overhead;

    // How many decrypted bytes to emit total (null = stream to EOF).
    final requestedBytes = end != null ? (end - start + 1) : null;

    int currentChunkIndex = start ~/ _chunkSize;
    int offsetInChunk = start % _chunkSize;
    int totalYielded = 0;

    final raf = await encryptedFile.open();
    try {
      while (true) {
        final encryptedStart = currentChunkIndex * encryptedChunkSize;
        if (encryptedStart >= fileSize) break;
        if (requestedBytes != null && totalYielded >= requestedBytes) break;

        await raf.setPosition(encryptedStart);

        int bytesToRead = encryptedChunkSize;
        if (encryptedStart + bytesToRead > fileSize) {
          bytesToRead = fileSize - encryptedStart;
        }
        if (bytesToRead < _overhead) break; // Truncated / corrupt chunk.

        final encryptedBytes = await raf.read(bytesToRead);
        final secretBox = SecretBox.fromConcatenation(
          encryptedBytes,
          nonceLength: 12,
          macLength: 16,
        );
        final decryptedChunk =
            await _algorithm.decrypt(secretBox, secretKey: secretKey);

        // Slice to the requested portion of this chunk.
        List<int> slice = decryptedChunk.sublist(offsetInChunk);

        if (requestedBytes != null) {
          final remaining = requestedBytes - totalYielded;
          if (slice.length > remaining) {
            slice = slice.sublist(0, remaining);
          }
        }

        if (slice.isNotEmpty) {
          yield slice;
          totalYielded += slice.length;
        }

        offsetInChunk = 0; // Only applies to the first chunk.
        currentChunkIndex++;
      }
    } finally {
      await raf.close();
    }
  }

  /// Returns the virtual (decrypted) byte length of an encrypted file.
  Future<int> getDecryptedSize(File encryptedFile) async {
    final fileSize = await encryptedFile.length();
    final encryptedChunkSize = _chunkSize + _overhead;

    final fullChunks = fileSize ~/ encryptedChunkSize;
    final remainder = fileSize % encryptedChunkSize;

    int size = fullChunks * _chunkSize;
    if (remainder > 0) size += (remainder - _overhead);
    return size;
  }
}
