import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:bcrypt/bcrypt.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:path/path.dart' as p;

import '../Components/folder_record.dart';
import '../Database/database_helper.dart';
import 'vault_crypto.dart';
import 'bookmarks.dart';
import 'diagnostics.dart';

abstract class KeyStore {
  Future<void> write(String id, String value);
  Future<String?> read(String id);
  Future<void> delete(String id);
}

class DesktopKeyStore implements KeyStore {
  const DesktopKeyStore();
  static const _storage = FlutterSecureStorage(
    mOptions: MacOsOptions(useDataProtectionKeyChain: false),
  );

  @override
  Future<void> write(String id, String value) =>
      _storage.write(key: id, value: value);
  @override
  Future<String?> read(String id) => _storage.read(key: id);
  @override
  Future<void> delete(String id) => _storage.delete(key: id);
}

class FolderKeyUnavailable extends StateError {
  FolderKeyUnavailable() : super('The device key is unavailable.');
}

class FolderAccess {
  final FolderRecord record;
  final Uint8List? key;

  const FolderAccess._(this.record, this.key);
}

class Folders {
  Folders({
    DatabaseHelper? database,
    KeyStore? keys,
    this.bookmarks = const Bookmarks(),
  }) : database = database ?? DatabaseHelper.instance,
       keys = keys ?? const DesktopKeyStore();

  final DatabaseHelper database;
  final KeyStore keys;
  final Bookmarks bookmarks;

  static String _pathIdentity(String path) {
    final value = p.normalize(p.absolute(path));
    return Platform.isWindows ? value.toLowerCase() : value;
  }

  Future<String> resolve(FolderRecord folder) async {
    if (!Platform.isMacOS || folder.bookmark.isEmpty) return folder.folderPath;
    return bookmarks.resolve(folder.bookmark);
  }

  Future<FolderRecord?> findImport(String path) async {
    final canonical = _pathIdentity(
      await Directory(path).resolveSymbolicLinks(),
    );
    for (final folder in await database.folders(includeHidden: true)) {
      if (_pathIdentity(folder.folderPath) == canonical) return folder;
      try {
        final resolved = await resolve(folder);
        if (_pathIdentity(resolved) == canonical ||
            _pathIdentity(await Directory(resolved).resolveSymbolicLinks()) ==
                canonical) {
          return folder;
        }
      } on Exception {
        // Keep unavailable records visible and eligible for path-based matching.
      }
    }
    return null;
  }

  Future<FolderRecord> import(
    String path,
    String password, {
    String? selectedBookmark,
  }) async {
    final existing = await findImport(path);
    if (existing != null) return existing;
    final canonical = await Directory(path).resolveSymbolicLinks();
    final bookmark = Platform.isMacOS
        ? selectedBookmark ?? await bookmarks.create(canonical)
        : '';
    final envelope = await _protect(VaultCrypto.randomBytes(32), password);
    try {
      return await database.add(canonical, bookmark, envelope);
    } catch (_) {
      // Keep the credential if the database cannot establish the outcome.
      final concurrent = await findImport(path);
      if (concurrent == null) rethrow;
      if (concurrent.keyEnvelope != envelope) await _discardOsKey(envelope);
      return concurrent;
    }
  }

  Future<FolderRecord> refreshImport(
    FolderRecord known,
    String selectedPath, {
    FolderAccess? restoreAccess,
    String? selectedBookmark,
  }) async {
    final restore = restoreAccess != null;
    if (known.hidden &&
        (!restore ||
            restoreAccess.record.id != known.id ||
            restoreAccess.record.revision != known.revision)) {
      throw FolderChanged();
    }
    final resolved = await findImport(selectedPath);
    if (resolved?.id != known.id || resolved?.revision != known.revision) {
      throw FolderChanged();
    }
    final canonical = await Directory(selectedPath).resolveSymbolicLinks();
    final bookmark = Platform.isMacOS
        ? selectedBookmark ?? await bookmarks.create(canonical)
        : null;
    if (!restore && bookmark == null && canonical == known.folderPath) {
      return known;
    }
    return database.update(
      known,
      path: canonical,
      bookmark: bookmark,
      hidden: restore ? false : null,
    );
  }

