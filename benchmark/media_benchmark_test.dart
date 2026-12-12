import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obscura/services/media_files.dart';
import 'package:obscura/services/vault_crypto.dart';
import 'package:path/path.dart' as p;

void main() {
  test('measure a bounded directory scan and an 8 MiB round trip', () async {
    final memory = await Directory.systemTemp.createTemp('obscura-benchmark-');
    addTearDown(() => memory.delete(recursive: true));
    final timer = Stopwatch();
    for (var id = 0; id < 1000; id++) {
      await File(p.join(memory.path, '$id.png')).writeAsBytes([1, 2, 3]);
    }
    const media = MediaFiles();
    timer.start();
    final scan = await media.scan(memory.path, legacy: false);
    timer.stop();
    expect(scan.originals.length, 1000);
    // These measurements are exchanged only during this opt-in synthetic run.
    stdout.writeln('Scan of 1,000 files took ${timer.elapsedMilliseconds} ms.');
    final file = File(p.join(memory.path, 'large.png'));
    final input = List<int>.filled(8 * 1024 * 1024, 100);
    await file.writeAsBytes(input);
    final key = VaultCrypto.randomBytes(32);
    timer
      ..reset()
      ..start();
    await media.transform(memory.path, file, key, '', encrypt: true);
    await media.transform(memory.path, file, key, '', encrypt: false);
    timer.stop();
    expect(await file.readAsBytes(), input);
    stdout.writeln(
      '8 MiB encrypt and decrypt took ${timer.elapsedMilliseconds} ms.',
    );
  });
}
