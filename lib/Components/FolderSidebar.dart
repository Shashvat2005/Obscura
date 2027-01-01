import 'dart:io';

import 'package:flutter/material.dart';
import 'package:obscura/myapp.dart';
import 'package:obscura/theme.dart';

/// Left pane: the imported folders, plus the way into settings.
class FolderSidebar extends StatelessWidget {
  final List<String> paths;
  final String selectedPath;
  final bool Function(int index) hasPassword;
  final ValueChanged<int> onOpen;
  final VoidCallback onAdd;
  final VoidCallback onSettings;

  const FolderSidebar({
    super.key,
    required this.paths,
    required this.selectedPath,
    required this.hasPassword,
    required this.onOpen,
    required this.onAdd,
    required this.onSettings,
  });

  @override
  Widget build(BuildContext context) {
    final extra = ObscuraColors.of(context);
    return Container(
      width: 248,
      decoration: BoxDecoration(
        color: extra.sidebar,
        border: Border(right: BorderSide(color: extra.line)),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 18, 10, 10),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Folders',
                        style: TextStyle(
                            fontSize: 15, fontWeight: FontWeight.w600)),
                  ),
                  IconButton(
                    icon: const Icon(Icons.add, size: 20),
                    onPressed: onAdd,
                    tooltip: 'Add folder',
                  ),
                ],
              ),
            ),
            Expanded(
              child: paths.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 20),
                      child: Text('Folders you add appear here.',
                          style: TextStyle(fontSize: 13, color: extra.muted)),
                    )
                  : ListView.builder(
                      padding: const EdgeInsets.symmetric(horizontal: 10),
                      itemCount: paths.length,
                      itemBuilder: (context, i) => _row(context, i),
                    ),
            ),
            const Divider(),
            Padding(
              padding: const EdgeInsets.fromLTRB(10, 10, 10, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _SidebarItem(
                    icon: Icons.settings_outlined,
                    label: 'Settings',
                    onTap: onSettings,
                  ),
                  const SizedBox(height: 8),
                  const ThemeSwitch(),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _row(BuildContext context, int i) {
    final path = paths[i];
    return Tooltip(
      message: path,
      child: _SidebarItem(
        icon: path == selectedPath ? Icons.folder_open : Icons.folder_outlined,
        label: path.split(Platform.pathSeparator).last,
        selected: path == selectedPath,
        trailing: hasPassword(i)
            ? Icon(Icons.key,
                size: 14,
                semanticLabel: 'Has a password',
                color: ObscuraColors.of(context).muted)
            : null,
        onTap: () => onOpen(i),
      ),
    );
  }
}

class _SidebarItem extends StatelessWidget {
  final IconData icon;
  final String label;
  final bool selected;
  final Widget? trailing;
  final VoidCallback onTap;

  const _SidebarItem({
    required this.icon,
    required this.label,
    required this.onTap,
    this.selected = false,
    this.trailing,
  });

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final extra = ObscuraColors.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: 2),
      child: Material(
        color: selected ? extra.selected : Colors.transparent,
        borderRadius: BorderRadius.circular(8),
        child: InkWell(
          borderRadius: BorderRadius.circular(8),
          hoverColor: selected ? Colors.transparent : extra.hover,
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            child: Row(
              children: [
                Icon(icon,
                    size: 18, color: selected ? scheme.primary : extra.muted),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight:
                            selected ? FontWeight.w600 : FontWeight.w400),
                  ),
                ),
                if (trailing != null) trailing!,
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Light / Dark choice. The pick is saved and used the next time too.
class ThemeSwitch extends StatelessWidget {
  const ThemeSwitch({super.key});

  @override
  Widget build(BuildContext context) {
    final extra = ObscuraColors.of(context);
    final dark = Theme.of(context).brightness == Brightness.dark;
    return SegmentedButton<bool>(
      showSelectedIcon: false,
      style: SegmentedButton.styleFrom(
        textStyle: Theme.of(context)
            .textTheme
            .labelLarge!
            .copyWith(fontSize: 13, fontWeight: FontWeight.w600),
        foregroundColor: extra.muted,
        selectedBackgroundColor: extra.selected,
        selectedForegroundColor: Theme.of(context).colorScheme.onSurface,
        side: BorderSide(color: extra.line),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
      ),
      segments: const [
        ButtonSegment(
            value: false,
            icon: Icon(Icons.light_mode_outlined, size: 16),
            label: Text('Light')),
        ButtonSegment(
            value: true,
            icon: Icon(Icons.dark_mode_outlined, size: 16),
            label: Text('Dark')),
      ],
      selected: {dark},
      onSelectionChanged: (v) => setDarkModeEnabled(v.first),
    );
  }
}
