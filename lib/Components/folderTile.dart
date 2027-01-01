import 'dart:io';

import 'package:flutter/material.dart';
import 'package:obscura/Components/FolderRecord.dart';
import 'package:obscura/theme.dart';

/// One imported folder in settings.
class FolderTile extends StatelessWidget {
  final FolderRecord record;
  final VoidCallback onEdit;
  final VoidCallback onDelete;
  final Future<String> Function(FolderRecord) resolveDisplayPath;

  const FolderTile({
    super.key,
    required this.record,
    required this.onEdit,
    required this.onDelete,
    required this.resolveDisplayPath,
  });

  @override
  Widget build(BuildContext context) {
    final extra = ObscuraColors.of(context);
    return FutureBuilder<String>(
      future: resolveDisplayPath(record),
      builder: (context, snap) {
        final path = snap.data ?? record.folderPath;
        return Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              Icon(Icons.folder_outlined, size: 20, color: extra.muted),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(path.split(Platform.pathSeparator).last,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                            fontSize: 14, fontWeight: FontWeight.w600)),
                    const SizedBox(height: 2),
                    Text(path,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(fontSize: 12, color: extra.muted)),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              TextButton(
                onPressed: onEdit,
                child: Text(record.passwordHash.isEmpty
                    ? 'Set password'
                    : 'Change password'),
              ),
              IconButton(
                icon: const Icon(Icons.delete_outline, size: 20),
                onPressed: onDelete,
                tooltip: 'Remove folder from Obscura',
              ),
            ],
          ),
        );
      },
    );
  }
}
