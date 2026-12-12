import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

import '../Encryption/legacy_media.dart';
import 'vault_crypto.dart';
import 'file_commit.dart';
import 'mac_image_codec.dart';
import 'diagnostics.dart';

enum MediaKind { original, legacy, vault }

class MediaScan {
  final List<File> originals;
  final List<File> encrypted;

  const MediaScan(this.originals, this.encrypted);
}

class PngConversion {
  const PngConversion({
    this.created = 0,
    this.existing = 0,
    this.skipped = 0,
    this.failed = 0,
    this.cancelled = false,
  });
  final int created;
  final int existing;
  final int skipped;
  final int failed;
  final bool cancelled;
}

class MediaFiles {
  static const _extensions = {
    '.jpg',
    '.jpeg',
    '.png',
    '.gif',
    '.webp',
    '.bmp',
    '.heic',
    '.heif',
  };
  static const _macCodec = MacImageCodec();
  static final _activePaths = <String>{};
  final Future<void> Function(File staged, File target)? beforeCommit;

  final Future<void> Function(File, Uint8List)? stageWriter;

  const MediaFiles({this.beforeCommit, this.stageWriter});

  Future<MediaScan> scan(String root, {required bool legacy}) =>
      Isolate.run(() => _scan(root, legacy));

  static Future<MediaScan> _scan(String root, bool legacy) async {
    final originals = <File>[];
    final encrypted = <File>[];
    await for (final item in Directory(root).list(followLinks: false)) {
      if (item is! File ||
          !_extensions.contains(p.extension(item.path).toLowerCase())) {
        continue;
      }
      try {
        final kind = await _kind(item, legacy);
        (kind == MediaKind.original ? originals : encrypted).add(item);
      } on FileSystemException {
        // A missing or unreadable item can be skipped while the scan continues.
      }
    }
    originals.sort((a, b) => a.path.compareTo(b.path));
    encrypted.sort((a, b) => a.path.compareTo(b.path));
    return MediaScan(originals, encrypted);
  }

  static Future<MediaKind> _kind(File file, bool legacy) async {
    final reader = await file.open();
    try {
      if (VaultCrypto.hasMagic(await reader.read(VaultCrypto.magic.length))) {
        return MediaKind.vault;
      }
      if (!legacy || await reader.length() > VaultCrypto.maxClearBytes) {
        return MediaKind.original;
      }
    } finally {
      await reader.close();
    }
    try {
      return JumblePixels().isJumbled(await VaultCrypto.readBounded(file))
          ? MediaKind.legacy
          : MediaKind.original;
    } on RangeError {
      return MediaKind.original;
    } on Exception {
      return MediaKind.original;
    }
  }

  static Future<File> _inFolder(String root, File file) async {
    final canonicalRoot = await Directory(root).resolveSymbolicLinks();
    final absolute = p.normalize(file.absolute.path);
    final canonicalParent = await Directory(
      p.dirname(absolute),
    ).resolveSymbolicLinks();
    if (!p.equals(canonicalParent, canonicalRoot) ||
        await FileSystemEntity.type(absolute, followLinks: false) !=
            FileSystemEntityType.file) {
      throw const FileSystemException(
        'The item is outside the selected folder or is unavailable.',
      );
    }
    final canonicalFile = await File(absolute).resolveSymbolicLinks();
    if (!p.equals(p.dirname(canonicalFile), canonicalRoot)) {
      throw const FileSystemException(
        'The item resolves outside the selected folder.',
      );
    }
    return File(canonicalFile);
  }

  Future<Uint8List> readOriginal(String root, File file) async {
    final source = await _inFolder(root, file);
    return VaultCrypto.readBounded(source, limit: VaultCrypto.maxClearBytes);
  }

  Future<Uint8List> thumbnail(String root, File file) async {
    final source = await _inFolder(root, file);
    if (_macCodec.supports(source.path)) {
      final bytes = await VaultCrypto.readBounded(source);
      if (_macCodec.canDecode(bytes)) return _macPreview(bytes, maxSide: 320);
    }
    return Isolate.run(() async {
      final bytes = await VaultCrypto.readBounded(
        source,
        limit: VaultCrypto.maxClearBytes,
      );
      final decoder = img.findDecoderForData(bytes);
      final info = decoder?.startDecode(bytes);
      if (info == null || info.width * info.height > JumblePixels.maxPixels) {
        throw const FormatException('Thumbnail unavailable.');
      }
      final image = decoder!.decodeFrame(0);
      if (image == null) throw const FormatException('Thumbnail unavailable.');
      final scaled = image.width > 320 || image.height > 320
          ? img.copyResize(
              image,
              width: image.width >= image.height ? 320 : null,
              height: image.height > image.width ? 320 : null,
            )
          : image;
      return img.encodePng(scaled);
    });
  }

