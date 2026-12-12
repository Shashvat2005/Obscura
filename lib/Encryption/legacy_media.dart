import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:image/image.dart' as img;

/// Reads media scrambled by Obscura v1. The marker is only a hint.
class JumblePixels {
  static const reservedCount = 1;
  // marker for encrypted image
  static const markerRE = 123;
  static const markerGE = 45;
  static const markerBE = 67;
  // marker for decrypted image
  static const markerRD = 98;
  static const markerGD = 15;
  static const markerBD = 76;

  static const maxPixels = 32 * 1024 * 1024;

  img.Image? _decode(Uint8List bytes) {
    if (bytes.length < 8 || bytes[0] != 0x89 || bytes[1] != 0x50) return null;
    final decoder = img.PngDecoder();
    final info = decoder.startDecode(bytes);
    if (info == null || info.width * info.height > maxPixels) return null;
    return decoder.decodeFrame(0);
  }

  bool _marked(img.Image? image) {
    if (image == null || image.width * image.height <= reservedCount) {
      return false;
    }
    final pixel = image.getPixel(0, 0);
    return pixel.r == markerRE && pixel.g == markerGE && pixel.b == markerBE;
  }

  bool isJumbled(Uint8List bytes) => _marked(_decode(bytes));

  int _seedFromKey(String key) {
    final h = crypto.sha256.convert(utf8.encode(key)).bytes;
    final bd = ByteData.sublistView(Uint8List.fromList(h));
    // big-endian uint32 -> deterministic positive seed
    return bd.getUint32(0, Endian.big);
  }

  Uint32List _generatePermutation(int n, int seed) {
    final rnd = Random(seed);
    final perm = Uint32List(n);
    for (var i = 0; i < n; i++) {
      perm[i] = i;
    }
    for (int i = n - 1; i > 0; i--) {
      final j = rnd.nextInt(i + 1);
      final tmp = perm[i];
      perm[i] = perm[j];
      perm[j] = tmp;
    }
    return perm;
  }

  int _packPixel(img.Pixel pixel) {
    return ((pixel.a.toInt() & 0xff) << 24) |
        ((pixel.r.toInt() & 0xff) << 16) |
        ((pixel.g.toInt() & 0xff) << 8) |
        (pixel.b.toInt() & 0xff);
  }

  List<int> _unpackPixelInt(int val) {
    final a = (val >> 24) & 0xFF;
    final r = (val >> 16) & 0xFF;
    final g = (val >> 8) & 0xFF;
    final b = val & 0xFF;
    return [r, g, b, a]; // order matches setPixelRgba(r,g,b,a)
  }

  Uint8List unjumbleImageToBytes(Uint8List bytes, String key) {
    final image = _decode(bytes);
    if (!_marked(image)) {
      throw const FormatException('Legacy image marker missing.');
    }

    final w = image!.width;
    final h = image.height;
    final n = w * h;

    // Read pixels into linear array
    final shuffled = Uint32List(n);
    int idx = 0;
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        shuffled[idx++] = _packPixel(image.getPixel(x, y));
      }
    }

    // Build inverse permutation (matching jumbleImage: permute indices >= reservedCount)
    final m = n - reservedCount;
    final perm = _generatePermutation(m, _seedFromKey(key));
    final orig = Uint32List(n);
    // Recover original pixels: orig[reservedCount + perm[j]] = shuffled[reservedCount + j]
    for (int j = 0; j < m; j++) {
      final targetIndex = reservedCount + perm[j];
      final sourceIndex = reservedCount + j;
      orig[targetIndex] = shuffled[sourceIndex];
    }

    // Create output image from orig pixels (do not modify input file)
    idx = 0;
    final out = img.Image(
      width: w,
      height: h,
      numChannels: image.numChannels.clamp(3, 4),
    );
    for (int y = 0; y < h; y++) {
      for (int x = 0; x < w; x++) {
        final channels = _unpackPixelInt(orig[idx++]);
        out.setPixelRgba(
          x,
          y,
          channels[0],
          channels[1],
          channels[2],
          channels[3],
        );
      }
    }

    // Optionally overwrite reserved marker in returned image to indicate "decrypted view"
    out.setPixelRgba(0, 0, markerRD, markerGD, markerBD, 255);

    // Encode to PNG bytes and return (no disk IO)
    final png = img.encodePng(out);
    return png;
  }
}
