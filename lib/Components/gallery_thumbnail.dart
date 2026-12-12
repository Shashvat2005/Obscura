import 'dart:typed_data';

import 'package:flutter/material.dart';

class GalleryThumbnail extends StatefulWidget {
  const GalleryThumbnail({super.key, required this.read});
  final Future<Uint8List> Function() read;

  @override
  State<GalleryThumbnail> createState() => _GalleryThumbnailState();
}

class _GalleryThumbnailState extends State<GalleryThumbnail> {
  late final Future<Uint8List> _bytes = widget.read();

  @override
  Widget build(BuildContext context) => FutureBuilder<Uint8List>(
    future: _bytes,
    builder: (context, snapshot) {
      if (snapshot.hasError) {
        return const Center(child: Icon(Icons.broken_image_outlined));
      }
      if (!snapshot.hasData) {
        return const Center(child: Icon(Icons.image_outlined));
      }
      return Image.memory(
        snapshot.data!,
        cacheWidth: 320,
        width: double.infinity,
        height: double.infinity,
        fit: BoxFit.cover,
        errorBuilder: (_, _, _) =>
            const Center(child: Icon(Icons.broken_image_outlined)),
      );
    },
  );
}
