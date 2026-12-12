import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscura/services/bookmarks.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('obscura/folder_bookmarks');
  const bookmarks = Bookmarks();
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('bookmark scope releases even when the media operation fails', () async {
    final operations = <String>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      operations.add(call.method);
      if (call.method == 'create') return 'dummy bookmark';
      if (call.method == 'resolve') return '/fixture/new_location';
      if (call.method == 'start') {
        return {'path': '/fixture/new_location', 'token': 'grant-1'};
      }
      expect(call.arguments, 'grant-1');
      return null;
    });
    expect(await bookmarks.create('/fixture/old_location'), 'dummy bookmark');
    expect(await bookmarks.resolve('dummy bookmark'), '/fixture/new_location');
    await expectLater(
      bookmarks.access<void>('dummy bookmark', (path) async {
        expect(path, '/fixture/new_location');
        throw StateError('Synthetic failure.');
      }),
      throwsStateError,
    );
    expect(operations, ['create', 'resolve', 'start', 'stop']);
  });

  test('a revoked bookmark never invokes the filesystem callback', () async {
    messenger.setMockMethodCallHandler(channel, (call) async => null);
    await expectLater(
      bookmarks.access<void>('revoked', (_) async => fail('Access denied')),
      throwsException,
    );
  });
  test(
    'picker hands back the selected URL bookmark and a non-scoped path needs no stop',
    () async {
      final operations = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        operations.add(call.method);
        if (call.method == 'pick') {
          return {'path': '/fixture/album', 'bookmark': 'picked'};
        }
        expect(call.arguments, 'picked');
        return {'path': '/fixture/album'};
      });
      final picked = (await bookmarks.pick())!;
      expect(picked.path, '/fixture/album');
      expect(
        await bookmarks.access(picked.bookmark, (path) async => path),
        picked.path,
      );
      expect(operations, ['pick', 'start']);
    },
  );

  test(
    'native revocation is exposed as an actionable folder access error',
    () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        throw PlatformException(code: 'access_denied');
      });
      await expectLater(
        bookmarks.access<void>(
          'saved',
          (_) async => fail('Unexpected callback'),
        ),
        throwsA(isA<FolderBookmarkException>()),
      );
    },
  );
}
