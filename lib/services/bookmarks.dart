import 'package:flutter/services.dart';

class FolderBookmarkException implements Exception {
  const FolderBookmarkException();
}

class Bookmarks {
  const Bookmarks();

  static const _channel = MethodChannel('obscura/folder_bookmarks');

  Future<({String path, String bookmark})?> pick() async {
    final selection = await _call(
      () => _channel.invokeMapMethod<String, String>('pick'),
    );
    if (selection == null) return null;
    final path = selection['path'];
    final bookmark = selection['bookmark'];
    if (path == null || bookmark == null) throw const FolderBookmarkException();
    return (path: path, bookmark: bookmark);
  }

  Future<String> create(String path) => _required('create', path);

  Future<String> resolve(String bookmark) => _required('resolve', bookmark);

  Future<String> _required(String method, String value) async =>
      await _call<String?>(
        () => _channel.invokeMethod<String>(method, value),
      ) ??
      (throw const FolderBookmarkException());

  Future<T> access<T>(
    String bookmark,
    Future<T> Function(String) action,
  ) async {
    final grant = await _call(
      () => _channel.invokeMapMethod<String, String>('start', bookmark),
    );
    final token = grant?['token'];
    final path = grant?['path'];
    if (path == null) throw const FolderBookmarkException();
    try {
      return await action(path);
    } finally {
      if (token != null) await _channel.invokeMethod<void>('stop', token);
    }
  }

  Future<T> _call<T>(Future<T> Function() work) async {
    try {
      return await work();
    } on PlatformException {
      throw const FolderBookmarkException();
    }
  }
}
