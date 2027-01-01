import 'package:flutter/material.dart';
import 'package:obscura/manage_folders.dart';
import 'package:obscura/Components/FolderSidebar.dart';
import 'package:obscura/theme.dart';

class Settings extends StatelessWidget {
  const Settings({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Align(
        alignment: Alignment.topCenter,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(28, 28, 28, 48),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 640),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Row(
                  children: [
                    Expanded(
                      child: Text('Appearance',
                          style: TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w600)),
                    ),
                    ThemeSwitch(),
                  ],
                ),
                const SizedBox(height: 20),
                const Divider(),
                const SizedBox(height: 24),
                const Text('Folders',
                    style:
                        TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text('Change a folder\'s password, or take it out of Obscura.',
                    style: TextStyle(
                        fontSize: 13, color: ObscuraColors.of(context).muted)),
                const SizedBox(height: 12),
                const ManageFolders(),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
