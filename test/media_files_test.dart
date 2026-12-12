import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:obscura/services/media_files.dart';
import 'package:obscura/services/vault_crypto.dart';
import 'package:path/path.dart' as p;

import 'support/fixture.dart';

void main() {
  late Fixture fixture;
  late Directory root;
  late File source;
  late Uint8List original;
  final key = VaultCrypto.randomBytes(32);
  const media = MediaFiles();

  setUp(() async {
    fixture = await Fixture.create();
    root = await fixture.directory('Photos with spaces');
    final png = img.Image(width: 8, height: 6, numChannels: 4)
      ..setPixelRgba(1, 1, 20, 30, 40, 64);
    original = img.encodePng(png);
    source = await File(p.join(root.path, 'été.png')).writeAsBytes(original);
  });
  tearDown(() async => fixture.dispose());

  test(
    'bulk operation primitives preserve bytes and previews do not write',
    () async {
      await media.transform(root.path, source, key, '', encrypt: true);
      final sealed = await source.readAsBytes();
      expect(sealed, isNot(original));
      var scan = await media.scan(root.path, legacy: false);
      expect(scan.originals, isEmpty);
      expect(scan.encrypted.map((f) => f.path), [source.path]);
      expect(await media.preview(root.path, source, key, ''), original);
      expect(await source.readAsBytes(), sealed);
      expect(await root.list().length, 1);
      await media.transform(root.path, source, key, '', encrypt: false);
      expect(await source.readAsBytes(), original);
      scan = await media.scan(root.path, legacy: false);
      expect(scan.encrypted, isEmpty);
      expect(scan.originals.map((f) => f.path), [source.path]);
    },
  );

  test('bad tag or wrong key leaves encrypted source unchanged', () async {
    await media.transform(root.path, source, key, '', encrypt: true);
    final sealed = await source.readAsBytes();
    await expectLater(
      media.transform(
        root.path,
        source,
        VaultCrypto.randomBytes(32),
        '',
        encrypt: false,
      ),
      throwsException,
    );
    expect(await source.readAsBytes(), sealed);
    sealed[sealed.length - 1] ^= 1;
    await source.writeAsBytes(sealed);
    await expectLater(
      media.transform(root.path, source, key, '', encrypt: false),
      throwsException,
    );
    expect(await source.readAsBytes(), sealed);
  });

  test(
    'staging failure or cancellation preserves input and cleans temporary output',
    () async {
      final faulty = MediaFiles(
        beforeCommit: (_, _) async {
          throw const FileSystemException('Injected disk failure');
        },
      );
      await expectLater(
        faulty.transform(root.path, source, key, '', encrypt: true),
        throwsA(isA<FileSystemException>()),
      );
      expect(await source.readAsBytes(), original);
      expect(await root.list().length, 1);
      var cancelled = false;
      final cancellable = MediaFiles(
        beforeCommit: (_, _) async => cancelled = true,
      );
      await cancellable.transform(
        root.path,
        source,
        key,
        '',
        encrypt: true,
        cancelled: () => cancelled,
      );
      expect(await source.readAsBytes(), original);
      expect(await root.list().length, 1);
    },
  );

  test(
    'a competing transform and external file edits do not replace the input',
    () async {
      final staged = Completer<void>();
      final complete = Completer<void>();
      final slow = MediaFiles(
        beforeCommit: (_, _) async {
          staged.complete();
          await complete.future;
        },
      );
      final first = slow.transform(root.path, source, key, '', encrypt: true);
      await staged.future;
      await expectLater(
        media.transform(root.path, source, key, '', encrypt: true),
        throwsStateError,
      );
      final seen = expectLater(first, throwsA(isA<FileSystemException>()));
      await source.writeAsBytes([4, 5, 6]);
      complete.complete();
      await seen;
      expect(await source.readAsBytes(), [4, 5, 6]);
    },
  );

  test(
    'conversion preserves same-stem PNG, JPEG, existing copies and corrupt files',
    () async {
      final jpg = File(p.join(root.path, 'été.jpg'));
      final jpeg = img.encodeJpg(img.Image(width: 5, height: 6));
      await jpg.writeAsBytes(jpeg);
      final corrupt = await File(
        p.join(root.path, 'bad.jpg'),
      ).writeAsBytes([1, 2]);
      final result = await media.convertCopies(root.path);
      expect(result.created, 1);
      expect(result.skipped, 1);
      expect(result.failed, 0);
      expect(await source.readAsBytes(), original);
      expect(await jpg.readAsBytes(), jpeg);
      expect(await corrupt.readAsBytes(), [1, 2]);
      final output = File(p.join(root.path, 'été.jpg.copy.png'));
      expect(img.decodePng(await output.readAsBytes())?.height, 6);
      expect((await media.convertCopies(root.path)).created, 0);
    },
  );

  test(
    'refuses sources outside the folder and ignores links during scans',
    () async {
      final sibling = await fixture.directory('Sibling');
      final unrelated = await File(
        p.join(sibling.path, 'other.png'),
      ).writeAsBytes(original);
      await expectLater(
        media.transform(root.path, unrelated, key, '', encrypt: true),
        throwsA(isA<FileSystemException>()),
      );
      if (!Platform.isWindows) {
        final link = await Link(
          p.join(root.path, 'link.png'),
        ).create(unrelated.path);
        await expectLater(
          media.transform(root.path, File(link.path), key, '', encrypt: true),
          throwsA(isA<FileSystemException>()),
        );
        final scan = await media.scan(root.path, legacy: true);
        expect(scan.originals.map((e) => e.path), [source.path]);
      }
      expect(await unrelated.readAsBytes(), original);
    },
  );

  test(
    'legacy migration is recoverable and repeatable with pinned v1 media',
    () async {
      final old = await File(
        'test/fixtures/legacy.png',
      ).copy(p.join(root.path, 'legacy.png'));
      final oldBytes = await old.readAsBytes();
      final legacyView = await media.preview(
        root.path,
        old,
        null,
        'fixture-key',
      );
      final pixel = img.decodePng(legacyView)!.getPixel(2, 1);
      expect([pixel.r, pixel.g, pixel.b], [38, 29, 39]);
      await media.transform(
        root.path,
        old,
        key,
        'fixture-key',
        encrypt: true,
        migrate: true,
      );
      final migrated = File(p.join(root.path, 'legacy.migrated.png'));
      expect(await media.preview(root.path, migrated, key, ''), legacyView);
      final first = await migrated.readAsBytes();
      await media.transform(
        root.path,
        old,
        key,
        'fixture-key',
        encrypt: true,
        migrate: true,
      );
      expect(await migrated.readAsBytes(), first);
      expect(await old.readAsBytes(), oldBytes);
    },
  );

  test(
    'marker-looking PNG cannot authenticate as new encrypted media',
    () async {
      final marked = img.Image(width: 4, height: 4)
        ..setPixelRgb(0, 0, 123, 45, 67);
      await source.writeAsBytes(img.encodePng(marked));
      expect(
        (await media.scan(root.path, legacy: false)).originals.single.path,
        source.path,
      );
      await expectLater(
        media.preview(root.path, source, key, ''),
        throwsFormatException,
      );
    },
  );
  test(
    'exclusive publication preserves a destination created while conversion is staging',
    () async {
      final jpg = File(p.join(root.path, 'source.jpg'));
      await jpg.writeAsBytes(img.encodeJpg(img.Image(width: 4, height: 4)));
      final collision = MediaFiles(
        beforeCommit: (_, target) async {
          await target.writeAsBytes([7, 8, 9]);
        },
      );
      final result = await collision.convertCopies(root.path);
      expect(result.failed, 1);
      expect(result.created, 0);
      expect(
        await File(p.join(root.path, 'source.jpg.copy.png')).readAsBytes(),
        [7, 8, 9],
      );
      expect(await jpg.exists(), isTrue);
    },
  );

  test(
    'legacy decryption exports a PNG copy and leaves its only source intact',
    () async {
      final old = await File(
        'test/fixtures/legacy.png',
      ).copy(p.join(root.path, 'old.jpg'));
      final sealed = await old.readAsBytes();
      final expected = await media.preview(root.path, old, null, 'fixture-key');
      await media.transform(
        root.path,
        old,
        null,
        'fixture-key',
        encrypt: false,
      );
      expect(await old.readAsBytes(), sealed);
      expect(
        await File(p.join(root.path, 'old.jpg.decrypted.png')).readAsBytes(),
        expected,
      );
    },
  );

  test(
    'scan ignores unsupported files and thumbnails respect the size bound',
    () async {
      await File(p.join(root.path, 'notes.txt')).writeAsString('fixture');
      final photo = await File(
        p.join(root.path, 'large.png'),
      ).writeAsBytes(img.encodePng(img.Image(width: 640, height: 480)));
      final scan = await media.scan(root.path, legacy: false);
      expect(scan.originals.length, 2);
      final thumb = img.decodePng(await media.thumbnail(root.path, photo))!;
      expect((thumb.width, thumb.height), (320, 240));
      await expectLater(
        media.preview(root.path, source, null, ''),
        throwsFormatException,
      );
    },
  );
  test(
    'batch rescan and transform fail safely after a folder becomes unavailable',
    () async {
      await root.delete(recursive: true);
      await expectLater(
        media.scan(root.path, legacy: false),
        throwsA(isA<FileSystemException>()),
      );
      await expectLater(
        media.transform(root.path, source, key, '', encrypt: true),
        throwsA(isA<FileSystemException>()),
      );
    },
  );

  test('retrying encrypt on ciphertext refuses a second layer', () async {
    await media.transform(root.path, source, key, '', encrypt: true);
    final sealed = await source.readAsBytes();
    await expectLater(
      media.transform(root.path, source, key, '', encrypt: true),
      throwsFormatException,
    );
    expect(await source.readAsBytes(), sealed);
  });
  test(
    'partial writes and mismatched staged bytes leave the source unchanged',
    () async {
      final faulty = MediaFiles(
        stageWriter: (staged, bytes) async {
          await staged.writeAsBytes(bytes.sublist(0, 4));
          throw const FileSystemException('Injected short disk write.');
        },
      );
      final mismatched = MediaFiles(
        stageWriter: (staged, bytes) async {
          await staged.writeAsBytes(bytes.sublist(0, 4));
        },
      );
      for (final writer in [faulty, mismatched]) {
        await expectLater(
          writer.transform(root.path, source, key, '', encrypt: true),
          throwsA(isA<FileSystemException>()),
        );
        expect(await source.readAsBytes(), original);
        expect(await root.list().length, 1);
      }
    },
  );
  test(
    'malformed thumbnails and missing vault credentials fail before preview',
    () async {
      final corrupt = await File(
        p.join(root.path, 'invalid.png'),
      ).writeAsBytes(Uint8List(16));
      await expectLater(
        media.thumbnail(root.path, corrupt),
        throwsFormatException,
      );
      await media.transform(root.path, source, key, '', encrypt: true);
      await expectLater(
        media.preview(root.path, source, null, ''),
        throwsStateError,
      );
      final truncated = await File(
        p.join(root.path, 'legacy-broken.png'),
      ).writeAsBytes([0x89, 0x50, 0x4e, 0x47, 0, 0, 0, 0]);
      final scan = await media.scan(root.path, legacy: true);
      expect(scan.originals.map((f) => f.path), contains(truncated.path));
    },
  );
  test(
    'a vanished staging directory never removes or replaces the source',
    () async {
      final interrupted = MediaFiles(
        beforeCommit: (staged, _) async {
          await staged.parent.delete(recursive: true);
        },
      );
      await expectLater(
        interrupted.transform(root.path, source, key, '', encrypt: true),
        throwsA(isA<FileSystemException>()),
      );
      expect(await source.readAsBytes(), original);
      expect(await root.list().length, 1);
    },
  );

  test(
    'an oversized conversion source is skipped and can be cancelled',
    () async {
      final large = File(p.join(root.path, 'oversized.jpg'));
      final handle = await large.open(mode: FileMode.write);
      try {
        await handle.truncate(VaultCrypto.maxClearBytes + 1);
      } finally {
        await handle.close();
      }
      expect((await media.convertCopies(root.path)).created, 0);
      expect(
        (await media.convertCopies(root.path, cancelled: () => true)).cancelled,
        isTrue,
      );
      expect(await large.length(), VaultCrypto.maxClearBytes + 1);
      expect(
        await File(p.join(root.path, 'oversized.jpg.copy.png')).exists(),
        isFalse,
      );
    },
  );
  test(
    'conversion reports failed files and continues to the next source',
    () async {
      for (final name in ['first.jpg', 'second.jpg']) {
        await File(
          p.join(root.path, name),
        ).writeAsBytes(img.encodeJpg(img.Image(width: 8, height: 6)));
      }
      final failing = MediaFiles(
        beforeCommit: (_, target) async {
          if (p.basename(target.path).startsWith('first')) {
            throw const FileSystemException('Synthetic failure.');
          }
        },
      );
      final result = await failing.convertCopies(root.path);
      expect((result.created, result.failed), (1, 1));
      expect(await File(p.join(root.path, 'first.jpg')).exists(), isTrue);
      expect(
        await File(p.join(root.path, 'second.jpg.copy.png')).exists(),
        isTrue,
      );
    },
  );

  test(
    'conversion skips vault containers and legacy scrambled PNGs regardless of suffix',
    () async {
      final file = await File(
        p.join(root.path, 'protected.jpg'),
      ).writeAsBytes(original);
      await media.transform(root.path, file, key, '', encrypt: true);
      await File(
        'test/fixtures/legacy.png',
      ).copy(p.join(root.path, 'legacy.jpg'));
      final result = await media.convertCopies(root.path, legacy: true);
      expect(result.created, 0);
      expect(result.skipped, 2);
    },
  );
  test(
    'legacy scrambled PNG renders when its filename still ends in HEIC',
    () async {
      final legacy = await File(
        'test/fixtures/legacy.png',
      ).copy(p.join(root.path, 'legacy.HEIC'));
      final rendered = await media.imageForDisplay(
        root.path,
        legacy,
        encrypted: true,
        legacyKey: 'fixture-key',
      );
      final image = img.decodePng(rendered)!;
      final pixel = image.getPixel(2, 1);
      expect([pixel.r, pixel.g, pixel.b], [38, 29, 39]);
    },
  );
}
