import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show KeyDownEvent, LogicalKeyboardKey;
import 'package:path/path.dart' as p;

import '../services/bookmarks.dart';

class FullscreenImageGallery extends StatefulWidget {
  final List<File> images;
  final int startIndex;
  final Future<Uint8List> Function(File) load;

  const FullscreenImageGallery({
    super.key,
    required this.images,
    required this.startIndex,
    required this.load,
  });

  @override
  State<FullscreenImageGallery> createState() => _FullscreenImageGalleryState();
}

class _FullscreenImageGalleryState extends State<FullscreenImageGallery> {
  late int index;
  late Future<Uint8List> _image;
  Future<void> _queue = Future.value();
  int _request = 0;
  final FocusNode _focusNode = FocusNode();
  MemoryImage? _imageProvider;

  @override
  void initState() {
    super.initState();
    index = widget.images.isEmpty
        ? 0
        : widget.startIndex.clamp(0, widget.images.length - 1);
    if (widget.images.isNotEmpty) _image = _load(index);
  }

  @override
  void dispose() {
    _focusNode.dispose();
    _evict();
    super.dispose();
  }

  Future<Uint8List> _load(int requested) {
    final version = ++_request;
    final result = _queue.then((_) {
      if (!mounted || version != _request) {
        throw StateError('Image selection changed.');
      }
      return widget.load(widget.images[requested]);
    });
    _queue = result.then<void>((_) {}, onError: (Object _, StackTrace _) {});
    return result;
  }

  void _evict() {
    final image = _imageProvider;
    if (image != null) unawaited(image.evict());
    _imageProvider = null;
  }

  void _goTo(int newIndex) {
    if (newIndex < 0 || newIndex >= widget.images.length || newIndex == index) {
      return;
    }
    _evict();
    setState(() {
      index = newIndex;
      _image = _load(index);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (widget.images.isEmpty) {
      return Scaffold(
        appBar: AppBar(title: const Text('No images')),
        body: const Center(child: Text('No images to display')),
      );
    }
    final file = widget.images[index];
    return Scaffold(
      appBar: AppBar(
        title: Text(
          '${p.basename(file.path)} (${index + 1}/${widget.images.length})',
        ),
        leading: IconButton(
          icon: const Icon(Icons.close),
          onPressed: () => Navigator.of(context).pop(),
        ),
      ),

      body: KeyboardListener(
        focusNode: _focusNode,
        autofocus: true,
        onKeyEvent: (ev) {
          if (ev is KeyDownEvent) {
            if (ev.logicalKey == LogicalKeyboardKey.arrowLeft) _goTo(index - 1);
            if (ev.logicalKey == LogicalKeyboardKey.arrowRight) {
              _goTo(index + 1);
            }
          }
        },
        child: Stack(
          children: [
            Center(
              child: FutureBuilder<Uint8List>(
                key: ValueKey(index),
                future: _image,
                builder: (context, snap) {
                  if (snap.connectionState == ConnectionState.waiting) {
                    return const SizedBox(
                      height: 80,
                      width: 80,
                      child: Center(child: CircularProgressIndicator()),
                    );
                  }
                  if (snap.hasError) {
                    return Padding(
                      padding: const EdgeInsets.all(16),
                      child: Text(
                        snap.error is FolderBookmarkException
                            ? 'macOS folder access is unavailable. Re-select it using Add folder.'
                            : 'Could not open this image.',
                      ),
                    );
                  }
                  final bytes = snap.data!;
                  // Use LayoutBuilder + SizedBox + FittedBox inside InteractiveViewer
                  // so the image fills the viewport and zoom/pan behaves correctly.
                  return LayoutBuilder(
                    builder: (context, constraints) {
                      return InteractiveViewer(
                        panEnabled: true,
                        scaleEnabled: true,
                        minScale: 1.0,
                        maxScale: 8.0,
                        boundaryMargin: const EdgeInsets.all(80),
                        child: SizedBox(
                          width: constraints.maxWidth,
                          height: constraints.maxHeight,
                          child: FittedBox(
                            fit: BoxFit.contain,
                            alignment: Alignment.center,
                            child: Image(
                              image: _imageProvider ??= MemoryImage(bytes),
                              errorBuilder: (_, _, _) =>
                                  const Text('Cannot render image.'),
                            ),
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            // Left / Right buttons
            Positioned(
              left: 8,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton(
                  iconSize: 48,
                  color: Colors.white70,
                  icon: const Icon(Icons.chevron_left),
                  onPressed: index > 0 ? () => _goTo(index - 1) : null,
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 0,
              bottom: 0,
              child: Center(
                child: IconButton(
                  iconSize: 48,
                  color: Colors.white70,
                  icon: const Icon(Icons.chevron_right),
                  onPressed: index < widget.images.length - 1
                      ? () => _goTo(index + 1)
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
