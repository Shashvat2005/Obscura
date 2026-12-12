import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;

class MacImageCodec {
  const MacImageCodec();
  static const _channel = MethodChannel('obscura/mac_image_codec');

  bool supports(String path) =>
      Platform.isMacOS &&
      {'.heic', '.heif'}.contains(p.extension(path).toLowerCase());

  bool _isHeif(Uint8List bytes) {
    if (bytes.length < 16 ||
        String.fromCharCodes(bytes.sublist(4, 8)) != 'ftyp') {
      return false;
    }
    final typeBoxLength = ByteData.sublistView(bytes).getUint32(0);
    final end = typeBoxLength.clamp(0, bytes.length).clamp(0, 256);
    const brands = {
      'heic',
      'heix',
      'hevc',
      'hevx',
      'heis',
      'heim',
      'hevm',
      'hevs',
      'mif1',
      'msf1',
    };
    for (var offset = 8; offset + 4 <= end; offset += 4) {
      if (offset != 12 &&
          brands.contains(
            String.fromCharCodes(bytes.sublist(offset, offset + 4)),
          )) {
        return true;
      }
    }
    return false;
  }

  bool canDecode(Uint8List bytes) => Platform.isMacOS && _isHeif(bytes);

  /// Converts an HEIF image in memory. Full-size conversion only accepts stills.
  Future<Uint8List?> png(Uint8List bytes, {int? maxSide}) => _channel
      .invokeMethod<Uint8List>('png', {'bytes': bytes, 'maxSide': maxSide});
}
