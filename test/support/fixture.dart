import 'dart:io';

import 'package:obscura/Database/database_helper.dart';
import 'package:obscura/services/bookmarks.dart';
import 'package:obscura/services/folders.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class MemoryKeys implements KeyStore {
  final values = <String, String>{};
  bool failWrites = false;

  @override
  Future<void> write(String id, String value) async {
    if (failWrites) throw StateError('Test key storage write failed.');
    values[id] = value;
  }

  @override
  Future<String?> read(String id) async => values[id];

  @override
  Future<void> delete(String id) async => values.remove(id);
}

class TestBookmarks extends Bookmarks {
  @override
  Future<String> create(String path) async => path;

  @override
  Future<String> resolve(String bookmark) async => bookmark;

  @override
  Future<T> access<T>(String bookmark, Future<T> Function(String) action) =>
      action(bookmark);
}

class Fixture {
  Fixture._(this.root, this.keys, this.database);
  final Directory root;
  final MemoryKeys keys;
  final DatabaseHelper database;

  Folders get folders =>
      Folders(database: database, keys: keys, bookmarks: TestBookmarks());
  String get databasePath => p.join(root.path, 'gallery.db');

  static Future<Fixture> create() async {
    sqfliteFfiInit();
    final root = await Directory.systemTemp.createTemp('obscura-test-');
    final database = DatabaseHelper(
      factory: databaseFactoryFfi,
      databasePath: p.join(root.path, 'gallery.db'),
    );
    return Fixture._(root, MemoryKeys(), database);
  }

  Future<Directory> directory(String name) =>
      Directory(p.join(root.path, name)).create();

  Future<void> dispose() async {
    await database.close();
    await root.delete(recursive: true);
  }
}
