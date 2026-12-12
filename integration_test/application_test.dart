import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:integration_test/integration_test.dart';
import 'package:obscura/Helpers/auth_service.dart';
import 'package:obscura/myapp.dart';
import 'package:obscura/services/media_files.dart';
import 'package:obscura/services/folders.dart';
import 'package:obscura/services/vault_crypto.dart';
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

import '../test/support/fixture.dart';

Future<void> _until(WidgetTester tester, Finder finder) async {
  final limit = Stopwatch()..start();
  while (finder.evaluate().isEmpty) {
    if (limit.elapsed > const Duration(seconds: 10)) {
      fail('Timed out waiting for $finder.');
    }
    await tester.pump(const Duration(milliseconds: 16));
  }
  await tester.pump(const Duration(milliseconds: 320));
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  binding.defaultTestTimeout = const Timeout(Duration(seconds: 45));

  testWidgets(
    'macOS native bookmark and HEIC conversion survive reopening an encrypted image',
    (_) async {
      if (!Platform.isMacOS) return;
      final fixture = await Fixture.create();
      addTearDown(fixture.dispose);
      final album = await fixture.directory('Native macOS test album');
      final folders = Folders(database: fixture.database, keys: fixture.keys);
      // Generated from the synthetic 8-by-6 test PNG using macOS sips.
      final input = base64Decode(
        'AAAAJGZ0eXBoZWljAAAAAG1pZjFNaVBybWlhZk1pSEJoZWljAAABhm1ldGEAAAAAAAAAIWhk'
        'bHIAAAAAAAAAAHBpY3QAAAAAAAAAAAAAAAAAAAAAJGRpbmYAAAAcZHJlZgAAAAAAAAABAAAA'
        'DHVybCAAAAABAAAADnBpdG0AAAAAAAEAAAAjaWluZgAAAAAAAQAAABVpbmZlAgAAAAABAABo'
        'dmMxAAAAAOZpcHJwAAAAxWlwY28AAAATY29scm5jbHgAAgACAAaAAAAADGNsbGkAywBAAAAA'
        'FGlzcGUAAAAAAAAACAAAAAYAAAAJaXJvdAAAAAAQcGl4aQAAAAADCAgIAAAAcWh2Y0MBA3AA'
        'AACwAAAAAAAe8AD8/fj4AAALA6AAAQAXQAEMAf//A3AAAAMAsAAAAwAAAwAecCShAAEAI0IB'
        'AQNwAAADALAAAAMAAAMAHqAUIEHAmw9iHuRZVNwICBgCogABAAlEAcBhcshEU2QAAAAZaXBt'
        'YQAAAAAAAAABAAEGgQIDBYaEAAAAHmlsb2MAAAAARAAAAQABAAAAAQAAAboAAACIAAAAAW1k'
        'YXQAAAAAAAAAmAAAAIQoAa+j64APp+A0cIAFwuF2eYMBWHc4ZX1iUk/amLXf9eUsyvZghTls'
        'nVZOnK6ygwr3I4hMcUUuJnf8T9W6CB7vHkCmYx/LceoUUgL38jeaIBoHofSrkMjj2VXOPcGK'
        'vawnX5u63H/4df//kX/JpwIhn6AbBOgr/8cP/73B/6VSS1pTKYA=',
      );
      final photo = await File(
        p.join(album.path, 'photo.HEIC'),
      ).writeAsBytes(input);
      final folder = await folders.import(album.path, 'fixture password');
      expect(folder.bookmark, isNotEmpty);
      const media = MediaFiles();
      await folders.withDirectory(folder, (root) async {
        final scan = await media.scan(root, legacy: false);
        expect(scan.originals.length, 1);
        final converted = await media.convertCopies(root);
        expect(converted.created, 1);
        final png = File(p.join(root, 'photo.heic.copy.png'));
        expect(img.decodePng(await png.readAsBytes())?.height, 6);
        expect(await photo.readAsBytes(), input);
        final access = (await folders.authorize(
          folder.id,
          () async => 'fixture password',
        ))!;
        await media.transform(root, photo, access.key, '', encrypt: true);
      });
      await fixture.database.close();
      final reopened = (await folders.authorize(
        folder.id,
        () async => 'fixture password',
      ))!;
      await folders.withDirectory(reopened.record, (root) async {
        final scan = await media.scan(root, legacy: false);
        expect(scan.encrypted.length, 1);
        final sealed = await scan.encrypted.single.readAsBytes();
        final preview = await media.imageForDisplay(
          root,
          scan.encrypted.single,
          encrypted: true,
          key: reopened.key,
        );
        expect(img.decodePng(preview)?.width, 8);
        expect(await scan.encrypted.single.readAsBytes(), sealed);
        expect(
          await media.preview(root, scan.encrypted.single, reopened.key, ''),
          input,
        );
      });
    },
  );

  testWidgets('desktop vault survives database reopen and password rotation', (
    _,
  ) async {
    final fixture = await Fixture.create();
    addTearDown(fixture.dispose);
    final dir = await fixture.directory('Integration album');
    final folders = fixture.folders;
    const media = MediaFiles();
    final input = img.encodeJpg(img.Image(width: 16, height: 16));
    final photo = await File(p.join(dir.path, 'photo.jpg')).writeAsBytes(input);
    final folder = await folders.import(dir.path, 'first password');
    final first = (await folders.authorize(
      folder.id,
      () async => 'first password',
    ))!;
    await media.transform(dir.path, photo, first.key, '', encrypt: true);
    final encrypted = await photo.readAsBytes();
    await fixture.database.close();
    final reopened = (await folders.authorize(
      folder.id,
      () async => 'first password',
    ))!;
    await folders.changePassword(reopened, 'second password');
    expect(await photo.readAsBytes(), encrypted);
    expect(
      await folders.authorize(folder.id, () async => 'first password'),
      isNull,
    );
    final rotated = (await folders.authorize(
      folder.id,
      () async => 'second password',
    ))!;
    expect(await media.preview(dir.path, photo, rotated.key, ''), input);
    await media.transform(dir.path, photo, rotated.key, '', encrypt: false);
    expect(await photo.readAsBytes(), input);
  });

  testWidgets(
    'import, select, encrypt, preview and restore through the desktop UI',
    (tester) async {
      binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      SharedPreferences.setMockInitialValues({});
      final fixture = await Fixture.create();
      addTearDown(fixture.dispose);
      final album = await fixture.directory('Integration gallery');
      final input = img.encodeJpg(img.Image(width: 8, height: 8));
      final image = await File(
        p.join(album.path, 'test photo.jpg'),
      ).writeAsBytes(input);
      await tester.pumpWidget(
        MyApp(
          folders: fixture.folders,
          auth: AuthService(storage: fixture.keys),
          chooseDirectory: () async => album.path,
        ),
      );
      final add = find.byTooltip('Add folder');
      await _until(tester, add);
      await tester.tap(add);
      final continueButton = find.text('Continue');
      await _until(tester, continueButton);
      await tester.tap(continueButton);
      final skipConversion = find.text('Skip copies');
      await _until(tester, skipConversion);
      await tester.tap(skipConversion);
      final originalTab = find.text('Original Images (1)');
      await _until(tester, originalTab);
      final thumbnail = find.byType(Image);
      await _until(tester, thumbnail);
      await tester.longPress(thumbnail.first);
      final encrypt = find.text('Encrypt 1 image(s)');
      await _until(tester, encrypt);
      await tester.tap(encrypt);
      final encryptedTab = find.text('Encrypted Images (1)');
      await _until(tester, encryptedTab);
      expect(VaultCrypto.hasMagic(await image.readAsBytes()), isTrue);
      await tester.tap(encryptedTab);
      final encryptedCard = find.byIcon(Icons.lock_outline);
      await _until(tester, encryptedCard);
      await tester.tap(encryptedCard.last);
      await _until(
        tester,
        find.byWidgetPredicate(
          (widget) => widget is RawImage && widget.image != null,
        ),
      );
      await tester.tap(find.byIcon(Icons.close));
      await tester.pump(const Duration(milliseconds: 320));
      final card = find.byIcon(Icons.lock_outline);
      await _until(tester, card);
      await tester.longPress(card.last);
      final decrypt = find.text('Decrypt 1 image(s)');
      await _until(tester, decrypt);
      await tester.tap(decrypt);
      final confirm = find.text('Decrypt');
      await _until(tester, confirm);
      await tester.tap(confirm);
      await _until(tester, originalTab);
      expect(await image.readAsBytes(), input);
      await tester.tap(find.byTooltip('Create PNG copies'));
      final create = find.text('Create copies');
      await _until(tester, create);
      await tester.tap(create);
      await _until(tester, find.text('Original Images (2)'));
      final png = File(p.join(album.path, 'test photo.jpg.copy.png'));
      expect(img.decodePng(await png.readAsBytes())?.width, 8);
      expect(await image.readAsBytes(), input);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