  Future<Uint8List> preview(
    String root,
    File file,
    Uint8List? key,
    String legacyKey,
  ) async {
    final source = await _inFolder(root, file);
    return Isolate.run(() => _preview(source, key, legacyKey));
  }

  /// The encrypted bytes and full original format stay unchanged on disk.
  Future<Uint8List> imageForDisplay(
    String root,
    File file, {
    required bool encrypted,
    Uint8List? key,
    String legacyKey = '',
  }) async {
    final bytes = encrypted
        ? await preview(root, file, key, legacyKey)
        : await readOriginal(root, file);
    return _macCodec.canDecode(bytes)
        ? _macPreview(bytes, maxSide: 3200)
        : bytes;
  }

  static Future<Uint8List> _macPreview(
    Uint8List bytes, {
    required int maxSide,
  }) async =>
      await _macCodec.png(bytes, maxSide: maxSide) ??
      (throw const FormatException('This HEIF image could not be rendered.'));

  static Future<Uint8List> _preview(
    File source,
    Uint8List? key,
    String legacyKey,
  ) async {
    final bytes = await VaultCrypto.readBounded(source);
    if (VaultCrypto.hasMagic(bytes)) {
      if (key == null) {
        throw StateError('The encrypted file needs a folder key.');
      }
      return VaultCrypto.decrypt(bytes, key);
    }
    if (legacyKey.isEmpty) {
      throw const FormatException('The file is not recognized as encrypted.');
    }
    return JumblePixels().unjumbleImageToBytes(bytes, legacyKey);
  }

  Future<void> transform(
    String root,
    File file,
    Uint8List? key,
    String legacyKey, {
    required bool encrypt,
    bool migrate = false,
    bool Function()? cancelled,
  }) async {
    final source = await _inFolder(root, file);
    if (!_activePaths.add(source.path)) {
      throw StateError('The file is already being processed.');
    }
    try {
      final sourceStat = await source.stat();
      final output = await Isolate.run(
        () => _transform(source, key, legacyKey, encrypt, migrate),
      );
      if (cancelled?.call() ?? false) return;
      if (migrate) {
        final name = p.basenameWithoutExtension(source.path);
        final target = File(
          p.join(
            p.dirname(source.path),
            '$name.migrated${p.extension(source.path)}',
          ),
        );
        if (await FileSystemEntity.type(target.path, followLinks: false) ==
            FileSystemEntityType.file) {
          final prior = await VaultCrypto.readBounded(target);
          if (key != null &&
              _bytesEqual(
                VaultCrypto.decrypt(prior, key),
                VaultCrypto.decrypt(output, key),
              )) {
            return;
          }
        }
        await _stage(target, output, exclusive: true, cancelled: cancelled);
      } else {
        if (!encrypt &&
            await _kind(source, legacyKey.isNotEmpty) == MediaKind.legacy) {
          final target = File(
            p.join(
              p.dirname(source.path),
              '${p.basename(source.path)}.decrypted.png',
            ),
          );
          await _stage(target, output, exclusive: true, cancelled: cancelled);
        } else {
          await _stage(
            source,
            output,
            expected: sourceStat,
            cancelled: cancelled,
          );
        }
      }
    } finally {
      _activePaths.remove(source.path);
    }
  }

  static Future<Uint8List> _transform(
    File source,
    Uint8List? key,
    String legacyKey,
    bool encrypt,
    bool migrate,
  ) async {
    if (migrate &&
        await _kind(source, legacyKey.isNotEmpty) != MediaKind.legacy) {
      throw const FormatException('Select a legacy image to migrate.');
    }
    if (!encrypt || migrate) {
      final clear = await _preview(source, key, legacyKey);
      if (!migrate) return clear;
      return _verifiedSeal(clear, key!);
    }
    if (await _kind(source, legacyKey.isNotEmpty) != MediaKind.original) {
      throw const FormatException('The file is already encrypted.');
    }
    return _verifiedSeal(
      await VaultCrypto.readBounded(source, limit: VaultCrypto.maxClearBytes),
      key!,
    );
  }

