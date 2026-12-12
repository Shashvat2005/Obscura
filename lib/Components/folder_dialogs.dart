import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import '../services/folders.dart';
import 'folder_record.dart';
import 'password_field.dart';

class FolderDialogs {
  static Future<FolderAccess?> authorize(
    BuildContext context,
    Folders folders,
    int id, {
    bool allowHidden = false,
  }) async {
    var cancelled = false;
    final result = await folders.authorize(id, () async {
      if (!context.mounted) return null;
      final entered = await password(
        context,
        'Enter folder password',
        allowEmpty: false,
      );
      cancelled = entered == null;
      return entered;
    }, allowHidden: allowHidden);
    if (result == null && context.mounted && !cancelled) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Folder access could not be verified.')),
      );
    }
    return result;
  }

  static Future<String?> password(
    BuildContext context,
    String title, {
    bool allowEmpty = true,
    bool confirm = false,
  }) => showDialog<String>(
    context: context,
    builder: (_) => _PasswordDialog(title, allowEmpty, confirm),
  );

  static Future<bool> confirm(
    BuildContext context,
    String title,
    String message,
    String action, {
    String cancelLabel = 'Cancel',
  }) async =>
      await showDialog<bool>(
        context: context,
        builder: (dialog) => AlertDialog(
          title: Text(title),
          content: Text(message),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(dialog),
              child: Text(cancelLabel),
            ),
            TextButton(
              onPressed: () => Navigator.pop(dialog, true),
              child: Text(action),
            ),
          ],
        ),
      ) ==
      true;

  static Future<bool> remove(
    BuildContext context,
    Folders folders,
    FolderRecord folder,
  ) async {
    if (!await confirm(
          context,
          'Remove folder?',
          'Hide "${p.basename(folder.folderPath)}" from the gallery? Files and recovery keys are kept. Re-import the same folder to restore it.',
          'Remove',
        ) ||
        !context.mounted) {
      return false;
    }
    final access = await authorize(context, folders, folder.id);
    if (access == null || !context.mounted) return false;
    await folders.setHidden(access, true);
    return true;
  }
}

class _PasswordDialog extends StatefulWidget {
  const _PasswordDialog(this.title, this.allowEmpty, this.confirm);
  final String title;
  final bool allowEmpty;
  final bool confirm;

  @override
  State<_PasswordDialog> createState() => _PasswordDialogState();
}

class _PasswordDialogState extends State<_PasswordDialog> {
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _password.dispose();
    _confirmation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(widget.title),
    content: Form(
      key: _form,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          PasswordField(
            controller: _password,
            label: 'Password',
            allowEmpty: widget.allowEmpty,
          ),
          if (widget.confirm)
            PasswordField(
              controller: _confirmation,
              label: 'Confirm password',
              validator: (value) =>
                  value == _password.text ? null : 'Passwords do not match.',
            ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () {
          if (_form.currentState!.validate()) {
            Navigator.pop(context, _password.text);
          }
        },
        child: const Text('Continue'),
      ),
    ],
  );
}
