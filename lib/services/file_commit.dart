import 'dart:ffi';
import 'dart:io';

import 'package:ffi/ffi.dart';
import 'package:win32/win32.dart' as windows;

typedef _RenameExclusiveNative =
    Int32 Function(Pointer<Utf8>, Pointer<Utf8>, Uint32);
typedef _RenameExclusive = int Function(Pointer<Utf8>, Pointer<Utf8>, int);
typedef _LinkNative = Int32 Function(Pointer<Utf8>, Pointer<Utf8>);
typedef _Link = int Function(Pointer<Utf8>, Pointer<Utf8>);

/// Publishes a fully staged file. Keep both paths on the same volume.
Future<void> commitStagedFile(
  File staged,
  File destination, {
  required bool exclusive,
}) async {
  if (Platform.isWindows) {
    final moved = using(
      (arena) => windows.MoveFileEx(
        _windowsPath(staged.path).toNativeUtf16(allocator: arena),
        _windowsPath(destination.path).toNativeUtf16(allocator: arena),
        windows.MOVEFILE_WRITE_THROUGH |
            (exclusive ? 0 : windows.MOVEFILE_REPLACE_EXISTING),
      ),
    );
    if (moved == 0) {
      throw const FileSystemException(
        'Could not safely publish the staged file.',
      );
    }
    return;
  }

  if (!exclusive) {
    await staged.rename(destination.path);
    return;
  }

  final published = using((arena) {
    final source = staged.path.toNativeUtf8(allocator: arena);
    final target = destination.path.toNativeUtf8(allocator: arena);
    final libc = DynamicLibrary.process();
    if (Platform.isMacOS) {
      const renameExclusive = 0x00000004;
      return libc.lookupFunction<_RenameExclusiveNative, _RenameExclusive>(
        'renamex_np',
      )(source, target, renameExclusive);
    }
    // Linking a regular file atomically fails if the destination exists.
    return libc.lookupFunction<_LinkNative, _Link>('link')(source, target);
  });
  if (published != 0) {
    throw const FileSystemException(
      'Could not publish without overwriting the destination.',
    );
  }
}

String _windowsPath(String path) {
  if (path.startsWith(r'\\?\')) return path;
  if (path.startsWith(r'\\')) return r'\\?\UNC\' + path.substring(2);
  return r'\\?\' + path;
}