  Future<T> withDirectory<T>(
    FolderRecord folder,
    Future<T> Function(String) action,
  ) async {
    if (!Platform.isMacOS || folder.bookmark.isEmpty) {
      return action(folder.folderPath);
    }
    return bookmarks.access(folder.bookmark, action);
  }

  Future<FolderAccess?> authorize(
    int id,
    Future<String?> Function() prompt, {
    bool allowHidden = false,
  }) async {
    final record = await database.folder(id);
    if (record == null || (record.hidden && !allowHidden)) return null;
    final password = record.requiresPassword ? await prompt() : '';
    if (password == null) return null;
    Uint8List? key;
    if (record.keyEnvelope.isEmpty) {
      // Existing bcrypt verifiers apply only to legacy records.
      if (record.passwordHash.isNotEmpty) {
        final hash = record.passwordHash;
        final valid = await Isolate.run(() {
          try {
            return BCrypt.checkpw(password, hash);
          } catch (_) {
            return false;
          }
        });
        if (!valid) return null;
      }
    } else if (record.keyEnvelope.startsWith('os:')) {
      try {
        final stored = await keys.read(record.keyEnvelope);
        if (stored == null) throw FolderKeyUnavailable();
        key = base64Url.decode(stored);
        if (key.length != 32) throw FolderKeyUnavailable();
      } on Exception {
        throw FolderKeyUnavailable();
      }
    } else {
      try {
        key = await VaultCrypto.unwrap(record.keyEnvelope, password);
      } on Exception {
        return null;
      }
    }
    final latest = await database.folder(id);
    if (latest?.revision != record.revision) return null;
    return FolderAccess._(record, key);
  }

  /// Hides the record while retaining all media and key material for recovery.
  Future<FolderRecord> setHidden(FolderAccess access, bool hidden) =>
      database.update(access.record, hidden: hidden);

  Future<FolderAccess> changePassword(
    FolderAccess access,
    String password,
  ) async {
    final key = access.key ?? VaultCrypto.randomBytes(32);
    return _replaceEnvelope(access, key, password);
  }

  Future<FolderAccess?> enableVault(
    FolderAccess access,
    Future<String?> Function() prompt,
  ) async {
    if (access.key != null) return access;
    final password = access.record.requiresPassword ? await prompt() : '';
    if (password == null) return null;
    final hash = access.record.passwordHash;
    if (hash.isNotEmpty &&
        !await Isolate.run(() => BCrypt.checkpw(password, hash))) {
      return null;
    }
    return _replaceEnvelope(access, VaultCrypto.randomBytes(32), password);
  }

  Future<FolderAccess> _replaceEnvelope(
    FolderAccess access,
    Uint8List key,
    String password,
  ) async {
    final envelope = await _protect(key, password);
    FolderRecord updated;
    try {
      updated = await database.update(access.record, envelope: envelope);
    } on FolderChanged {
      await _discardOsKey(envelope);
      rethrow;
    }
    await _discardOsKey(access.record.keyEnvelope);

    return FolderAccess._(updated, key);
  }

  Future<String> _protect(Uint8List key, String password) async {
    if (password.isNotEmpty) return VaultCrypto.wrap(key, password);
    final id = 'os:${base64Url.encode(VaultCrypto.randomBytes(24))}';
    final encoded = base64Url.encode(key);
    try {
      await keys.write(id, encoded);
      if (await keys.read(id) != encoded) {
        throw StateError('Could not persist the device key.');
      }
    } catch (_) {
      await _discardOsKey(id);
      rethrow;
    }
    return id;
  }

  Future<void> _discardOsKey(String envelope) async {
    if (!envelope.startsWith('os:')) return;
    try {
      await keys.delete(envelope);
    } catch (_) {
      recordDiagnostic(DiagnosticEvent.deviceKeyCleanupFailed);
    }
  }
}
