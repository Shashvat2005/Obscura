import 'dart:io';

import 'package:local_auth/local_auth.dart';

import '../services/folders.dart';
import '../services/vault_crypto.dart';

class AuthService {
  AuthService({
    KeyStore? storage,
    Future<bool> Function()? systemAuth,
    DateTime Function()? clock,
  }) : _storage = storage ?? const DesktopKeyStore(),
       _systemAuth = systemAuth ?? _authenticateWithSystem,
       _clock = clock ?? DateTime.now;

  static const _credential = 'obscura.application-lock.v1';
  final KeyStore _storage;
  final Future<bool> Function() _systemAuth;
  final DateTime Function() _clock;
  int _failures = 0;
  DateTime? _nextAttempt;
  bool _verifying = false;

  Future<bool> isEnabled() async => await _storage.read(_credential) != null;

  Future<bool> enroll(String newPassword) async {
    if (_verifying || newPassword.length < 8) return false;
    _verifying = true;
    try {
      if (await isEnabled()) return false;
      final verifier = await VaultCrypto.wrap(
        VaultCrypto.randomBytes(32),
        newPassword,
      );
      await _storage.write(_credential, verifier);
      return true;
    } finally {
      _verifying = false;
    }
  }

  Future<bool> disable(String currentPassword) async {
    if (!await verify(currentPassword)) return false;
    await _storage.delete(_credential);
    return true;
  }

  Future<bool> verify(String code) => _attempt(() async {
    final verifier = await _storage.read(_credential);
    if (verifier == null) return false;
    await VaultCrypto.unwrap(verifier, code);
    return true;
  });

  Future<bool> authenticateSystem() => _attempt(_systemAuth);

  Future<bool> _attempt(Future<bool> Function() authenticate) async {
    if (_verifying ||
        (_nextAttempt != null && _clock().isBefore(_nextAttempt!))) {
      return false;
    }
    _verifying = true;
    try {
      var result = false;
      try {
        result = await authenticate();
      } catch (_) {
        // Closing or failing a system prompt leaves the application locked.
      }
      if (result) {
        _failures = 0;
        _nextAttempt = null;
      } else {
        _failures++;
        if (_failures >= 3) {
          _nextAttempt = _clock().add(const Duration(seconds: 15));
        }
      }
      return result;
    } finally {
      _verifying = false;
    }
  }

  static Future<bool> _authenticateWithSystem() async {
    final auth = LocalAuthentication();
    if (!await auth.isDeviceSupported()) return false;
    return auth.authenticate(
      localizedReason: 'Unlock Obscura',
      biometricOnly: !Platform.isWindows,
    );
  }
}
