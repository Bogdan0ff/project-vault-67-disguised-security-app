import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

class AuthService {
  final _algorithm = Argon2id(
    parallelism: 1,
    memory: 10000, 
    iterations: 2,
    hashLength: 32, 
  );

  /// Hashes a PIN using Argon2id.
  /// Returns "base64(salt):base64(hash)"
  Future<String> hashPin(String pin) async {
    final salt = _generateSalt();
    final secretKey = SecretKey(utf8.encode(pin)); // PIN as password

    final secretBox = await _algorithm.deriveKey(
      secretKey: secretKey,
      nonce: salt,
    );
    final hashBytes = await secretBox.extractBytes();

    final saltStr = base64Encode(salt);
    final hashStr = base64Encode(hashBytes);

    return '$saltStr:$hashStr';
  }

  /// Verifies a PIN against a stored hash "salt:hash".
  Future<bool> verifyPin(String pin, String storedHash) async {
    final parts = storedHash.split(':');
    if (parts.length != 2) return false;

    final salt = base64Decode(parts[0]);
    final expectedHashBytes = base64Decode(parts[1]);

    final secretKey = SecretKey(utf8.encode(pin));
    
    final derivedKey = await _algorithm.deriveKey(
      secretKey: secretKey,
      nonce: salt,
    );
    final derivedHashBytes = await derivedKey.extractBytes();

    // Constant time comparison (manual for List<int>)
    if (derivedHashBytes.length != expectedHashBytes.length) return false;
    
    var result = 0;
    for (var i = 0; i < derivedHashBytes.length; i++) {
        result |= derivedHashBytes[i] ^ expectedHashBytes[i];
    }
    return result == 0;
  }

  Uint8List _generateSalt() {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(16, (_) => random.nextInt(256)));
  }
}
