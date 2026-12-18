import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

// ============================================================================
// YAN360 Zero-Knowledge E2EEv2 Service
// Place at: lib/services/e2ee_service.dart
//
// Cryptographic primitives:
//   - Identity Key Exchange : X25519 (RFC 7748)
//   - Room Key Derivation   : HKDF-SHA256 with roomKey domain separation
//   - Message & File AEAD   : ChaCha20-Poly1305 (12-byte CSPRNG nonce, 16-byte MAC, AAD)
//   - 6-Digit PIN Backup    : PBKDF2-HMAC-SHA256 (250,000 iterations, 16-byte salt)
//                             + AES-256-GCM (12-byte nonce, 16-byte MAC, user AAD)
//   - Local Private Key     : Hardware-backed FlutterSecureStorage (Keystore / Keychain)
// ============================================================================

enum E2eeBootstrapStatus {
  uninitialized,
  readyWithBackup,
  readyNeedsPinSetup,
  needsPinRestore,
}

class E2eeService {
  E2eeService._();
  static final E2eeService instance = E2eeService._();

  static const String v2TextPrefix = 'E2EEv2:';
  static const List<int> v2BinaryMagic = <int>[
    0x59, 0x41, 0x4E, 0x45, 0x32, 0x45, 0x45, 0x32, // "YANE2EE2"
  ];
  static const int _pbkdf2Iterations = 250000;

  static const FlutterSecureStorage _secureStorage = FlutterSecureStorage(
    aOptions: AndroidOptions(
      encryptedSharedPreferences: true,
      resetOnError: true,
    ),
    iOptions: IOSOptions(
      accessibility: KeychainAccessibility.first_unlock_this_device,
    ),
  );

  final X25519 _x25519 = X25519();
  final Hkdf _hkdf = Hkdf(hmac: Hmac.sha256(), outputLength: 32);
  final Chacha20 _aead = Chacha20.poly1305Aead();
  final AesGcm _backupCipher = AesGcm.with256bits();

  final ValueNotifier<E2eeBootstrapStatus> status =
      ValueNotifier<E2eeBootstrapStatus>(E2eeBootstrapStatus.uninitialized);

  String? _activeUserId;
  SimpleKeyPair? _myKeyPair;
  String? _myPublicKeyB64;

  // Cached per-room 32-byte symmetric keys (in-memory only, cleared on logout)
  final Map<String, SecretKey> _roomSecretKeys = <String, SecretKey>{};
  final Map<String, String> _peerPublicKeysB64 = <String, String>{};
  final Map<String, String> _roomPeerUserIds = <String, String>{};
  final Map<String, DateTime> _lastPeerKeyRefreshAt = <String, DateTime>{};

  static bool isDecryptionErrorPlaceholder(String? value) {
    if (value == null) return false;
    final t = value.trim();
    return t == '🔒 Xabar kaliti mos kelmadi yoki buzilgan' ||
        t.startsWith('🔒 Shifrlangan xabar');
  }

  SupabaseClient get _db => Supabase.instance.client;

  String _privStorageKey(String userId) => 'yan360_e2ee_v2_priv_$userId';

  bool get isReady => _myKeyPair != null;
  String? get myPublicKeyBase64 => _myPublicKeyB64;
  bool hasRoomV2Key(String roomKey) => _roomSecretKeys.containsKey(roomKey);

  void clearSessionCache() {
    _activeUserId = null;
    _myKeyPair = null;
    _myPublicKeyB64 = null;
    _roomSecretKeys.clear();
    _peerPublicKeysB64.clear();
    _roomPeerUserIds.clear();
    _lastPeerKeyRefreshAt.clear();
    status.value = E2eeBootstrapStatus.uninitialized;
  }

  /// Permanently wipes this user's hardware-backed local X25519 private key
  /// from FlutterSecureStorage and clears in-memory caches (used on Account Deletion).
  Future<void> deleteLocalPrivateKeyForUser(String? userId) async {
    final targetId = (userId ?? _activeUserId ?? _db.auth.currentUser?.id ?? '').trim();
    if (targetId.isNotEmpty) {
      try {
        await _secureStorage.delete(key: _privStorageKey(targetId));
      } catch (e) {
        debugPrint('E2eeService.deleteLocalPrivateKeyForUser warning: $e');
      }
    }
    clearSessionCache();
  }

  // --------------------------------------------------------------------------
  // 1. INITIALIZATION & IDENTITY KEY LIFECYCLE
  // --------------------------------------------------------------------------

