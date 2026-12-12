import 'package:flutter/material.dart';

import 'Components/folder_record.dart';
import 'Components/folder_tile.dart';
import 'Components/folder_dialogs.dart';
import 'services/folders.dart';

class ManageFoldersPage extends StatefulWidget {
  const ManageFoldersPage({super.key, required this.folders});
  final Folders folders;

  @override
  State<ManageFoldersPage> createState() => _ManageFoldersPageState();
}

class _ManageFoldersPageState extends State<ManageFoldersPage> {
  List<FolderRecord> _folders = [];
  bool _loading = true;
  bool _busy = false;
  bool _loadFailed = false;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    if (!mounted) return;
    setState(() => _loading = true);
    try {
      final list = await widget.folders.database.folders();
      if (mounted) {
        setState(() {
          _folders = list;
          _loadFailed = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _loadFailed = true);
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<String> _resolveDisplayPath(FolderRecord folder) async {
    try {
      return await widget.folders.resolve(folder);
    } catch (_) {
      return folder.folderPath;
    }
  }

  Future<void> _run(Future<bool> Function() action, String message) async {
    if (_busy) return;
    _busy = true;
    try {
      if (!await action() || !mounted) return;
      await _refresh();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('The folder could not be updated.')),
        );
      }
    } finally {
      _busy = false;
    }
  }

  Future<void> _editFolder(FolderRecord folder) => _run(() async {
    final access = await FolderDialogs.authorize(
      context,
      widget.folders,
      folder.id,
    );
    if (access == null || !mounted) return false;
    final password = await FolderDialogs.password(
      context,
      'Change password (leave blank to remove)',
      confirm: true,
    );
    if (password == null || !mounted) return false;
    await widget.folders.changePassword(access, password);
    return true;
  }, 'Folder password updated.');

  Future<void> _confirmDelete(FolderRecord folder) => _run(
    () => FolderDialogs.remove(context, widget.folders, folder),
    'Folder removed from the gallery.',
  );

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Scaffold(
        appBar: AppBar(title: const Text('Manage Imported Folders')),
        body: const Center(child: CircularProgressIndicator()),
      );
    }

    final cross = (MediaQuery.of(context).size.width / 300).floor().clamp(1, 4);

    return Scaffold(
      appBar: AppBar(
        title: const Text('Manage Imported Folders'),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh),
            onPressed: _refresh,
            tooltip: 'Refresh',
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(12),
        child: _loadFailed
            ? const Center(child: Text('Could not load saved folders.'))
            : _folders.isEmpty
            ? const Center(child: Text('No imported folders'))
            : GridView.builder(
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: cross,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 12,
                  childAspectRatio: 2.6,
                ),
                itemCount: _folders.length,
                itemBuilder: (context, i) {
                  final rec = _folders[i];
                  return FolderTile(
                    record: rec,
                    onEdit: () => _editFolder(rec),
                    onDelete: () => _confirmDelete(rec),
                    resolveDisplayPath: _resolveDisplayPath,
                  );
                },
              ),
      ),
    );
  }
}
