import 'dart:async';
import 'dart:io';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:obscura/Components/folder_record.dart';
import 'package:obscura/Components/folder_dialogs.dart';
import 'package:obscura/Components/full_screen_gallery.dart';
import 'package:obscura/Components/password_field.dart';
import 'package:obscura/Database/database_helper.dart';
import 'package:obscura/Helpers/auth_service.dart';
import 'package:obscura/myapp.dart';
import 'package:obscura/services/folders.dart';
import 'package:obscura/services/media_files.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fixture.dart';

class WidgetDatabase extends DatabaseHelper {
  WidgetDatabase(this.records);
  List<FolderRecord> records;

  @override
  Future<List<FolderRecord>> folders({bool includeHidden = false}) async =>
      records.where((r) => includeHidden || !r.hidden).toList();

  @override
  Future<FolderRecord?> folder(int id) async =>
      records.where((r) => r.id == id).firstOrNull;

  @override
  Future<FolderRecord> update(
    FolderRecord expected, {
    bool? hidden,
    String? envelope,
    String? bookmark,
    String? path,
  }) async {
    final next = FolderRecord(
      id: expected.id,
      folderPath: expected.folderPath,
      hidden: hidden ?? expected.hidden,
      keyEnvelope: envelope ?? expected.keyEnvelope,
      revision: expected.revision + 1,
    );
    records = [
      for (final r in records)
        if (r.id == expected.id) next else r,
    ];
    return next;
  }
}

class WidgetMedia extends MediaFiles {
  WidgetMedia(this.bytes);
  final Uint8List bytes;
  final originals = [File('/Obscura/Album/test.png')];
  final encryptedFiles = [File('/Obscura/Album/locked.png')];

  @override
  Future<MediaScan> scan(String root, {required bool legacy}) async =>
      MediaScan(originals, encryptedFiles);

  @override
  Future<Uint8List> thumbnail(String root, File file) async => bytes;

  @override
  Future<Uint8List> preview(
    String root,
    File file,
    Uint8List? key,
    String legacyKey,
  ) async => bytes;

  @override
  Future<Uint8List> readOriginal(String root, File file) async => bytes;
}

class TrackingMedia extends WidgetMedia {
  TrackingMedia(super.bytes);
  final events = <String>[];

  @override
  Future<void> transform(
    String root,
    File file,
    Uint8List? key,
    String legacyKey, {
    required bool encrypt,
    bool migrate = false,
    bool Function()? cancelled,
  }) async {
    expect(key, isNotNull);
    events.add(encrypt ? 'encrypt' : 'decrypt');
    if (encrypt) {
      originals.remove(file);
      encryptedFiles.add(file);
    } else {
      encryptedFiles.remove(file);
      originals.add(file);
    }
  }

  @override
  Future<PngConversion> convertCopies(
    String root, {
    bool Function()? cancelled,
    bool legacy = false,
  }) async {
    events.add('convert');
    return const PngConversion(created: 1);
  }
}

class ImportFolders extends Folders {
  ImportFolders(this.mockDatabase)
    : super(database: mockDatabase, keys: MemoryKeys());
  final WidgetDatabase mockDatabase;

  @override
  Future<FolderRecord?> findImport(String path) async => null;

  @override
  Future<FolderRecord> import(
    String path,
    String password, {
    String? selectedBookmark,
  }) async {
    final record = FolderRecord(id: 10, folderPath: path);
    mockDatabase.records = [record];
    return record;
  }
}

class BrokenScan extends WidgetMedia {
  BrokenScan(super.bytes);

  @override
  Future<MediaScan> scan(String root, {required bool legacy}) async =>
      throw const FileSystemException('Synthetic folder access failure.');
}

class FailedStartupAuth extends WidgetAuth {
  FailedStartupAuth() : super(false);
  bool fail = true;

  @override
  Future<bool> isEnabled() async {
    if (fail) throw StateError('Synthetic secure storage failure.');
    return super.isEnabled();
  }
}

class DelayedScan extends WidgetMedia {
  DelayedScan(super.bytes);
  final first = Completer<MediaScan>();

  @override
  Future<MediaScan> scan(String root, {required bool legacy}) {
    if (root.endsWith('Album')) return first.future;
    return Future.value(const MediaScan([], []));
  }
}

