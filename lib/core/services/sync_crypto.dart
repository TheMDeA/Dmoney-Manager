import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:uuid/uuid.dart';

/// Thrown when ciphertext cannot be decrypted, verified, or parsed.
class SyncCryptoException implements Exception {
  SyncCryptoException(this.message, [this.cause]);

  final String message;
  final Object? cause;

  @override
  String toString() => 'SyncCryptoException: $message';
}

/// A 256-bit Data Encryption Key (DEK) for one Supabase owner.
///
/// Stored in Google Drive's hidden `appDataFolder` (`dmoney-sync-key.json`)
/// and cached locally in OS secure storage (Android Keystore / iOS Keychain).
/// Never sent to Supabase.
class SyncEncryptionKey {
  SyncEncryptionKey({
    required this.keyId,
    required this.bytes,
    required this.createdAt,
  }) {
    if (keyId.isEmpty) {
      throw ArgumentError.value(keyId, 'keyId', 'must not be empty');
    }
    if (bytes.length != SyncCryptoService.keyLengthBytes) {
      throw ArgumentError.value(
        bytes.length,
        'bytes.length',
        'must be ${SyncCryptoService.keyLengthBytes} bytes',
      );
    }
  }

  factory SyncEncryptionKey.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version != 1) {
      throw SyncCryptoException('Unsupported sync key version: $version');
    }
    final keyId = json['key_id'] as String?;
    final keyB64 = json['key_b64'] as String?;
    final createdRaw = json['created_at'] as String?;
    if (keyId == null || keyId.isEmpty || keyB64 == null || keyB64.isEmpty) {
      throw SyncCryptoException('Sync key file is missing required fields');
    }
    final Uint8List rawBytes;
    try {
      rawBytes = base64Decode(keyB64);
    } catch (e) {
      throw SyncCryptoException('Sync key file contains invalid base64', e);
    }
    if (rawBytes.length != SyncCryptoService.keyLengthBytes) {
      throw SyncCryptoException(
        'Sync key has invalid length: ${rawBytes.length} bytes',
      );
    }
    return SyncEncryptionKey(
      keyId: keyId,
      bytes: rawBytes,
      createdAt:
          DateTime.tryParse(createdRaw ?? '')?.toUtc() ??
          DateTime.now().toUtc(),
    );
  }

  final String keyId;
  final Uint8List bytes;
  final DateTime createdAt;

  SecretKey get secretKey => SecretKey(bytes);

  Map<String, dynamic> toJson() => {
    'version': 1,
    'key_id': keyId,
    'key_b64': base64Encode(bytes),
    'created_at': createdAt.toUtc().toIso8601String(),
  };
}

/// Client-side authenticated encryption (AES-256-GCM) for Supabase sync
/// rows and receipt photos.
///
/// Wire format (version 1):
///   `[version: 1 byte (0x01) | nonce: 12 bytes | ciphertext: N bytes | mac: 16 bytes]`
///
/// Every encryption binds Additional Authenticated Data (AAD) to the row's
/// `(ownerId, table, syncId)` or photo's `objectKey`, preventing ciphertext
/// substitution across rows, tables, or accounts.
class SyncCryptoService {
  SyncCryptoService({AesGcm? cipher, Random? random})
    : _cipher = cipher ?? AesGcm.with256bits(),
      _random = random ?? Random.secure();

  static const int formatVersion = 1;
  static const int keyLengthBytes = 32;
  static const int nonceLengthBytes = 12;
  static const int macLengthBytes = 16;
  static const int _minFrameLength = 1 + nonceLengthBytes + macLengthBytes;

  static const _uuid = Uuid();

  final AesGcm _cipher;
  final Random _random;

  /// Generates a fresh 256-bit random DEK with a random UUID v4 [keyId].
  SyncEncryptionKey generateKey() {
    final bytes = Uint8List(keyLengthBytes);
    for (var i = 0; i < keyLengthBytes; i++) {
      bytes[i] = _random.nextInt(256);
    }
    return SyncEncryptionKey(
      keyId: _uuid.v4(),
      bytes: bytes,
      createdAt: DateTime.now().toUtc(),
    );
  }

  /// Encrypts a JSON-serialisable row payload into a base64-encoded AEAD frame.
  Future<String> encryptRowPayload(
    Map<String, dynamic> payload, {
    required SyncEncryptionKey key,
    required String ownerId,
    required String table,
    required String syncId,
  }) async {
    final plaintext = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
    final aad = _rowAad(ownerId: ownerId, table: table, syncId: syncId);
    final frame = await _encryptFrame(plaintext, key: key, aad: aad);
    return base64Encode(frame);
  }

