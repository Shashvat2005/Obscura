import 'dart:io';

import 'package:flutter/material.dart';
import 'package:obscura/theme.dart';

/// The image a tile paints. Evict this one after a file changes on disk, or the
/// old picture stays visible.
ImageProvider thumbnailFor(File file) =>
    ResizeImage(FileImage(file), width: 480);

/// One thumbnail. Click opens it; the corner circle (shown on hover, or always
/// while selecting) picks it instead.
class ImageTile extends StatefulWidget {
  final File file;
  final bool locked;
  final bool selecting;
  final bool selected;
  final VoidCallback onOpen;
  final VoidCallback onToggle;

  const ImageTile({
    super.key,
    required this.file,
    required this.locked,
    required this.selecting,
    required this.selected,
    required this.onOpen,
    required this.onToggle,
  });

  @override
  State<ImageTile> createState() => _ImageTileState();
}

class _ImageTileState extends State<ImageTile> {
  bool _active = false; // hovered or focused

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final extra = ObscuraColors.of(context);
    final name = widget.file.path.split(Platform.pathSeparator).last;
    final showPick = widget.selecting || _active;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          child: MouseRegion(
            onEnter: (_) => setState(() => _active = true),
            onExit: (_) => setState(() => _active = false),
            child: Container(
              foregroundDecoration: BoxDecoration(
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color:
                      widget.selected || _active ? scheme.primary : extra.line,
                  width: widget.selected ? 3 : 1,
                ),
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    ColoredBox(
                      color: extra.hover,
                      child: Image(
                        image: thumbnailFor(widget.file),
                        fit: BoxFit.cover,
                        errorBuilder: (c, e, st) => Icon(
                            Icons.broken_image_outlined,
                            color: extra.muted),
                      ),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: Semantics(
                        button: true,
                        label: widget.selecting ? 'Select $name' : 'Open $name',
                        child: InkWell(
                          onTap: widget.selecting
                              ? widget.onToggle
                              : widget.onOpen,
                          onLongPress:
                              widget.selecting ? null : widget.onToggle,
                          onFocusChange: (f) => setState(() => _active = f),
                        ),
                      ),
                    ),
                    if (widget.locked)
                      Positioned(
                        left: 8,
                        bottom: 8,
                        child: IgnorePointer(
                            child: _badge(Icons.lock, Colors.white)),
                      ),
                    if (showPick)
                      Positioned(
                        top: 8,
                        right: 8,
                        child: Semantics(
                          button: true,
                          label: 'Select $name',
                          child: GestureDetector(
                            onTap: widget.onToggle,
                            child: widget.selected
                                ? Container(
                                    padding: const EdgeInsets.all(5),
                                    decoration: BoxDecoration(
                                        color: scheme.primary,
                                        shape: BoxShape.circle),
                                    child: Icon(Icons.check,
                                        size: 16, color: scheme.onPrimary),
                                  )
                                : _badge(Icons.circle_outlined, Colors.white),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Text(name,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 12, color: extra.muted)),
      ],
    );
  }

  Widget _badge(IconData icon, Color color) => Container(
        padding: const EdgeInsets.all(5),
        decoration: const BoxDecoration(
            color: Color(0xB3000000), shape: BoxShape.circle),
        child: Icon(icon, size: 16, color: color),
      );
}
