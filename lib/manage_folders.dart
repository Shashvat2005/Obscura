import 'dart:io';
import 'package:bcrypt/bcrypt.dart';
import 'package:flutter/material.dart';
import 'package:obscura/Components/FolderRecord.dart';
import 'package:obscura/Components/PasswordField.dart';
import 'package:obscura/Components/folderTile.dart';
import 'package:obscura/Database/dbHelper.dart';
import 'package:obscura/Encryption/CryptoUtils.dart';
import 'package:obscura/theme.dart';
import 'package:macos_secure_bookmarks/macos_secure_bookmarks.dart';

class ManageFolders extends StatefulWidget {
  const ManageFolders({super.key});

  @override
  State<ManageFolders> createState() => _ManageFoldersState();
}

class _ManageFoldersState extends State<ManageFolders> {
  final DatabaseHelper _db = DatabaseHelper();
  List<FolderRecord> _folders = [];
  bool _loading = true;

  // Ask user for current password and verify before allowing edits.
  Future<bool> _requireCurrentPassword(FolderRecord rec) async {
    print('requireCurrentPassword called');
    // If no password set, no need to ask
    if (rec.passwordHash.isEmpty) return true;

    final ctrl = TextEditingController();
    final formKey = GlobalKey<FormState>();

    final entered = await showDialog<String?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Enter current password'),
        content: SizedBox(
          width: 340,
          child: Form(
            key: formKey,
            child: PasswordField(
              controller: ctrl,
              hintText: 'Current password',
              allowEmpty: false,
              autofocus: true,
            ),
          ),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(null),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () {
              if (!formKey.currentState!.validate()) return;
              Navigator.of(ctx).pop(ctrl.text);
            },
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (entered == null) return false; // user cancelled

    try {
      bool ok = false;
      try{
        ok = BCrypt.checkpw(entered, rec.passwordHash);
      } catch (_) {
        ok = false;
      }
      print(ok);
      if (!ok) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(content: Text('That password is not right. Try again.')));
        }
        return false;
      }
      return true;
    } catch (e) {
      // If verification couldn't run, deny by default and inform user
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Password check failed, try again later')));
      }
      print(e);
      return false;
    }
  }

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    setState(() {
      _loading = true;
    });
    final rows = await _db.getAllRecords();
    final list = <FolderRecord>[];
    for (final r in rows) {
      list.add(FolderRecord(
        folderPath: r['folderPath'] as String? ?? '',
        bookmark: r['bookmark'] as String? ?? '',
        key: r['key'] as String? ?? '',
        passwordHash: r['password'] as String? ?? '',
        encType: (r['encType'] is int) ? r['encType'] as int : 1,
      ));
    }
    setState(() {
      _folders = list;
      _loading = false;
    });
  }

  Future<String> _resolveDisplayPath(FolderRecord rec) async {
    if (Platform.isMacOS && rec.bookmark.isNotEmpty) {
      try {
        final resolved = await SecureBookmarks().resolveBookmark(rec.bookmark);
        return resolved.path;
      } catch (_) {
        return rec.folderPath;
      }
    }
    return rec.folderPath;
  }

  Future<void> _editFolder(FolderRecord rec) async {
    // require current password before opening edit dialog
    final allowed = await _requireCurrentPassword(rec);
    if (!allowed) return;

    final pwdCtrl = TextEditingController();
    final showCurrentHash = rec.passwordHash.isNotEmpty;
    final formKey = GlobalKey<FormState>();

    final res = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(showCurrentHash ? 'Change password' : 'Set password'),
        content: SizedBox(
            width: 380,
            child: Form(
              key: formKey,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FutureBuilder<String>(
                    future: _resolveDisplayPath(rec),
                    builder: (context, snap) {
                      final p = snap.data ?? rec.folderPath;
                      return Text(p,
                          style: const TextStyle(fontSize: 12),
                          overflow: TextOverflow.ellipsis);
                    },
                  ),
                  const SizedBox(height: 12),
                  PasswordField(
                    controller: pwdCtrl,
                    hintText: 'New password',
                    autofocus: true,
                  ),
                  if (showCurrentHash) ...[
                    const SizedBox(height: 8),
                    Text('Leave it empty to remove the password.',
                        style: TextStyle(
                            fontSize: 12, color: ObscuraColors.of(ctx).muted)),
                  ],
                ],
              ),
            )),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          FilledButton(
            onPressed: () async {
              if (!formKey.currentState!.validate()) return;
              final newPwd = pwdCtrl.text;
              final storedPwd =
                  newPwd.isEmpty ? '' : hashPasswordToStore(newPwd);
              // Save by reusing saveFolder as upsert (delete+insert fallback if needed)
              await _db.deleteRecordByFilePath(rec.folderPath);
              await _db.saveFolder(
                rec.bookmark,
                folderPath: rec.folderPath,
                key: rec.key, // keep existing key unchanged
                password: storedPwd,
                encType: rec.encType,
              );
              Navigator.of(ctx).pop(true);
            },
            child: const Text('Save password'),
          ),
        ],
      ),
    );

    if (res == true) {
      await _refresh();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Password saved')));
    }
  }

  Future<void> _confirmDelete(FolderRecord rec) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
            'Remove "${rec.folderPath.split(Platform.pathSeparator).last}"?'),
        content: const SizedBox(
          width: 380,
          child: Text(
              'Unlock its images first. Removing the folder here deletes the key, and any image still locked can never be unlocked again.'),
        ),
        actions: [
          TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text('Cancel')),
          FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(ctx).colorScheme.error,
                foregroundColor: Theme.of(ctx).colorScheme.surface,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text('Remove folder')),
        ],
      ),
    );
    if (ok == true) {
      await _db.deleteRecordByFilePath(rec.folderPath);
      await _refresh();
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Folder removed')));
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const LinearProgressIndicator();
    if (_folders.isEmpty) {
      return Text('No folders yet. Add one from the main window.',
          style:
              TextStyle(fontSize: 14, color: ObscuraColors.of(context).muted));
    }
    return Column(
      children: [
        for (final rec in _folders) ...[
          const Divider(),
          FolderTile(
            record: rec,
            onEdit: () => _editFolder(rec),
            onDelete: () => _confirmDelete(rec),
            resolveDisplayPath: _resolveDisplayPath,
          ),
        ],
      ],
    );
  }
}
