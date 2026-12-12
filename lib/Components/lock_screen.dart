import 'package:flutter/material.dart';

import '../Helpers/auth_service.dart';
import 'folder_dialogs.dart';

class LockScreen extends StatefulWidget {
  const LockScreen({super.key, required this.auth, required this.onUnlock});
  final AuthService auth;
  final VoidCallback onUnlock;

  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  bool _working = false;
  String? _message;

  Future<void> _unlock({required bool system}) async {
    if (_working) return;
    setState(() {
      _working = true;
      _message = null;
    });
    try {
      final String? password = system
          ? null
          : await FolderDialogs.password(
              context,
              'Unlock Obscura',
              allowEmpty: false,
            );
      if (!mounted || (!system && password == null)) return;
      final ok = system
          ? await widget.auth.authenticateSystem()
          : await widget.auth.verify(password!);
      if (!mounted) return;
      if (ok) {
        widget.onUnlock();
      } else {
        setState(
          () => _message =
              'Unlock failed. Try your passcode or wait before retrying.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    body: Center(
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          const Icon(Icons.lock_outline, size: 48),
          const SizedBox(height: 12),
          const Text('Obscura is locked'),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: _working ? null : () => _unlock(system: true),
            child: const Text('Use device authentication'),
          ),
          TextButton(
            onPressed: _working ? null : () => _unlock(system: false),
            child: const Text('Enter passcode'),
          ),
          if (_message != null) Text(_message!),
        ],
      ),
    ),
  );
}
