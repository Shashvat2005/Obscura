import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obscura/Helpers/auth_service.dart';

import 'support/fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'passcode enrollment is explicit and cannot overwrite an existing lock',
    () async {
      final storage = MemoryKeys();
      final auth = AuthService(storage: storage);
      expect(await auth.isEnabled(), isFalse);
      expect(await auth.verify('anything'), isFalse);
      expect(await auth.enroll('short'), isFalse);
      expect(await auth.enroll('long original'), isTrue);
      expect(storage.values.values.single, isNot('long original'));
      expect(await auth.enroll('different code'), isFalse);
      expect(await AuthService(storage: storage).isEnabled(), isTrue);
      expect(await auth.verify('different code'), isFalse);
      expect(await auth.disable('long original'), isTrue);
      expect(await auth.isEnabled(), isFalse);
    },
  );

  test(
    'device failure throttles retries and passcode fallback remains available',
    () async {
      var clock = DateTime.utc(2026);
      var attempts = 0;
      final auth = AuthService(
        storage: MemoryKeys(),
        clock: () => clock,
        systemAuth: () async {
          attempts++;
          throw StateError('Device unavailable');
        },
      );
      await auth.enroll('long passcode');
      for (var i = 0; i < 3; i++) {
        expect(await auth.authenticateSystem(), isFalse);
      }
      expect(await auth.verify('long passcode'), isFalse);
      expect(attempts, 3);
      clock = clock.add(const Duration(seconds: 15));
      expect(await auth.verify('long passcode'), isTrue);
    },
  );
  test(
    'device adapter handles unavailable hardware and forwards the platform policy',
    () async {
      const channel = MethodChannel('plugins.flutter.io/local_auth');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      var available = false;
      var prompted = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        if (call.method == 'isDeviceSupported') return available;
        expect(call.method, 'authenticate');
        expect((call.arguments as Map)['biometricOnly'], !Platform.isWindows);
        prompted = true;
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final auth = AuthService(storage: MemoryKeys());
      expect(await auth.authenticateSystem(), isFalse);
      expect(prompted, isFalse);
      available = true;
      expect(await auth.authenticateSystem(), isTrue);
      expect(prompted, isTrue);
    },
  );
}