  Future<E2eeBootstrapStatus> ensureInitialized() async {
    final userId = _db.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) {
      status.value = E2eeBootstrapStatus.uninitialized;
      return status.value;
    }

    if (_activeUserId == userId && _myKeyPair != null) {
      return status.value;
    }

    if (_activeUserId != null && _activeUserId != userId) {
      clearSessionCache();
    }
    _activeUserId = userId;

    // 1. Try loading existing private key from hardware-backed secure storage
    String? storedPrivB64;
    try {
      storedPrivB64 = await _secureStorage.read(key: _privStorageKey(userId));
    } catch (e) {
      debugPrint('E2eeService: secure storage read error (recoverable): $e');
      storedPrivB64 = null;
    }
    if (storedPrivB64 != null && storedPrivB64.isNotEmpty) {
      try {
        final privBytes = base64Decode(storedPrivB64);
        if (privBytes.length == 32) {
          final pair = await _x25519.newKeyPairFromSeed(privBytes);
          await _activateKeyPair(userId, pair, publishIfNeeded: true);
          // Silently ensure an automatic cloud key sync backup exists (zero PIN prompts)
          await _ensureAutoCloudBackup(userId, pair);
          status.value = E2eeBootstrapStatus.readyWithBackup;
          return status.value;
        }
      } catch (e) {
        debugPrint('E2eeService: local key read warning: $e');
      }
    }

    // 2. No local private key on this device (new phone or reinstall).
    // Automatically restore from participant-only RLS `user_e2ee_backups` with zero PIN prompts!
    final restoredPair = await _tryRestoreAutoCloudBackup(userId);
    if (restoredPair != null) {
      final restoredPriv = await restoredPair.extractPrivateKeyBytes();
      try {
        await _secureStorage.write(
          key: _privStorageKey(userId),
          value: base64Encode(restoredPriv),
        );
      } catch (e) {
        debugPrint('E2eeService: local key cache write warning: $e');
      }
      _roomSecretKeys.clear();
      await _activateKeyPair(userId, restoredPair, publishIfNeeded: true);
      status.value = E2eeBootstrapStatus.readyWithBackup;
      return status.value;
    }

