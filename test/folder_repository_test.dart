import 'dart:io';

import 'package:bcrypt/bcrypt.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscura/Database/database_helper.dart';
import 'package:obscura/services/vault_crypto.dart';
import 'package:obscura/services/folders.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'support/fixture.dart';

class FailingKeyStore extends MemoryKeys {
  bool readBackCorrupt = true;
  bool refuseDelete = false;

  @override
  Future<String?> read(String id) async =>
      readBackCorrupt ? 'mismatch' : super.read(id);

  @override
  Future<void> delete(String id) async {
    if (refuseDelete) throw StateError('Synthetic key cleanup failure');
    await super.delete(id);
  }
}

void main() {
  late Fixture fixture;
  setUp(() async => fixture = await Fixture.create());
  tearDown(() async => fixture.dispose());

  test(
    'duplicate imports preserve identity and key after database reopen',
    () async {
      final dir = await fixture.directory('Photo test');
      final folders = fixture.folders;
      final record = await folders.import(dir.path, '');
      final access = (await folders.authorize(record.id, () async => null))!;
      final encrypted = VaultCrypto.encrypt(
        File('test/fixtures/legacy.png').readAsBytesSync(),
        access.key!,
      );
      await fixture.database.close();
      final same = await folders.import(
        p.join(dir.path, '.'),
        'unrelated password',
      );
      expect(same.id, record.id);
      expect(same.keyEnvelope, record.keyEnvelope);
      expect((await fixture.database.folders()).length, 1);
      final reopened = (await folders.authorize(same.id, () async => null))!;
      expect(
        VaultCrypto.decrypt(encrypted, reopened.key!),
        File('test/fixtures/legacy.png').readAsBytesSync(),
      );
    },
  );

  test('removing another folder retains its bytes and recovery key', () async {
    final a = await fixture.directory('A');
    final b = await fixture.directory('B');
    final fileA = await File(
      p.join(a.path, 'image.png'),
    ).writeAsBytes([1, 2, 3]);
    final fileB = await File(
      p.join(b.path, 'image.png'),
    ).writeAsBytes([4, 5, 6]);
    final folders = fixture.folders;
    final folderA = await folders.import(a.path, '');
    final folderB = await folders.import(b.path, 'owner password');
    expect(await folders.authorize(folderB.id, () async => 'wrong'), isNull);
    expect(await folders.authorize(folderB.id, () async => null), isNull);
    expect((await fixture.database.folders()).map((r) => r.id), [
      folderA.id,
      folderB.id,
    ]);
    final access = (await folders.authorize(
      folderB.id,
      () async => 'owner password',
    ))!;
    await folders.setHidden(access, true);
    expect((await fixture.database.folders()).map((r) => r.id), [folderA.id]);
    expect(await fileA.readAsBytes(), [1, 2, 3]);
    expect(await fileB.readAsBytes(), [4, 5, 6]);
    expect(
      await folders.authorize(folderB.id, () async => 'owner password'),
      isNull,
    );
    final hidden = (await folders.authorize(
      folderB.id,
      () async => 'owner password',
      allowHidden: true,
    ))!;
    final restored = await folders.setHidden(hidden, false);
    expect(restored.id, folderB.id);
    expect(restored.keyEnvelope, folderB.keyEnvelope);
    expect(
      await folders.authorize(
        999,
        () async => fail('Missing record must fail closed'),
      ),
      isNull,
    );
  });

  test(
    'password change rewraps the key and invalidates stale access',
    () async {
      final folder = await fixture.directory('Offline drive');
      final folders = fixture.folders;
      final record = await folders.import(folder.path, 'initial password');
      final access = (await folders.authorize(
        record.id,
        () async => 'initial password',
      ))!;
      final sealed = VaultCrypto.encrypt(
        File('test/fixtures/legacy.png').readAsBytesSync(),
        access.key!,
      );
      expect(record.legacyKey, isEmpty);
      expect(record.passwordHash, isEmpty);
      await folder.delete();
      final pending = await folders.authorize(record.id, () async {
        await folders.changePassword(access, 'new password');
        return 'initial password';
      });
      expect(pending, isNull);
      expect(
        await folders.authorize(record.id, () async => 'initial password'),
        isNull,
      );
      final refreshed = (await folders.authorize(
        record.id,
        () async => 'new password',
      ))!;
      expect(
        VaultCrypto.decrypt(sealed, refreshed.key!),
        File('test/fixtures/legacy.png').readAsBytesSync(),
      );
      await expectLater(folders.setHidden(access, true), throwsStateError);
      await folders.changePassword(refreshed, '');
      final unprotected = (await folders.authorize(
        record.id,
        () async => fail('No prompt expected'),
      ))!;
      expect(unprotected.key, access.key);
    },
  );

  test(
    'failed storage or database updates never activate an unsaved key',
    () async {
      final dir = await fixture.directory('Folder');
      final folders = fixture.folders;
      fixture.keys.failWrites = true;
      await expectLater(folders.import(dir.path, ''), throwsStateError);
      expect(await fixture.database.folders(), isEmpty);
      fixture.keys.failWrites = false;
      final record = await folders.import(dir.path, '');
      final access = (await folders.authorize(record.id, () async => null))!;
      await folders.setHidden(access, true);
      await expectLater(folders.changePassword(access, ''), throwsStateError);
      expect(fixture.keys.values.keys, [record.keyEnvelope]);
      expect(
        (await fixture.database.folder(record.id))!.keyEnvelope,
        record.keyEnvelope,
      );
    },
  );

  test(
    'migrates a v1 database without altering legacy key, hash or identity',
    () async {
      final path = p.join(fixture.root.path, 'legacy.db');
      final client = await databaseFactoryFfi.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 1,
          onCreate: (db, version) => db.execute('''
      CREATE TABLE encryption_info (
        id INTEGER PRIMARY KEY AUTOINCREMENT, folderPath TEXT NOT NULL UNIQUE,
        bookmark TEXT, key TEXT NOT NULL, password TEXT NOT NULL, enc_type INTEGER NOT NULL,
        no_of_enc INTEGER NOT NULL, no_of_org INTEGER NOT NULL, timestamp TEXT NOT NULL)
      '''),
        ),
      );
      final hash = BCrypt.hashpw('old password', BCrypt.gensalt(logRounds: 4));
      final folderPath = p.join(fixture.root.path, 'Legacy');
      await client.insert('encryption_info', {
        'id': 17,
        'folderPath': folderPath,
        'bookmark': '',
        'key': 'fixture-key',
        'password': hash,
        'enc_type': 1,
        'no_of_enc': 1,
        'no_of_org': 0,
        'timestamp': '2025-01-01',
      });
      await client.close();
      final migrated = DatabaseHelper(
        factory: databaseFactoryFfi,
        databasePath: path,
      );
      addTearDown(migrated.close);
      final record = (await migrated.folders()).single;
      expect(record.id, 17);
      expect(record.legacyKey, 'fixture-key');
      expect(record.passwordHash, hash);
      expect(record.keyEnvelope, isEmpty);
      expect(record.folderPath, folderPath);

      final folders = Folders(
        database: migrated,
        keys: fixture.keys,
        bookmarks: TestBookmarks(),
      );
      expect(await folders.authorize(record.id, () async => 'wrong'), isNull);
      final legacy = (await folders.authorize(
        record.id,
        () async => 'old password',
      ))!;
      expect(legacy.key, isNull);
      expect(await folders.enableVault(legacy, () async => null), isNull);
      expect(await folders.enableVault(legacy, () async => 'wrong'), isNull);
      final enabled = (await folders.enableVault(
        legacy,
        () async => 'old password',
      ))!;
      expect(enabled.key?.length, 32);
      expect(enabled.record.legacyKey, 'fixture-key');
      expect(
        await folders.enableVault(enabled, () async => fail('Vault exists')),
        enabled,
      );
    },
  );
  test(
    're-picking an archived folder restores the same key and refreshes its grant',
    () async {
      final dir = await fixture.directory('Restore');
      final folders = fixture.folders;
      final record = await folders.import(dir.path, '');
      final access = (await folders.authorize(record.id, () async => null))!;
      final hidden = await folders.setHidden(access, true);
      final restoreAccess = (await folders.authorize(
        hidden.id,
        () async => null,
        allowHidden: true,
      ))!;
      await expectLater(
        folders.refreshImport(hidden, dir.path),
        throwsStateError,
      );
      final restored = await folders.refreshImport(
        hidden,
        dir.path,
        restoreAccess: restoreAccess,
      );
      expect(restored.hidden, isFalse);
      expect(restored.id, record.id);
      expect(restored.keyEnvelope, record.keyEnvelope);
      await expectLater(
        folders.refreshImport(hidden, dir.path),
        throwsStateError,
      );
    },
  );

  test('a removed or malformed device credential fails closed', () async {
    final dir = await fixture.directory('Missing credential');
    final folders = fixture.folders;
    final record = await folders.import(dir.path, '');
    fixture.keys.values[record.keyEnvelope] = 'AA==';
    await expectLater(
      folders.authorize(record.id, () async => null),
      throwsStateError,
    );
    fixture.keys.values.clear();
    await expectLater(
      folders.authorize(record.id, () async => null),
      throwsStateError,
    );
  });
  test(
    'concurrent imports converge on one durable record and device key',
    () async {
      final directory = await fixture.directory('Concurrent');
      final folders = fixture.folders;
      final records = await Future.wait([
        folders.import(directory.path, ''),
        folders.import(directory.path, ''),
      ]);
      expect(records.first.id, records.last.id);
      expect(records.first.keyEnvelope, records.last.keyEnvelope);
      expect(fixture.keys.values.keys, [records.first.keyEnvelope]);
    },
  );

  test(
    'database initialization recovers after a temporary path error',
    () async {
      final path = p.join(fixture.root.path, 'staged.db');
      final blocker = await Directory(path).create();
      final database = DatabaseHelper(
        factory: databaseFactoryFfi,
        databasePath: path,
      );
      addTearDown(database.close);
      await expectLater(database.folders(), throwsException);
      await blocker.delete();
      expect(await database.folders(), isEmpty);
    },
  );

  test(
    'saved bookmark can identify a moved or unavailable folder on macOS',
    () async {
      final directory = await fixture.directory('Moved reference');
      final oldPath = p.join(fixture.root.path, 'Old reference');
      await fixture.database.add(oldPath, directory.path, 'os:fixture');
      final folders = fixture.folders;
      final record = (await fixture.database.folders()).single;
      expect(
        await folders.withDirectory(record, (path) async => path),
        Platform.isMacOS ? directory.path : oldPath,
      );
      expect(
        (await folders.findImport(directory.path))?.id,
        Platform.isMacOS ? record.id : null,
      );
    },
  );
  test(
    'keychain verification or cleanup failure preserves database recovery',
    () async {
      final root = await fixture.directory('Storage errors');
      final storage = FailingKeyStore();
      final folders = Folders(
        database: fixture.database,
        keys: storage,
        bookmarks: TestBookmarks(),
      );
      await expectLater(folders.import(root.path, ''), throwsStateError);
      expect(await fixture.database.folders(), isEmpty);
      expect(storage.values, isEmpty);
      storage.readBackCorrupt = false;
      final folder = await folders.import(root.path, '');
      final authorized = (await folders.authorize(
        folder.id,
        () async => null,
      ))!;
      storage.refuseDelete = true;
      await folders.changePassword(authorized, 'replacement password');
      final updated = (await folders.authorize(
        folder.id,
        () async => 'replacement password',
      ))!;
      expect(updated.key, authorized.key);
      expect(updated.record.keyEnvelope, isNot(folder.keyEnvelope));
    },
  );

  test(
    'an unrelated or unavailable saved record does not cause identity substitution',
    () async {
      final path = p.join(fixture.root.path, 'Unavailable');
      final old = await fixture.database.add(path, path, 'os:old');
      final newPath = await fixture.directory('New root');
      final folders = fixture.folders;
      expect(await folders.findImport(newPath.path), isNull);
      await expectLater(
        folders.refreshImport(old, newPath.path),
        throwsStateError,
      );
      expect((await fixture.database.folders()).single.folderPath, path);
    },
  );
}
