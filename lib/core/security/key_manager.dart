import 'dart:convert';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:cryptography/cryptography.dart';
import 'security_constants.dart';

class KeyManager {
  final FlutterSecureStorage _storage;

  KeyManager({FlutterSecureStorage? storage})
      : _storage = storage ?? const FlutterSecureStorage();

  Future<SecretKey> getMasterKey() => _getKey(SecurityConstants.masterKeyAlias);
  
  Future<SecretKey> getDecoyKey() => _getKey(SecurityConstants.decoyKeyAlias);

  Future<SecretKey> _getKey(String alias) async {
    String? base64Key = await _storage.read(key: alias);

    if (base64Key == null) {
      final algorithm = AesGcm.with256bits();
      final secretKey = await algorithm.newSecretKey();
      final newKeyBytes = await secretKey.extractBytes();
      base64Key = base64Encode(newKeyBytes);
      
      await _storage.write(
        key: alias,
        value: base64Key,
      );
      return secretKey;
    } else {
      final keyBytes = base64Decode(base64Key);
      return SecretKey(keyBytes);
    }
  }

  Future<void> clearKeys() async {
    await _storage.deleteAll();
  }
}