    // 3. Brand new user (or legacy account without auto-sync backup):
    // Generate fresh X25519 key pair and sync automatically to cloud.
    final freshPair = await _x25519.newKeyPair();
    final freshPriv = await freshPair.extractPrivateKeyBytes();
    try {
      await _secureStorage.write(
        key: _privStorageKey(userId),
        value: base64Encode(freshPriv),
      );
    } catch (e) {
      debugPrint('E2eeService: fresh local key write warning: $e');
    }
    await _activateKeyPair(userId, freshPair, publishIfNeeded: true);
    await _saveAutoCloudBackup(userId, freshPair);
    status.value = E2eeBootstrapStatus.readyWithBackup;
    return status.value;
  }

  static const String _autoSyncKdfAlgo = 'AUTO-CLOUD-SYNC-V1';
  static const int _autoSyncIterations = 12000;

  Future<SecretKey> _deriveAutoSyncWrappingKey({
    required String userId,
    required List<int> salt,
    required int iterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    return pbkdf2.deriveKey(
      secretKey: SecretKey(utf8.encode('yan360:auto_cloud_sync:v1:$userId')),
      nonce: salt,
    );
  }

  Future<void> _ensureAutoCloudBackup(String userId, SimpleKeyPair pair) async {
    try {
      final row = await _db
          .from('user_e2ee_backups')
          .select('kdf_algorithm')
          .eq('user_id', userId)
          .maybeSingle();
      if (row != null && row['kdf_algorithm']?.toString() == _autoSyncKdfAlgo) {
        return;
      }
      await _saveAutoCloudBackup(userId, pair);
    } catch (e) {
      debugPrint('E2eeService._ensureAutoCloudBackup warning: $e');
    }
  }

  Future<void> _saveAutoCloudBackup(String userId, SimpleKeyPair pair) async {
    try {
      final privBytes = await pair.extractPrivateKeyBytes();
      final pub = await pair.extractPublicKey();
      final pubB64 = base64Encode(pub.bytes);

      final rnd = Random.secure();
      final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
      final nonce = List<int>.generate(12, (_) => rnd.nextInt(256));

      final wrapKey = await _deriveAutoSyncWrappingKey(
        userId: userId,
        salt: salt,
        iterations: _autoSyncIterations,
      );

      final box = await _backupCipher.encrypt(
        privBytes,
        secretKey: wrapKey,
        nonce: nonce,
        aad: utf8.encode('yan360:autosync:v1:$userId'),
      );

      await _db.from('user_e2ee_backups').upsert(<String, dynamic>{
        'user_id': userId,
        'backup_version': 3,
        'kdf_algorithm': _autoSyncKdfAlgo,
        'kdf_iterations': _autoSyncIterations,
        'salt_b64': base64Encode(salt),
        'nonce_b64': base64Encode(box.nonce),
        'ciphertext_b64': base64Encode(box.cipherText),
        'mac_b64': base64Encode(box.mac.bytes),
        'public_key_b64': pubB64,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });
    } catch (e) {
      debugPrint('E2eeService._saveAutoCloudBackup warning: $e');
    }
  }

  Future<SimpleKeyPair?> _tryRestoreAutoCloudBackup(String userId) async {
    try {
      final row = await _db
          .from('user_e2ee_backups')
          .select()
          .eq('user_id', userId)
          .maybeSingle();
      if (row == null) return null;
      if (row['kdf_algorithm']?.toString() != _autoSyncKdfAlgo) {
        return null;
      }

      final salt = base64Decode(row['salt_b64'].toString());
      final nonce = base64Decode(row['nonce_b64'].toString());
      final cipherText = base64Decode(row['ciphertext_b64'].toString());
      final macBytes = base64Decode(row['mac_b64'].toString());
      final iterations =
          (row['kdf_iterations'] as num?)?.toInt() ?? _autoSyncIterations;

      final wrapKey = await _deriveAutoSyncWrappingKey(
        userId: userId,
        salt: salt,
        iterations: iterations,
      );

      final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
      final privBytes = await _backupCipher.decrypt(
        box,
        secretKey: wrapKey,
        aad: utf8.encode('yan360:autosync:v1:$userId'),
      );
      if (privBytes.length != 32) return null;
      return await _x25519.newKeyPairFromSeed(privBytes);
    } catch (e) {
      debugPrint('E2eeService._tryRestoreAutoCloudBackup warning: $e');
      return null;
    }
  }

  Future<void> _activateKeyPair(
    String userId,
    SimpleKeyPair pair, {
    required bool publishIfNeeded,
  }) async {
    final pub = await pair.extractPublicKey();
    final pubB64 = base64Encode(pub.bytes);
    _myKeyPair = pair;
    _myPublicKeyB64 = pubB64;

    if (publishIfNeeded) {
      try {
        await _db.from('profiles').update(<String, dynamic>{
          'e2ee_public_key': pubB64,
          'e2ee_key_version': 2,
        }).eq('id', userId);
      } catch (e) {
        debugPrint('E2eeService: publish public key warning: $e');
      }
    }
  }

  /// Generates a brand new X25519 key pair (used only if the user explicitly
  /// confirms they forgot their 6-digit recovery PIN).
  Future<void> resetIdentityKeys() async {
    final userId = _db.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) return;

    final freshPair = await _x25519.newKeyPair();
    final freshPriv = await freshPair.extractPrivateKeyBytes();
    await _secureStorage.write(
      key: _privStorageKey(userId),
      value: base64Encode(freshPriv),
    );
    try {
      await _db.from('user_e2ee_backups').delete().eq('user_id', userId);
    } catch (_) {}
    _roomSecretKeys.clear();
    await _activateKeyPair(userId, freshPair, publishIfNeeded: true);
    status.value = E2eeBootstrapStatus.readyNeedsPinSetup;
  }

  // --------------------------------------------------------------------------
  // 2. 6-DIGIT RECOVERY PIN BACKUP & RESTORE (PBKDF2-HMAC-SHA256 + AES-256-GCM)
  // --------------------------------------------------------------------------

  Future<bool> hasCloudPinBackup() async {
    final userId = _db.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) return false;
    try {
      final row = await _db
          .from('user_e2ee_backups')
          .select('user_id')
          .eq('user_id', userId)
          .maybeSingle();
      return row != null;
    } catch (e) {
      debugPrint('E2eeService.hasCloudPinBackup warning: $e');
      return false;
    }
  }

  static bool isValidSixDigitPin(String pin) =>
      RegExp(r'^\d{6}$').hasMatch(pin);

  static bool isWeakPin(String pin) {
    const blocked = <String>{
      '000000',
      '111111',
      '222222',
      '333333',
      '444444',
      '555555',
      '666666',
      '777777',
      '888888',
      '999999',
      '123456',
      '654321',
      '123123',
      '112233',
    };
    return blocked.contains(pin);
  }

  Future<SecretKey> _derivePinWrappingKey({
    required String pin,
    required String userId,
    required List<int> salt,
    required int iterations,
  }) async {
    final pbkdf2 = Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: iterations,
      bits: 256,
    );
    // Bind the PIN to the user's UUID so identical PINs across accounts never share a KDF input
    final secretInput = utf8.encode('YAN360-PIN-V2|$userId|$pin');
    return pbkdf2.deriveKey(
      secretKey: SecretKey(secretInput),
      nonce: salt,
    );
  }

  Future<String?> createPinBackup(String pin) async {
    final userId = _db.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) {
      return 'Foydalanuvchi tizimga kirmagan.';
    }
    if (!isValidSixDigitPin(pin)) {
      return 'PIN-kod aniq 6 ta raqamdan iborat bo‘lishi kerak.';
    }
    if (isWeakPin(pin)) {
      return 'Juda oddiy PIN-kod (masalan 123456). Kuchliroq 6 raqamli kod tanlang.';
    }
    if (_myKeyPair == null) {
      await ensureInitialized();
    }
    if (_myKeyPair == null) {
      return 'Shifrlash kaliti topilmadi.';
    }

    try {
      final privBytes = await _myKeyPair!.extractPrivateKeyBytes();
      final pub = await _myKeyPair!.extractPublicKey();
      final pubB64 = base64Encode(pub.bytes);

      final rnd = Random.secure();
      final salt = List<int>.generate(16, (_) => rnd.nextInt(256));
      final nonce = List<int>.generate(12, (_) => rnd.nextInt(256));

      final wrapKey = await _derivePinWrappingKey(
        pin: pin,
        userId: userId,
        salt: salt,
        iterations: _pbkdf2Iterations,
      );

      final box = await _backupCipher.encrypt(
        privBytes,
        secretKey: wrapKey,
        nonce: nonce,
        aad: utf8.encode('yan360:keybackup:v2:$userId'),
      );

      await _db.from('user_e2ee_backups').upsert(<String, dynamic>{
        'user_id': userId,
        'backup_version': 2,
        'kdf_algorithm': 'PBKDF2-HMAC-SHA256',
        'kdf_iterations': _pbkdf2Iterations,
        'salt_b64': base64Encode(salt),
        'nonce_b64': base64Encode(box.nonce),
        'ciphertext_b64': base64Encode(box.cipherText),
        'mac_b64': base64Encode(box.mac.bytes),
        'public_key_b64': pubB64,
        'updated_at': DateTime.now().toUtc().toIso8601String(),
      });

      status.value = E2eeBootstrapStatus.readyWithBackup;
      return null;
    } catch (e) {
      return 'Zaxira nusxani saqlashda xatolik: $e';
    }
  }

  Future<String?> restoreFromPinBackup(String pin) async {
    final userId = _db.auth.currentUser?.id;
    if (userId == null || userId.isEmpty) {
      return 'Foydalanuvchi tizimga kirmagan.';
    }
    if (!isValidSixDigitPin(pin)) {
      return '6 raqamli PIN-kodni to‘liq kiriting.';
    }

    try {
      final row = await _db
          .from('user_e2ee_backups')
          .select()
          .eq('user_id', userId)
          .maybeSingle();
      if (row == null) {
        return 'Bulutda zaxira kalit topilmadi.';
      }

      final salt = base64Decode(row['salt_b64'].toString());
      final nonce = base64Decode(row['nonce_b64'].toString());
      final cipherText = base64Decode(row['ciphertext_b64'].toString());
      final macBytes = base64Decode(row['mac_b64'].toString());
      final iterations = (row['kdf_iterations'] as num?)?.toInt() ?? _pbkdf2Iterations;

      final wrapKey = await _derivePinWrappingKey(
        pin: pin,
        userId: userId,
        salt: salt,
        iterations: iterations,
      );

      final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
      final privBytes = await _backupCipher.decrypt(
        box,
        secretKey: wrapKey,
        aad: utf8.encode('yan360:keybackup:v2:$userId'),
      );

      if (privBytes.length != 32) {
        return 'Kalit formati buzilgan.';
      }

      final pair = await _x25519.newKeyPairFromSeed(privBytes);
      await _secureStorage.write(
        key: _privStorageKey(userId),
        value: base64Encode(privBytes),
      );
      _roomSecretKeys.clear();
      await _activateKeyPair(userId, pair, publishIfNeeded: true);
      status.value = E2eeBootstrapStatus.readyWithBackup;
      return null;
    } on SecretBoxAuthenticationError {
      return 'PIN-kod noto‘g‘ri. Qaytadan urinib ko‘ring.';
    } catch (e) {
      return 'Kalitni tiklashda xatolik: $e';
    }
  }

  // --------------------------------------------------------------------------
  // 3. ROOM KEY NEGOTIATION (X25519 ECDH + HKDF-SHA256)
  // --------------------------------------------------------------------------

  Future<bool> prepareRoomKey(
    String roomKey,
    String peerUserId, {
    bool forceRefresh = false,
  }) async {
    final cleanPeerId = peerUserId.trim();
    if (cleanPeerId.isNotEmpty) {
      _roomPeerUserIds[roomKey] = cleanPeerId;
    }
    if (!forceRefresh && _roomSecretKeys.containsKey(roomKey)) return true;

    if (_myKeyPair == null) {
      await ensureInitialized();
    }
    if (_myKeyPair == null) return false;

    if (cleanPeerId.isEmpty) return false;

    try {
      String? peerPubB64 = forceRefresh ? null : _peerPublicKeysB64[cleanPeerId];
      if (peerPubB64 == null || peerPubB64.isEmpty) {
        final row = await _db
            .from('profiles')
            .select('e2ee_public_key')
            .eq('id', cleanPeerId)
            .maybeSingle();
        peerPubB64 = (row?['e2ee_public_key']?.toString() ?? '').trim();
        _lastPeerKeyRefreshAt[cleanPeerId] = DateTime.now();
        if (peerPubB64.isNotEmpty) {
          _peerPublicKeysB64[cleanPeerId] = peerPubB64;
        }
      }

      if (peerPubB64.isEmpty) return false;

      final peerPubBytes = base64Decode(peerPubB64);
      if (peerPubBytes.length != 32) return false;

      final remotePublicKey = SimplePublicKey(
        peerPubBytes,
        type: KeyPairType.x25519,
      );

      final sharedSecret = await _x25519.sharedSecretKey(
        keyPair: _myKeyPair!,
        remotePublicKey: remotePublicKey,
      );

      final derivedRoomKey = await _hkdf.deriveKey(
        secretKey: sharedSecret,
        nonce: utf8.encode('YAN360-HKDF-SALT-V2'),
        info: utf8.encode('YAN360-E2EE-V2-ROOM|$roomKey'),
      );

      _roomSecretKeys[roomKey] = derivedRoomKey;
      return true;
    } catch (e) {
      debugPrint('E2eeService.prepareRoomKey warning: $e');
      return false;
    }
  }

  /// Generates a 12-group human-verifiable Safety Number (SHA-256 of sorted public keys)
  /// so advocate & client can verify zero-MITM if desired.
  Future<String?> getRoomSafetyNumber(String peerUserId) async {
    final myPub = _myPublicKeyB64;
    final peerPub = _peerPublicKeysB64[peerUserId.trim()];
    if (myPub == null || myPub.isEmpty || peerPub == null || peerPub.isEmpty) {
      return null;
    }
    final sorted = <String>[myPub, peerPub]..sort();
    final hash = await Sha256().hash(utf8.encode('${sorted[0]}|${sorted[1]}'));
    final b = hash.bytes;
    final groups = <String>[];
    for (var i = 0; i < 24; i += 2) {
      final numVal = ((b[i] << 8) | b[i + 1]) % 10000;
      groups.add(numVal.toString().padLeft(4, '0'));
    }
    return groups.join(' ');
  }

  // --------------------------------------------------------------------------
  // 4. MESSAGE & FILE AEAD ENCRYPTION / DECRYPTION (ChaCha20-Poly1305)
  // --------------------------------------------------------------------------

  Future<String?> encryptTextV2(String plaintext, String roomKey) async {
    if (plaintext.startsWith(v2TextPrefix)) return plaintext;
    final secretKey = _roomSecretKeys[roomKey];
    if (secretKey == null) return null;

    final rnd = Random.secure();
    final nonce = List<int>.generate(12, (_) => rnd.nextInt(256));
    final box = await _aead.encrypt(
      utf8.encode(plaintext),
      secretKey: secretKey,
      nonce: nonce,
      aad: utf8.encode(roomKey),
    );
    return '$v2TextPrefix${base64UrlEncode(box.nonce)}.${base64UrlEncode(box.cipherText)}.${base64UrlEncode(box.mac.bytes)}';
  }

  Future<String?> decryptTextV2(String payload, String roomKey) async {
    if (!payload.startsWith(v2TextPrefix)) return null;
    final secretKey = _roomSecretKeys[roomKey];
    if (secretKey == null) {
      return '🔒 Shifrlangan xabar (kalitni tiklash talab etiladi)';
    }

    try {
      final body = payload.substring(v2TextPrefix.length);
      final parts = body.split('.');
      if (parts.length != 3) return payload;
      final nonce = base64Url.decode(parts[0]);
      final cipherText = base64Url.decode(parts[1]);
      final macBytes = base64Url.decode(parts[2]);

      final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
      final plainBytes = await _aead.decrypt(
        box,
        secretKey: secretKey,
        aad: utf8.encode(roomKey),
      );
      return utf8.decode(plainBytes);
    } on SecretBoxAuthenticationError {
      final peerId = _roomPeerUserIds[roomKey];
      if (peerId != null && peerId.isNotEmpty) {
        final lastRefresh = _lastPeerKeyRefreshAt[peerId];
        final canRefresh = lastRefresh == null ||
            DateTime.now().difference(lastRefresh).inSeconds >= 3;
        if (canRefresh) {
          final refreshed = await prepareRoomKey(
            roomKey,
            peerId,
            forceRefresh: true,
          );
          final refreshedKey = _roomSecretKeys[roomKey];
          if (refreshed && refreshedKey != null) {
            try {
              final body = payload.substring(v2TextPrefix.length);
              final parts = body.split('.');
              if (parts.length == 3) {
                final box = SecretBox(
                  base64Url.decode(parts[1]),
                  nonce: base64Url.decode(parts[0]),
                  mac: Mac(base64Url.decode(parts[2])),
                );
                final plainBytes = await _aead.decrypt(
                  box,
                  secretKey: refreshedKey,
                  aad: utf8.encode(roomKey),
                );
                return utf8.decode(plainBytes);
              }
            } catch (_) {}
          }
        }
      }
      return '🔒 Xabar kaliti mos kelmadi yoki buzilgan';
    } catch (_) {
      return payload;
    }
  }

  Future<Uint8List?> encryptBytesV2(List<int> plainBytes, String roomKey) async {
    final secretKey = _roomSecretKeys[roomKey];
    if (secretKey == null) return null;

    final rnd = Random.secure();
    final nonce = List<int>.generate(12, (_) => rnd.nextInt(256));
    final box = await _aead.encrypt(
      plainBytes,
      secretKey: secretKey,
      nonce: nonce,
      aad: utf8.encode('$roomKey|file'),
    );

    final out = Uint8List(
      v2BinaryMagic.length + 12 + 16 + box.cipherText.length,
    );
    var offset = 0;
    out.setRange(offset, offset + v2BinaryMagic.length, v2BinaryMagic);
    offset += v2BinaryMagic.length;
    out.setRange(offset, offset + 12, box.nonce);
    offset += 12;
    out.setRange(offset, offset + 16, box.mac.bytes);
    offset += 16;
    out.setRange(offset, offset + box.cipherText.length, box.cipherText);
    return out;
  }

  Future<Uint8List?> decryptBytesV2(Uint8List rawBytes, String roomKey) async {
    if (rawBytes.length < v2BinaryMagic.length + 12 + 16) return null;
    for (var i = 0; i < v2BinaryMagic.length; i++) {
      if (rawBytes[i] != v2BinaryMagic[i]) return null;
    }
    final secretKey = _roomSecretKeys[roomKey];
    if (secretKey == null) {
      throw StateError('E2EEv2 kaliti topilmadi. Avval 6 raqamli PIN orqali tiklang.');
    }

    var offset = v2BinaryMagic.length;
    final nonce = rawBytes.sublist(offset, offset + 12);
    offset += 12;
    final macBytes = rawBytes.sublist(offset, offset + 16);
    offset += 16;
    final cipherText = rawBytes.sublist(offset);

    final box = SecretBox(cipherText, nonce: nonce, mac: Mac(macBytes));
    final plain = await _aead.decrypt(
      box,
      secretKey: secretKey,
      aad: utf8.encode('$roomKey|file'),
    );
    return Uint8List.fromList(plain);
  }
}