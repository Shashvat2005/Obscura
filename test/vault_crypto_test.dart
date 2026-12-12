import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:obscura/services/vault_crypto.dart';

void main() {
  final key = Uint8List.fromList(List.generate(32, (i) => i));
  final image = img.Image(width: 10, height: 10, numChannels: 4)
    ..setPixelRgba(1, 1, 10, 20, 30, 50);
  final animation = img.Image(width: 4, height: 4)..addFrame();

  for (final fixture in <String, Uint8List>{
    'empty file': Uint8List(0),
    'binary file': Uint8List.fromList(List.generate(2048, (i) => i % 256)),
    'transparent PNG': img.encodePng(image),
    'JPEG': img.encodeJpg(image),
    'BMP': img.encodeBmp(image),
    'animated GIF': img.encodeGif(animation),
    'multi-megabyte file': Uint8List(2 * 1024 * 1024),
  }.entries) {
    test('vault round-trips ${fixture.key} exactly', () {
      final sealed = VaultCrypto.encrypt(fixture.value, key);
      expect(VaultCrypto.hasMagic(sealed), isTrue);
      expect(VaultCrypto.decrypt(sealed, key), fixture.value);
    });
  }

  test('identical media produces independent salts and nonces', () {
    final clear = Uint8List(16);
    final first = VaultCrypto.encrypt(clear, key);
    final second = VaultCrypto.encrypt(clear, key);
    expect(first.sublist(10, 42), isNot(second.sublist(10, 42)));
    expect(
      first.sublist(42, VaultCrypto.headerSize),
      isNot(second.sublist(42, VaultCrypto.headerSize)),
    );
    expect(first, isNot(second));
  });

  test(
    'invalid headers, wrong keys and tampering fail before returning bytes',
    () {
      final sealed = VaultCrypto.encrypt(Uint8List(128), key);
      expect(() => VaultCrypto.decrypt(sealed, Uint8List(32)), throwsException);
      for (final offset in [
        0,
        8,
        9,
        10,
        42,
        VaultCrypto.headerSize,
        sealed.length - 1,
      ]) {
        final invalid = Uint8List.fromList(sealed);
        invalid[offset] ^= 0x80;
        expect(
          () => VaultCrypto.decrypt(invalid, key),
          throwsException,
          reason: 'Offset $offset',
        );
      }
      expect(
        () => VaultCrypto.decrypt(
          Uint8List.sublistView(sealed, 0, sealed.length - 1),
          key,
        ),
        throwsException,
      );
    },
  );

  test(
    'password envelopes reject incorrect credentials and use fresh salts',
    () async {
      final one = await VaultCrypto.wrap(key, 'fixture password');
      final two = await VaultCrypto.wrap(key, 'fixture password');
      expect(one, isNot(two));
      expect(await VaultCrypto.unwrap(one, 'fixture password'), key);
      await expectLater(
        VaultCrypto.unwrap(one, 'incorrect password'),
        throwsException,
      );
      await expectLater(
        VaultCrypto.unwrap('pw1:invalid', 'fixture password'),
        throwsFormatException,
      );
    },
  );

  test('Argon2id matches the RFC 9106 section 5.3 test vector', () {
    final output = VaultCrypto.derivePasswordKey(
      String.fromCharCodes(List.filled(32, 1)),
      Uint8List.fromList(List.filled(16, 2)),
      memory: 32,
      iterations: 3,
      lanes: 4,
      secret: Uint8List.fromList(List.filled(8, 3)),
      additional: Uint8List.fromList(List.filled(12, 4)),
    );
    expect(
      output.map((n) => n.toRadixString(16).padLeft(2, '0')).join(),
      '0d640df58d78766c08c037a34a8b53c9d01ef0452d75b65eb52520e96b01e659',
    );
  });
  test('wrapping rejects an empty password or invalid key length', () async {
    await expectLater(VaultCrypto.wrap(key, ''), throwsArgumentError);
    await expectLater(
      VaultCrypto.wrap(Uint8List(1), 'fixture'),
      throwsArgumentError,
    );
  });
}