class WidgetAuth extends AuthService {
  WidgetAuth(this.enabled);
  bool enabled;
  @override
  Future<bool> isEnabled() async => enabled;
  @override
  Future<bool> authenticateSystem() async => true;
  @override
  Future<bool> enroll(String newPassword) async {
    if (newPassword.length < 8) return false;
    enabled = true;
    return true;
  }

  @override
  Future<bool> disable(String currentPassword) async {
    if (currentPassword != 'fixture passcode') return false;
    enabled = false;
    return true;
  }

  @override
  Future<bool> verify(String code) async => code == 'fixture passcode';
}

void main() {
  final bytes = img.encodePng(img.Image(width: 16, height: 12));
  final album = FolderRecord(
    id: 1,
    folderPath: File('/Obscura/Album').absolute.path,
  );
  final other = FolderRecord(
    id: 2,
    folderPath: File('/Obscura/Other').absolute.path,
  );

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    themeNotifier.value = ThemeMode.light;
  });

  Widget app({List<FolderRecord> records = const [], bool locked = false}) =>
      MyApp(
        folders: Folders(database: WidgetDatabase(records), keys: MemoryKeys()),
        auth: WidgetAuth(locked),
        media: WidgetMedia(bytes),
      );

  testWidgets('empty startup, folder management and theme persistence', (
    tester,
  ) async {
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(find.text('Obscura Gallery'), findsOneWidget);
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage Imported Folders'));
    await tester.pumpAndSettle();
    expect(find.text('No imported folders'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Appearance'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(
      (await SharedPreferences.getInstance()).getBool('dark_mode'),
      isTrue,
    );
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpWidget(app());
    await tester.pumpAndSettle();
    expect(
      tester.widget<MaterialApp>(find.byType(MaterialApp)).themeMode,
      ThemeMode.dark,
    );
  });

  testWidgets('startup and background lock hide the gallery', (tester) async {
    await tester.pumpWidget(app(locked: true));
    await tester.pumpAndSettle();
    expect(find.text('Obscura is locked'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsNothing);
    await tester.tap(find.text('Use device authentication'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Settings'), findsOneWidget);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pumpAndSettle();
    expect(find.text('Obscura is locked'), findsOneWidget);
    expect(find.byTooltip('Settings'), findsNothing);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets(
    'removal targets the confirmed row and cancellation preserves it',
    (tester) async {
      await tester.pumpWidget(app(records: [album, other]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Album'));
      await tester.pumpAndSettle();
      expect(find.text('Original Images (1)'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove folder').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      expect(find.text('Other'), findsOneWidget);
      await tester.tap(find.byTooltip('Remove folder').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Remove'));
      await tester.pumpAndSettle();
      expect(find.text('Other'), findsNothing);
      expect(find.text('Original Images (1)'), findsOneWidget);
    },
  );

  testWidgets(
    'tab change clears selection and Show opens an encrypted preview',
    (tester) async {
      await tester.pumpWidget(app(records: [album]));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Album'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byType(Image).first);
      await tester.pumpAndSettle();
      expect(find.text('Encrypt 1 image(s)'), findsOneWidget);
      await tester.tap(find.text('Encrypted Images (1)'));
      await tester.pumpAndSettle();
      expect(find.text('Decrypt 1 image(s)'), findsNothing);
      await tester.tap(find.text('Show').last);
      await tester.pumpAndSettle();
      expect(find.byType(FullscreenImageGallery), findsOneWidget);
      expect(find.byType(InteractiveViewer), findsOneWidget);
    },
  );

  testWidgets(
    'gallery handles failures and respects keyboard navigation boundaries',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          home: FullscreenImageGallery(
            images: [File('first.png'), File('second.png')],
            startIndex: 0,
            load: (file) async {
              if (file.path == 'first.png') {
                throw const FormatException('Synthetic decode failure.');
              }
              return bytes;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Could not open this image.'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowLeft);
      await tester.pumpAndSettle();
      expect(find.text('first.png (1/2)'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('second.png (2/2)'), findsOneWidget);
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pumpAndSettle();
      expect(find.text('second.png (2/2)'), findsOneWidget);
    },
  );

  testWidgets('password field toggles visibility and validates empty input', (
    tester,
  ) async {
    final form = GlobalKey<FormState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Form(key: form, child: const PasswordField(allowEmpty: false)),
        ),
      ),
    );
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).obscureText,
      isTrue,
    );
    await tester.tap(find.byTooltip('Show password'));
    await tester.pump();
    expect(
      tester.widget<EditableText>(find.byType(EditableText)).obscureText,
      isFalse,
    );
    expect(form.currentState!.validate(), isFalse);
    await tester.pump();
    expect(find.text('Password required'), findsOneWidget);
  });
  testWidgets('a delayed scan never puts media from one folder into another', (
    tester,
  ) async {
    final media = DelayedScan(bytes);
    await tester.pumpWidget(
      MyApp(
        folders: Folders(
          database: WidgetDatabase([album, other]),
          keys: MemoryKeys(),
        ),
        auth: WidgetAuth(false),
        media: media,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Album'));
    await tester.pump();
    expect(find.text('Loading Images...'), findsOneWidget);
    await tester.tap(find.text('Other'));
    await tester.pump();
    media.first.complete(MediaScan(media.originals, media.encryptedFiles));
    await tester.pumpAndSettle();
    expect(find.text('Original Images (1)'), findsNothing);
    expect(find.text('No images found'), findsOneWidget);
  });

  testWidgets('cancelled folder picker leaves the gallery usable', (
    tester,
  ) async {
    var requests = 0;
    await tester.pumpWidget(
      MyApp(
        folders: Folders(database: WidgetDatabase([]), keys: MemoryKeys()),
        auth: WidgetAuth(false),
        chooseDirectory: () async {
          requests++;
          return null;
        },
      ),
    );
    await tester.pumpAndSettle();
    for (var i = 0; i < 2; i++) {
      await tester.tap(find.byTooltip('Add folder'));
      await tester.pumpAndSettle();
    }
    expect(requests, 2);
    expect(find.text('Import a folder to get started'), findsOneWidget);
  });

  testWidgets('password confirmation mismatch requires correction', (
    tester,
  ) async {
    String? result;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              child: const Text('Enter'),
              onPressed: () async => result = await FolderDialogs.password(
                context,
                'Change password',
                confirm: true,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Enter'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField).first, 'match me');
    await tester.enterText(find.byType(TextFormField).last, 'different');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Passwords do not match.'), findsOneWidget);
    expect(result, isNull);
    await tester.enterText(find.byType(TextFormField).last, 'match me');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(result, 'match me');
  });

  testWidgets('inactivity locks the gallery after the configured interval', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'app_lock_minutes': 1});
    await tester.pumpWidget(app(locked: true));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use device authentication'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Settings'), findsOneWidget);
    await tester.pump(const Duration(minutes: 1));
    await tester.pumpAndSettle();
    expect(find.text('Obscura is locked'), findsOneWidget);
  });

  testWidgets(
    'folder import with PNG copies finishes conversion before showing files',
    (tester) async {
      final media = TrackingMedia(bytes);
      final database = WidgetDatabase([]);
      await tester.pumpWidget(
        MyApp(
          folders: ImportFolders(database),
          auth: WidgetAuth(false),
          media: media,
          chooseDirectory: () async => album.folderPath,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Add folder'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create copies'));
      await tester.pumpAndSettle();
      expect(media.events, ['convert']);
      expect(find.text('Original Images (1)'), findsOneWidget);
      expect(database.records.single.folderPath, album.folderPath);
      await tester.tap(find.byTooltip('Refresh folder'));
      await tester.pumpAndSettle();
      expect(media.events, ['convert']);
      await tester.tap(find.byTooltip('Create PNG copies'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Create copies'));
      await tester.pumpAndSettle();
      expect(media.events, ['convert', 'convert']);
    },
  );

  testWidgets(
    'selection controls route encrypt and decrypt to the correct actions',
    (tester) async {
      final media = TrackingMedia(bytes);
      final keys = MemoryKeys()
        ..values['os:album'] = base64UrlEncode(Uint8List(32));
      final database = WidgetDatabase([
        FolderRecord(
          id: album.id,
          folderPath: album.folderPath,
          keyEnvelope: 'os:album',
        ),
      ]);
      await tester.pumpWidget(
        MyApp(
          folders: Folders(database: database, keys: keys),
          auth: WidgetAuth(false),
          media: media,
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Album'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Select All'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Deselect All'));
      await tester.pumpAndSettle();
      expect(find.text('Encrypt 1 image(s)'), findsNothing);
      await tester.longPress(find.byType(Image).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Encrypt 1 image(s)'));
      await tester.pumpAndSettle();
      expect(media.events, ['encrypt']);
      await tester.tap(find.text('Encrypted Images (2)'));
      await tester.pumpAndSettle();
      await tester.longPress(find.byIcon(Icons.lock_outline).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Decrypt 1 image(s)'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Decrypt'));
      await tester.pumpAndSettle();
      expect(media.events, ['encrypt', 'decrypt']);
      expect(find.text('Original Images (1)'), findsOneWidget);
    },
  );

  testWidgets('application lock can be enrolled from settings', (tester) async {
    final auth = WidgetAuth(false);
    await tester.pumpWidget(
      MyApp(
        folders: Folders(database: WidgetDatabase([]), keys: MemoryKeys()),
        auth: auth,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Application lock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enable application lock'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byType(TextFormField).first,
      'a passcode for testing',
    );
    await tester.enterText(
      find.byType(TextFormField).last,
      'a passcode for testing',
    );
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(find.text('Obscura is locked'), findsOneWidget);
    expect(auth.enabled, isTrue);
  });

  testWidgets('manager edits and removal are reflected upon return to Home', (
    tester,
  ) async {
    final database = WidgetDatabase([album]);
    await tester.pumpWidget(
      MyApp(
        folders: Folders(database: database, keys: MemoryKeys()),
        auth: WidgetAuth(false),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Manage Imported Folders'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Album'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(database.records.single.revision, 1);
    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Remove'));
    await tester.pumpAndSettle();
    expect(find.text('No imported folders'), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Album'), findsNothing);
  });
  testWidgets('storage failure during startup keeps Home hidden until retry', (
    tester,
  ) async {
    final auth = FailedStartupAuth();
    await tester.pumpWidget(
      MyApp(
        folders: Folders(database: WidgetDatabase([]), keys: MemoryKeys()),
        auth: auth,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.byTooltip('Settings'), findsNothing);
    auth.fail = false;
    await tester.tap(find.text('Could not read application lock. Retry'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Settings'), findsOneWidget);
  });

  testWidgets('lock settings persist and disabling requires the passcode', (
    tester,
  ) async {
    final auth = WidgetAuth(true);
    await tester.pumpWidget(
      MyApp(
        folders: Folders(database: WidgetDatabase([]), keys: MemoryKeys()),
        auth: auth,
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Enter passcode'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'fixture passcode');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Application lock'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Lock when the app loses focus'));
    await tester.pumpAndSettle();
    await tester.tap(find.byType(DropdownButton<int>));
    await tester.pumpAndSettle();
    await tester.tap(find.text('15 min').last);
    await tester.pumpAndSettle();
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getBool('app_lock_background'), isFalse);
    expect(prefs.getInt('app_lock_minutes'), 15);
    await tester.tap(find.text('Disable application lock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'invalid passcode');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(auth.enabled, isTrue);
    await tester.tap(find.text('Disable application lock'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextFormField), 'fixture passcode');
    await tester.tap(find.text('Continue'));
    await tester.pumpAndSettle();
    expect(auth.enabled, isFalse);
  });

  testWidgets('read and picker errors restore usable controls', (tester) async {
    await tester.pumpWidget(
      MyApp(
        folders: Folders(database: WidgetDatabase([album]), keys: MemoryKeys()),
        auth: WidgetAuth(false),
        media: BrokenScan(bytes),
        chooseDirectory: () async =>
            throw const FileSystemException('Synthetic picker error.'),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Album'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Could not read the selected folder.'),
      findsOneWidget,
    );
    await tester.tap(find.byTooltip('Add folder'));
    await tester.pumpAndSettle();
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.text('The operation could not be completed.'), findsOneWidget);
    expect(
      tester
          .widget<IconButton>(
            find.widgetWithIcon(IconButton, Icons.replay_rounded),
          )
          .onPressed,
      isNotNull,
    );
  });
}
