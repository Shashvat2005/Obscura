import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscura/services/folders.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.it_nomads.com/flutter_secure_storage');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test(
    'desktop credential adapter round-trips and deletes the specific synthetic key',
    () async {
      final entries = <String, String>{'unused-key': 'untouched'};
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map).cast<String, Object?>();
        final key = args['key'] as String;
        switch (call.method) {
          case 'write':
            entries[key] = args['value'] as String;
          case 'read':
            return entries[key];
          case 'delete':
            entries.remove(key);
          default:
            fail('Unexpected method ${call.method}');
        }
        return null;
      });
      const storage = DesktopKeyStore();
      await storage.write('obscura-test-key', 'synthetic value');
      expect(await storage.read('obscura-test-key'), 'synthetic value');
      await storage.delete('obscura-test-key');
      expect(await storage.read('obscura-test-key'), isNull);
      expect(entries, {'unused-key': 'untouched'});
    },
  );
}
