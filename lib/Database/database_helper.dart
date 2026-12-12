import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite/sqflite.dart';

import '../Components/folder_record.dart';
import '../services/diagnostics.dart';

class FolderChanged extends StateError {
  FolderChanged() : super('Folder record changed. Refresh and retry.');
}

class DatabaseHelper {
  DatabaseHelper({this._factory, String? databasePath}) : _path = databasePath;

  static final instance = DatabaseHelper();
  final DatabaseFactory? _factory;
  final String? _path;
  Future<Database>? _opening;

  Future<Database> get db => _opening ??= _open();

  Future<Database> _open() async {
    try {
      final factory = _factory ?? databaseFactory;
      final path =
          _path ??
          p.join(
            Platform.isWindows && _factory == null
                ? (await getApplicationSupportDirectory()).path
                : await factory.getDatabasesPath(),
            'encryption.db',
          );
      return await factory.openDatabase(
        path,
        options: OpenDatabaseOptions(
          version: 2,
          onCreate: (db, version) => db.execute('''
          CREATE TABLE encryption_info (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            folderPath TEXT NOT NULL UNIQUE,
            bookmark TEXT,
            key TEXT NOT NULL,
            password TEXT NOT NULL,
            enc_type INTEGER NOT NULL,
            no_of_enc INTEGER NOT NULL,
            no_of_org INTEGER NOT NULL,
            timestamp TEXT NOT NULL,
            key_envelope TEXT NOT NULL DEFAULT '',
            revision INTEGER NOT NULL DEFAULT 0,
            hidden INTEGER NOT NULL DEFAULT 0
          )
        '''),
          onUpgrade: (db, old, next) async {
            if (old < 2) {
              await db.execute(
                "ALTER TABLE encryption_info ADD COLUMN key_envelope TEXT NOT NULL DEFAULT ''",
              );
              await db.execute(
                'ALTER TABLE encryption_info ADD COLUMN revision INTEGER NOT NULL DEFAULT 0',
              );
              await db.execute(
                'ALTER TABLE encryption_info ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0',
              );
            }
          },
        ),
      );
    } catch (_) {
      _opening = null;
      recordDiagnostic(DiagnosticEvent.databaseUnavailable);
      rethrow;
    }
  }

  Future<void> close() async {
    final opening = _opening;
    _opening = null;
    if (opening != null) await (await opening).close();
  }

  Future<List<FolderRecord>> folders({bool includeHidden = false}) async {
    final rows = await (await db).query(
      'encryption_info',
      where: includeHidden ? null : 'hidden = 0',
      orderBy: 'id',
    );
    return rows.map(FolderRecord.fromRow).toList();
  }

  Future<FolderRecord?> folder(int id) async {
    final rows = await (await db).query(
      'encryption_info',
      where: 'id = ?',
      whereArgs: [id],
    );
    return rows.isEmpty ? null : FolderRecord.fromRow(rows.single);
  }

  Future<FolderRecord> add(
    String path,
    String bookmark,
    String envelope,
  ) async {
    final client = await db;
    return client.transaction((txn) async {
      final row = <String, Object?>{
        'folderPath': path,
        'bookmark': bookmark,
        'key': '',
        'password': '',
        'key_envelope': envelope,
        'enc_type': 2,
        'no_of_enc': 0,
        'no_of_org': 0,
        'timestamp': DateTime.now().toUtc().toIso8601String(),
      };
      final id = await txn.insert('encryption_info', row);
      return FolderRecord.fromRow({
        ...row,
        'id': id,
        'hidden': 0,
        'revision': 0,
      });
    });
  }

  Future<FolderRecord> update(
    FolderRecord expected, {
    bool? hidden,
    String? envelope,
    String? bookmark,
    String? path,
  }) async {
    final client = await db;
    return client.transaction((txn) async {
      final rowsChanged = await txn.update(
        'encryption_info',
        {
          'revision': expected.revision + 1,
          if (hidden != null) 'hidden': hidden ? 1 : 0,
          if (envelope != null) 'key_envelope': envelope,
          if (envelope != null) 'password': '',
          if (bookmark != null) 'bookmark': bookmark,
          if (path != null) 'folderPath': path,
        },
        where: 'id = ? AND revision = ?',
        whereArgs: [expected.id, expected.revision],
      );
      if (rowsChanged != 1) throw FolderChanged();
      final rows = await txn.query(
        'encryption_info',
        where: 'id = ?',
        whereArgs: [expected.id],
      );
      return FolderRecord.fromRow(rows.single);
    });
  }
}