  /// Decrypts a base64-encoded AEAD frame back into its row payload map.
  Future<Map<String, dynamic>> decryptRowPayload(
    String ciphertextB64, {
    required SyncEncryptionKey key,
    required String ownerId,
    required String table,
    required String syncId,
  }) async {
    final Uint8List frame;
    try {
      frame = base64Decode(ciphertextB64);
    } catch (e) {
      throw SyncCryptoException('Invalid base64 ciphertext', e);
    }
    final aad = _rowAad(ownerId: ownerId, table: table, syncId: syncId);
    final plaintext = await _decryptFrame(frame, key: key, aad: aad);
    try {
      final decoded = jsonDecode(utf8.decode(plaintext));
      if (decoded is! Map<String, dynamic>) {
        throw SyncCryptoException('Decrypted row payload is not a JSON object');
      }
      return decoded;
    } on SyncCryptoException {
      rethrow;
    } catch (e) {
      throw SyncCryptoException('Decrypted row payload is invalid JSON', e);
    }
  }

  /// Encrypts raw receipt photo bytes with AAD bound to [objectKey].
  Future<Uint8List> encryptPhotoBytes(
    Uint8List plainBytes, {
    required SyncEncryptionKey key,
    required String objectKey,
  }) {
    return _encryptFrame(plainBytes, key: key, aad: _photoAad(objectKey));
  }

  /// Decrypts receipt photo bytes with AAD bound to [objectKey].
  Future<Uint8List> decryptPhotoBytes(
    Uint8List encryptedBytes, {
    required SyncEncryptionKey key,
    required String objectKey,
  }) {
    return _decryptFrame(encryptedBytes, key: key, aad: _photoAad(objectKey));
  }

  List<int> _rowAad({
    required String ownerId,
    required String table,
    required String syncId,
  }) => utf8.encode('dmoney:row:v$formatVersion:$ownerId:$table:$syncId');

  List<int> _photoAad(String objectKey) =>
      utf8.encode('dmoney:photo:v$formatVersion:$objectKey');

  Uint8List _generateNonce() {
    final nonce = Uint8List(nonceLengthBytes);
    for (var i = 0; i < nonceLengthBytes; i++) {
      nonce[i] = _random.nextInt(256);
    }
    return nonce;
  }

  Future<Uint8List> _encryptFrame(
    Uint8List plaintext, {
    required SyncEncryptionKey key,
    required List<int> aad,
  }) async {
    final nonce = _generateNonce();
    final box = await _cipher.encrypt(
      plaintext,
      secretKey: key.secretKey,
      nonce: nonce,
      aad: aad,
    );
    final frame = Uint8List(
      1 + nonceLengthBytes + box.cipherText.length + macLengthBytes,
    );
    frame[0] = formatVersion;
    frame.setRange(1, 1 + nonceLengthBytes, box.nonce);
    final ctStart = 1 + nonceLengthBytes;
    frame.setRange(ctStart, ctStart + box.cipherText.length, box.cipherText);
    frame.setRange(
      ctStart + box.cipherText.length,
      frame.length,
      box.mac.bytes,
    );
    return frame;
  }

  Future<Uint8List> _decryptFrame(
    Uint8List frame, {
    required SyncEncryptionKey key,
    required List<int> aad,
  }) async {
    if (frame.length < _minFrameLength) {
      throw SyncCryptoException('Encrypted payload is truncated');
    }
    final version = frame[0];
    if (version != formatVersion) {
      throw SyncCryptoException('Unsupported encryption format v$version');
    }
    final nonce = frame.sublist(1, 1 + nonceLengthBytes);
    final macStart = frame.length - macLengthBytes;
    final cipherText = frame.sublist(1 + nonceLengthBytes, macStart);
    final mac = Mac(frame.sublist(macStart));
    final box = SecretBox(cipherText, nonce: nonce, mac: mac);
    try {
      final clear = await _cipher.decrypt(
        box,
        secretKey: key.secretKey,
        aad: aad,
      );
      return Uint8List.fromList(clear);
    } on SecretBoxAuthenticationError catch (e) {
      throw SyncCryptoException(
        'Decryption authentication failed (wrong key or tampered data)',
        e,
      );
    } catch (e) {
      throw SyncCryptoException('Decryption failed', e);
    }
  }
}