  static Uint8List _verifiedSeal(Uint8List clear, Uint8List key) {
    final sealed = VaultCrypto.encrypt(clear, key);
    if (!_bytesEqual(VaultCrypto.decrypt(sealed, key), clear)) {
      throw const FileSystemException('Could not verify encryption output.');
    }
    return sealed;
  }

  Future<bool> _stage(
    File target,
    Uint8List bytes, {
    bool exclusive = false,
    FileStat? expected,
    bool Function()? cancelled,
  }) async {
    final staging = await Directory(
      p.dirname(target.path),
    ).createTemp('.obscura-stage-');
    try {
      final temp = File(p.join(staging.path, 'output'));
      if (stageWriter == null) {
        await temp.writeAsBytes(bytes, flush: true);
      } else {
        await stageWriter!(temp, bytes);
      }
      await beforeCommit?.call(temp, target);
      if (!_bytesEqual(
        bytes,
        await VaultCrypto.readBounded(temp, limit: bytes.length),
      )) {
        throw const FileSystemException('Could not verify staged output.');
      }
      if (cancelled?.call() ?? false) return false;
      if (!exclusive) {
        final actual = await target.stat();
        if (await FileSystemEntity.type(target.path, followLinks: false) !=
                FileSystemEntityType.file ||
            expected == null ||
            actual.modified != expected.modified ||
            actual.changed != expected.changed ||
            actual.size != expected.size) {
          throw const FileSystemException(
            'The source changed before the replacement.',
          );
        }
      }
      // Keep both paths on the same volume. A failed rename never falls back
      // to truncating or removing the source.
      await commitStagedFile(temp, target, exclusive: exclusive);
      return true;
    } finally {
      try {
        await staging.delete(recursive: true);
      } on FileSystemException {
        recordDiagnostic(DiagnosticEvent.stagingCleanupFailed);
      }
    }
  }

  static bool _bytesEqual(List<int> a, List<int> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i] != b[i]) return false;
    }
    return true;
  }

  Future<PngConversion> convertCopies(
    String root, {
    bool Function()? cancelled,
    bool legacy = false,
  }) async {
    final sources = await Directory(root)
        .list(followLinks: false)
        .where(
          (entry) =>
              entry is File &&
              _extensions.contains(p.extension(entry.path).toLowerCase()) &&
              p.extension(entry.path).toLowerCase() != '.png',
        )
        .cast<File>()
        .toList();
    var created = 0;
    var existing = 0;
    var skipped = 0;
    var failed = 0;
    for (final file in sources) {
      if (cancelled?.call() ?? false) break;
      try {
        final source = await _inFolder(root, file);
        if (await _kind(source, legacy) != MediaKind.original) {
          skipped++;
          continue;
        }
        final stem = p.basenameWithoutExtension(source.path);
        final extension = p.extension(source.path).substring(1).toLowerCase();
        final target = File(
          p.join(p.dirname(source.path), '$stem.$extension.copy.png'),
        );
        if (await FileSystemEntity.type(target.path, followLinks: false) !=
            FileSystemEntityType.notFound) {
          existing++;
          continue;
        }
        final Uint8List? png;
        if (_macCodec.supports(source.path)) {
          final bytes = await VaultCrypto.readBounded(source);
          png = _macCodec.canDecode(bytes)
              ? await _macCodec.png(bytes)
              : await Isolate.run(() => _pngCopy(source));
        } else {
          png = await Isolate.run(() => _pngCopy(source));
        }
        if (png == null) {
          skipped++;
          continue;
        }
        if (await _stage(target, png, exclusive: true, cancelled: cancelled)) {
          created++;
        }
      } on Exception {
        failed++;
      }
    }
    return PngConversion(
      created: created,
      existing: existing,
      skipped: skipped,
      failed: failed,
      cancelled: cancelled?.call() ?? false,
    );
  }

  static Future<Uint8List?> _pngCopy(File source) async {
    try {
      final bytes = await VaultCrypto.readBounded(
        source,
        limit: VaultCrypto.maxClearBytes,
      );
      final decoder = img.findDecoderForData(bytes);
      final info = decoder?.startDecode(bytes);
      if (info == null ||
          info.numFrames != 1 ||
          info.width * info.height > JumblePixels.maxPixels) {
        return null;
      }
      final image = decoder!.decodeFrame(0);
      if (image == null) return null;
      return img.encodePng(img.bakeOrientation(image));
    } on RangeError {
      return null;
    } on Exception {
      return null;
    }
  }
}
