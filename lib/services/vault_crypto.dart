import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';
import 'dart:typed_data';

import 'package:pointycastle/export.dart';

/// File format v1 uses a fresh AES key derived from a random per-file salt.
class VaultCrypto {
  static const magic = [0x4f, 0x42, 0x53, 0x43, 0x55, 0x52, 0x41, 0];
  static const headerSize = 8 + 1 + 1 + 32 + 12;
  static const maxClearBytes = 64 * 1024 * 1024;
  static const _tagBytes = 16;
  static const _saltSize = 32;
  static const _nonceSize = 12;
  static const _memory = 19456;
  static const _passes = 2;
  static const _lanes = 1;

  static Uint8List randomBytes(int count) {
    final random = Random.secure();
    return Uint8List.fromList(List.generate(count, (_) => random.nextInt(256)));
  }

  static bool hasMagic(List<int> input) =>
      input.length >= magic.length &&
      List.generate(
        magic.length,
        (i) => input[i] == magic[i],
      ).every((it) => it);

  static Future<Uint8List> readBounded(
    File file, {
    int limit = maxClearBytes + headerSize + _tagBytes,
  }) async {
    final reader = await file.open();
    try {
      final size = await reader.length();
      if (size > limit) {
        throw const FormatException('File exceeds the size limit.');
      }
      final bytes = await reader.read(size + 1);
      if (bytes.length != size) {
        throw const FileSystemException('File changed while reading.');
      }
      return bytes;
    } finally {
      await reader.close();
    }
  }

  static Uint8List _fileKey(Uint8List rootKey, Uint8List salt) {
    if (rootKey.length != 32) {
      throw const FormatException('Invalid folder key.');
    }
    final hkdf = HKDFKeyDerivator(SHA256Digest())
      ..init(
        HkdfParameters(rootKey, 32, salt, utf8.encode('Obscura file key v1')),
      );
    final result = Uint8List(32);
    hkdf.deriveKey(null, 0, result, 0);
    return result;
  }

  static Uint8List _gcm(
    bool encrypt,
    Uint8List key,
    Uint8List nonce,
    Uint8List aad,
    Uint8List data,
  ) {
    final cipher = GCMBlockCipher(AESEngine())
      ..init(
        encrypt,
        AEADParameters(KeyParameter(key), _tagBytes * 8, nonce, aad),
      );
    return cipher.process(data);
  }

  static Uint8List encrypt(Uint8List bytes, Uint8List folderKey) {
    if (bytes.length > maxClearBytes) {
      throw const FormatException('File exceeds 64 MiB.');
    }
    final salt = randomBytes(_saltSize);
    final nonce = randomBytes(_nonceSize);
    final header = Uint8List.fromList([...magic, 1, 1, ...salt, ...nonce]);
    final encrypted = _gcm(
      true,
      _fileKey(folderKey, salt),
      nonce,
      header,
      bytes,
    );
    return (BytesBuilder(copy: false)
          ..add(header)
          ..add(encrypted))
        .takeBytes();
  }

  static Uint8List decrypt(Uint8List bytes, Uint8List folderKey) {
    if (bytes.length < headerSize + _tagBytes ||
        !hasMagic(bytes) ||
        bytes[8] != 1 ||
        bytes[9] != 1) {
      throw const FormatException('Unsupported or invalid encrypted file.');
    }
    if (bytes.length > maxClearBytes + headerSize + _tagBytes) {
      throw const FormatException('File exceeds 64 MiB.');
    }
    final salt = Uint8List.sublistView(bytes, 10, 42);
    final nonce = Uint8List.sublistView(bytes, 42, headerSize);
    return _gcm(
      false,
      _fileKey(folderKey, salt),
      nonce,
      Uint8List.sublistView(bytes, 0, headerSize),
      Uint8List.sublistView(bytes, headerSize),
    );
  }

  static Uint8List derivePasswordKey(
    String password,
    Uint8List salt, {
    int memory = _memory,
    int iterations = _passes,
    int lanes = _lanes,
    Uint8List? secret,
    Uint8List? additional,
  }) {
    final argon = Argon2BytesGenerator()
      ..init(
        Argon2Parameters(
          Argon2Parameters.ARGON2_id,
          salt,
          desiredKeyLength: 32,
          memory: memory,
          iterations: iterations,
          lanes: lanes,
          secret: secret,
          additional: additional,
        ),
      );
    final bytes = utf8.encode(password);
    try {
      return argon.process(bytes);
    } finally {
      bytes.fillRange(0, bytes.length, 0);
    }
  }

  static Future<String> wrap(Uint8List folderKey, String password) =>
      Isolate.run(() {
        if (folderKey.length != 32 || password.isEmpty) {
          throw ArgumentError('Invalid key or password.');
        }
        final salt = randomBytes(_saltSize);
        final nonce = randomBytes(_nonceSize);
        final header = Uint8List.fromList([1, 1, ...salt, ...nonce]);
        final wrapped = _gcm(
          true,
          derivePasswordKey(password, salt),
          nonce,
          header,
          folderKey,
        );
        return 'pw1:${base64Url.encode([...header, ...wrapped])}';
      });

  static Future<Uint8List> unwrap(String stored, String password) =>
      Isolate.run(() {
        const size = 2 + _saltSize + _nonceSize;
        if (!stored.startsWith('pw1:') || stored.length > 140) {
          throw const FormatException('Invalid key envelope.');
        }
        final bytes = base64Url.decode(stored.substring(4));
        if (bytes.length != size + 32 + _tagBytes ||
            bytes[0] != 1 ||
            bytes[1] != 1) {
          throw const FormatException('Unsupported key envelope profile.');
        }
        final salt = Uint8List.sublistView(bytes, 2, 34);
        final nonce = Uint8List.sublistView(bytes, 34, size);
        return _gcm(
          false,
          derivePasswordKey(password, salt),
          nonce,
          Uint8List.sublistView(bytes, 0, size),
          Uint8List.sublistView(bytes, size),
        );
      });
}
