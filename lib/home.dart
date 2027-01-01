import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'package:flutter/foundation.dart' show compute;
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:macos_secure_bookmarks/macos_secure_bookmarks.dart';
import 'package:obscura/Components/PasswordField.dart';
import 'package:obscura/Components/fullScreenImg.dart';
import 'package:obscura/Database/dbHelper.dart';
import 'package:obscura/Encryption/CryptoUtils.dart';
import 'package:file_selector/file_selector.dart';
import 'package:obscura/settings.dart';
import 'package:obscura/theme.dart';
import 'package:obscura/Components/FolderSidebar.dart';
import 'package:obscura/Components/ImageTile.dart';

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

// touch id and windows hello
// think about video encryption

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  final db = DatabaseHelper();
  final jpe = JumblePixels();

  List<String> folderPaths = [];
  List<String> bookmarkList = [];
  List<String> keys = [];
  List<File> originalImages = [];
  List<File> encryptedImages = [];
  List<String> passwords = [];

  String folderName = "";
  String currentKey = "";
  String currentBookmark = "";
  String currentPath = "";

  bool checking = false;
  bool isFolderSelected = false;
  bool isProcessing = false;
  bool isDeleting = false;
  bool isSelecting = false;

  int totalFiles = 0;
  int processedFiles = 0;
  int imgCount = 0;
  int processedImages = 0;

  ReceivePort? _scanRp;
  Isolate? _scanIsolate;
  StreamSubscription? _scanSubscription;
  late TabController _tabController;

  Set<File> selectedImages = <File>{};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this);
    _tabController.addListener(() {
      // Rebuild on tab change to update actions/labels
      setState(() {});
    });
    loadFolder();
    //db.deleteDb();
    //db.deleteAllRecords();
  }

  @override
  void dispose() {
    // clean up any running scanner isolate
    try {
      _scanSubscription?.cancel();
    } catch (_) {}
    try {
      _scanRp?.close();
    } catch (_) {}
    try {
      _scanIsolate?.kill(priority: Isolate.immediate);
    } catch (_) {}
    _tabController.dispose();
    super.dispose();
  }

  void deselectFolder() {
    setState(() {
      isFolderSelected = false;
      currentPath = "";
      currentBookmark = "";
      currentKey = "";
      folderName = "";
      encryptedImages = [];
      originalImages = [];
      imgCount = 0;
      checking = false;
      isSelecting = false;
      selectedImages.clear();
      totalFiles = 0;
      processedFiles = 0;
    });
  }

  void toggleSelection(File image) {
    setState(() {
      if (selectedImages.contains(image)) {
        selectedImages.remove(image);
      } else {
        selectedImages.add(image);
      }

      // Exit selection mode if no images are selected
      if (selectedImages.isEmpty) {
        isSelecting = false;
      }
    });
  }

  void selectAllImages() {
    final images =
        (_tabController.index == 0) ? originalImages : encryptedImages;
    if (images.isEmpty) {
      setState(() => isSelecting = false);
      return;
    }

    final allSelected = images.every((f) => selectedImages.contains(f));
    setState(() {
      if (allSelected) {
        // Deselect the current tab's images
        for (final f in images) {
          selectedImages.remove(f);
        }
      } else {
        // Select all images in current tab
        selectedImages.addAll(images);
        isSelecting = true;
      }
    });
  }

  void clearSelection() {
    setState(() {
      selectedImages.clear();
      isSelecting = false;
    });
  }

  void _onShowImage(File file) async {
    final ok = await _verifyFolderPassword();
    if (!ok) return;

    final images = _tabController.index == 1 ? encryptedImages : originalImages;
    final start = images.indexWhere((f) => f.path == file.path);
    if (start < 0) return;
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => FullscreenImageGallery(
        images: images,
        startIndex: start,
        encrypted: (_tabController.index == 1),
        keyString: currentKey,
        cacheSize: 10,
      ),
      fullscreenDialog: true,
    ));
  }

  String getRandomString(int length) {
    String chars =
        'AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVvWwXxYyZz1234567890';
    Random rnd = Random();
    return String.fromCharCodes(Iterable.generate(
        length, (_) => chars.codeUnitAt(rnd.nextInt(chars.length))));
  }

  Future<void> loadFolder() async {
    print("loadFolder is called");
    final folders = await db.getAllRecords();
    folderPaths.clear();
    bookmarkList.clear();
    keys.clear();
    passwords.clear();

    for (final folder in folders) {
      final folderPath = folder['folderPath'] as String;
      final bookmark = folder['bookmark'] as String?;
      final key = folder['key'] as String?;
      final password = folder['password'] as String?;

      String? finalPath = folderPath;

      if (Platform.isMacOS && bookmark != null && bookmark.isNotEmpty) {
        try {
          final resolved = await SecureBookmarks().resolveBookmark(bookmark);

          if (resolved is Uri) {
            finalPath = resolved.path; // get actual usable path
            //print("Resolved bookmark → $finalPath");
          } else {
            //print("Unexpected type from resolveBookmark: $resolved");
          }
        } catch (e) {
          //print("Failed to resolve bookmark for $folderPath: $e");
        }
      }

      // Always add something (either resolved path or fallback)
      folderPaths.add(finalPath!);
      bookmarkList.add(bookmark ?? "");
      keys.add(key ?? "");
      passwords.add(password ?? "");

      //print("Folder added to list: $finalPath");
    }

    setState(() {}); // ensure UI updates
  }

  Future<void> pickFolder() async {
    print("pickFolder is called");
    bool convertToPng = false;
    try {
      final key = getRandomString(10);

      final String? path = await getDirectoryPath();
      if (path == null) return;

      // Already imported: open it with its saved key. A fresh key here would
      // lock images with a key that is never stored.
      final existing = folderPaths.indexOf(path);
      if (existing >= 0) {
        await loadImagesFromFolder(
            path, bookmarkList[existing], keys[existing]);
        return;
      }

      String bookmark = "";

      if (Platform.isMacOS) {
        bookmark = await SecureBookmarks().bookmark(Directory(path));
      }

      // Password functionalities + convert switch
      final TextEditingController pwdController = TextEditingController();
      final String? entered = await showDialog<String>(
        context: context,
        builder: (ctx) => StatefulBuilder(builder: (ctx2, setStateDialog) {
          return AlertDialog(
            title: Text('Add "${path.split(Platform.pathSeparator).last}"'),
            content: SizedBox(
              width: 380,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                      'Set a password to ask for before locked images are shown or unlocked.'),
                  const SizedBox(height: 14),
                  PasswordField(
                    controller: pwdController,
                    hintText: 'Password (optional)',
                    autofocus: true,
                    onSubmitted: (v) => Navigator.of(ctx).pop(v),
                  ),
                  const SizedBox(height: 10),
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Convert images to PNG',
                        style: TextStyle(fontSize: 14)),
                    subtitle: const Text(
                        'Replaces the original files in this folder.',
                        style: TextStyle(fontSize: 12)),
                    value: convertToPng,
                    onChanged: (v) {
                      setStateDialog(() => convertToPng = v);
                    },
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(ctx).pop(),
                child: const Text('Cancel'),
              ),
              FilledButton(
                onPressed: () => Navigator.of(ctx).pop(pwdController.text),
                child: const Text('Add folder'),
              ),
            ],
          );
        }),
      );
      if (entered == null) return; // cancelled
      String password = entered;
      password = await compute(hashPasswordWrapper, {'password': password});

      // If user requested conversion, check whether conversion is actually needed.
      if (convertToPng) {
        final dir = Directory(path);
        final exts = [
          '.jpg',
          '.jpeg',
          '.png',
          '.gif',
          '.webp',
          '.bmp',
          '.heic'
        ];
        List<File> files;
        try {
          files = dir
              .listSync(recursive: false)
              .whereType<File>()
              .where((f) => exts
                  .any((e) => f.path.toLowerCase().endsWith(e.toLowerCase())))
              .toList()
            ..sort((a, b) => a.path.compareTo(b.path));
        } catch (e) {
          files = [];
        }

        // If there are no convertible files or all are already PNG, skip conversion UI.
        final hasConvertible = files.isNotEmpty;
        final allPng = hasConvertible &&
            files.every((f) => f.path.toLowerCase().endsWith('.png'));
        if (!hasConvertible || allPng) {
          // nothing to convert — proceed with import
          if (mounted) {
            final msg = !hasConvertible
                ? 'No convertible images found — importing folder.'
                : 'All images are already PNG — importing folder.';
            ScaffoldMessenger.of(context)
                .showSnackBar(SnackBar(content: Text(msg)));
          }
        } else {
          // run conversion isolate with progress (existing behavior)
          // Prepare ReceivePort + control handles
          final rp = ReceivePort();
          Isolate? workerIsolate;
          int totalFiles = 0;
          int converted = 0;

          // show progress dialog with StatefulBuilder so we can update UI inside it
          late void Function(void Function()) setStateDialog;
          showDialog(
            context: context,
            barrierDismissible: false,
            builder: (_) => StatefulBuilder(builder: (ctx2, setSt) {
              setStateDialog = setSt;
              final double progress =
                  (totalFiles > 0) ? (converted / max(1, totalFiles)) : 0.0;
              return AlertDialog(
                title: const Text('Converting images to PNG'),
                content: SizedBox(
                  width: 360,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      LinearProgressIndicator(
                          value: totalFiles > 0 ? progress : null),
                      const SizedBox(height: 12),
                      Text('$converted / $totalFiles converted'),
                    ],
                  ),
                ),
              );
            }),
          );

          // listen for messages from isolate
          StreamSubscription<dynamic>? sub;
          sub = rp.listen((dynamic message) async {
            if (message is Map) {
              final type = message['type'] as String?;
              if (type == 'total') {
                totalFiles = message['total'] as int? ?? 0;
                if (mounted) setStateDialog(() {});
              } else if (type == 'progress') {
                converted = message['processed'] as int? ?? converted;
                if (mounted) setStateDialog(() {});
              } else if (type == 'error') {
                if (mounted) {
                  final p = message['path'] ?? '';
                  final err = message['error'] ?? 'error';
                  ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('Error converting $p: $err')));
                }
              } else if (type == 'done') {
                final stats = message['stats'] as Map? ?? {};
                converted = stats['converted'] as int? ?? converted;
                // close dialog and cleanup
                try {
                  await sub?.cancel();
                } catch (_) {}
                try {
                  rp.close();
                } catch (_) {}
                if (workerIsolate != null) {
                  try {
                    workerIsolate.kill(priority: Isolate.immediate);
                  } catch (_) {}
                }
                if (mounted) {
                  Navigator.of(context).pop(); // close progress dialog
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('Converted $converted image(s)')),
                  );
                }
              }
            }
          });

          // spawn worker isolate
          try {
            workerIsolate = await Isolate.spawn(
              convertFolderImagesToPngIsolate,
              {
                'sendPort': rp.sendPort,
                'path': path,
                'overwrite': true,
                'exts': exts
              },
            );
          } catch (e) {
            // spawn failed: close dialog and show error
            try {
              await sub.cancel();
            } catch (_) {}
            try {
              rp.close();
            } catch (_) {}
            if (mounted) {
              Navigator.of(context).pop();
              ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text('Conversion failed to start: $e')));
            }
          }
        }
      }

      if (!folderPaths.contains(path)) {
        setState(() {
          folderPaths.add(path);
          bookmarkList.add(bookmark);
          keys.add(key);
          passwords.add(password);
        });

        await db.saveFolder(
          bookmark,
          folderPath: path,
          key: key,
          password: password,
          encType: 1,
        );

        print("Folder added: $path, bookmark=$bookmark");
      }

      await loadImagesFromFolder(path, bookmark, key);
    } catch (e) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Error selecting folder: $e'),
        ),
      );
    }
  }

  Future<void> deleteFolder(String path, String key) async {
    print("deleteFolder is called");
    setState(() {
      isDeleting = true;
    });
    await db.deleteRecordByFilePath(path);
    // decrypt images if encrypted
    if (keys.contains(key)) {
      for (int i = 0; i < encryptedImages.length; i++) {
        final filePath = encryptedImages[i].path;
        await compute(
            unjumbleWrapper, {'in': filePath, 'out': filePath, 'key': key});
        try {
          await FileImage(File(filePath)).evict();
          await thumbnailFor(File(filePath)).evict();
        } catch (_) {}
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Removed "${path.split(Platform.pathSeparator).last}"'),
      ),
    );
    // If a scan for this folder is running, cancel it
    try {
      await _scanSubscription?.cancel();
    } catch (_) {}
    _scanSubscription = null;
    try {
      _scanRp?.close();
    } catch (_) {}
    _scanRp = null;
    try {
      _scanIsolate?.kill(priority: Isolate.immediate);
    } catch (_) {}
    _scanIsolate = null;
    setState(() {
      isDeleting = false;
      // remove the entry at the same index from all parallel lists
      final idx = folderPaths.indexOf(path);
      if (idx >= 0) {
        folderPaths.removeAt(idx);
        if (bookmarkList.length > idx) bookmarkList.removeAt(idx);
        if (keys.length > idx) keys.removeAt(idx);
        if (passwords.length > idx) passwords.removeAt(idx);
      } else {
        // fallback: remove by value if not found by index
        folderPaths.remove(path);
      }
      // if we deleted the currently loaded folder, clear view state
      if (currentPath == path) {
        currentPath = "";
        currentBookmark = "";
        currentKey = "";
        folderName = "";
        encryptedImages = [];
        originalImages = [];
        imgCount = 0;
        checking = false;
      }
    });
  }

  Future<void> loadImagesFromFolder(
      String path, String bookmark, String key) async {
    print("loadImagesFromFolder is called");

    // mark a folder as selected
    setState(() {
      isFolderSelected = true;
    });

    // Cancel any previous running scan to avoid its "done" overwriting this load
    try {
      await _scanSubscription?.cancel();
    } catch (_) {}
    _scanSubscription = null;
    try {
      _scanRp?.close();
    } catch (_) {}
    _scanRp = null;
    try {
      _scanIsolate?.kill(priority: Isolate.immediate);
    } catch (_) {}
    _scanIsolate = null;

    setState(() {
      currentKey = key;
      currentBookmark = bookmark;
      currentPath = path;
      folderName = path.split(Platform.pathSeparator).last; // show immediately
      checking = true;
      originalImages = [];
      encryptedImages = [];
      isSelecting = false;
      selectedImages.clear();
      totalFiles = 0;
      processedFiles = 0;
    });

    try {
      String finalPath = path;
      if (Platform.isMacOS && bookmark.isNotEmpty) {
        try {
          final resolved = await SecureBookmarks().resolveBookmark(bookmark);
          finalPath = resolved.path;
          await SecureBookmarks()
              .startAccessingSecurityScopedResource(resolved);
        } catch (e) {
          finalPath = path;
        }
      }

      final dir = Directory(finalPath);
      if (!await dir.exists()) {
        setState(() {
          originalImages = [];
          encryptedImages = [];
          imgCount = 0;
          checking = false;
        });
        return;
      }

      final exts = ['.jpg', '.jpeg', '.png', '.gif', '.webp', '.bmp', '.heic'];

      // quick file list shown immediately (optional)
      final filesQuick = dir
          .listSync()
          .whereType<File>()
          .where((f) => exts.any((e) => f.path.toLowerCase().endsWith(e)))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));

      setState(() {
        originalImages = filesQuick;
        encryptedImages = [];
        imgCount = originalImages.length;
      });
      _scanRp = ReceivePort();
      _scanIsolate = await Isolate.spawn(
        scanFolderIsolate,
        {'sendPort': _scanRp!.sendPort, 'path': finalPath, 'exts': exts},
      );

      _scanSubscription = _scanRp!.listen((dynamic message) async {
        if (message is Map) {
          final type = message['type'];
          if (type == 'total') {
            setState(() => totalFiles = message['total'] as int);
          } else if (type == 'progress') {
            setState(() => processedFiles = message['processed'] as int);
          } else if (type == 'done') {
            final enc = (message['encrypted'] as List)
                .map((p) => File(p as String))
                .toList();
            final orig = (message['original'] as List)
                .map((p) => File(p as String))
                .toList();
            setState(() {
              encryptedImages = enc;
              originalImages = orig;
              imgCount = encryptedImages.length + originalImages.length;
              folderName = finalPath.split(Platform.pathSeparator).last;
              isSelecting = false;
              selectedImages.clear();
              checking = false;
              // ensure progress shows completion
              processedFiles = totalFiles;
            });
            // cleanup this isolate's resources
            try {
              await _scanSubscription?.cancel();
            } catch (_) {}
            _scanSubscription = null;
            try {
              _scanRp?.close();
            } catch (_) {}
            _scanRp = null;
            try {
              _scanIsolate?.kill(priority: Isolate.immediate);
            } catch (_) {}
            _scanIsolate = null;
          }
        }
      });
    } catch (e) {
      setState(() {
        originalImages = [];
        encryptedImages = [];
        imgCount = 0;
        checking = false;
        totalFiles = 0;
        processedFiles = 0;
        isFolderSelected = true;
      });
      print("Error loading images: $e");
    }
  }

  Future<void> encryptSelectedImages(
      String path, String bookmark, String key) async {
    final ok = await _verifyFolderPassword();
    if (!ok) return;

    setState(() {
      isProcessing = true;
      processedImages = 0;
    });
    print("encryptSelectedImages is called");
    if (selectedImages.isEmpty) return;

    // Simulate encryption process
    for (var image in selectedImages) {
      if (!encryptedImages.contains(image)) {
        // await jpe.jumbleImage(image.path, image.path, key);
        // await FileImage(File(image.path)).evict();
        await compute(
            jumbleWrapper, {'in': image.path, 'out': image.path, 'key': key});
        await FileImage(File(image.path)).evict();
        await thumbnailFor(File(image.path)).evict();

        print("Encrypted ${image.path.split(Platform.pathSeparator).last}");
        setState(() => processedImages++);
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Locked ${imageCount(selectedImages.length)}'),
        duration: const Duration(seconds: 2),
      ),
    );

    // Clear selection after encryption
    clearSelection();
    await loadImagesFromFolder(path, bookmark, key);
    setState(() {
      isProcessing = false;
    });
  }

  Future<void> decryptSelectedImages(
      String path, String bookmark, String key) async {
    final ok = await _verifyFolderPassword();
    if (!ok) return;

    setState(() {
      isProcessing = true;
      processedImages = 0;
    });
    print("decryptSelectedImages is called");
    if (selectedImages.isEmpty) return;

    for (var image in selectedImages) {
      if (!originalImages.contains(image)) {
        // await jpe.unjumbleImage(image.path, image.path, key);
        // await FileImage(File(image.path)).evict();

        await compute(
            unjumbleWrapper, {'in': image.path, 'out': image.path, 'key': key});
        await FileImage(File(image.path)).evict();
        await thumbnailFor(File(image.path)).evict();
        print("Decrypted ${image.path.split(Platform.pathSeparator).last}");
        setState(() => processedImages++);
      }
    }

    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text('Unlocked ${imageCount(selectedImages.length)}'),
        duration: const Duration(seconds: 2),
      ),
    );

    clearSelection();
    await loadImagesFromFolder(path, bookmark, key);
    setState(() {
      isProcessing = false;
    });
  }

  Future<bool> _verifyFolderPassword() async {
    // Only guard encrypted tab
    if (_tabController.index != 1) return true;

    // Find stored password for currentPath
    final idx = folderPaths.indexOf(currentPath);
    final stored = (idx >= 0 && passwords.length > idx) ? passwords[idx] : '';
    if (stored.isEmpty) return true; // no password set

    final TextEditingController ctrl = TextEditingController();
    final String? entered = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Password for "$folderName"'),
        content: SizedBox(
          width: 340,
          child: PasswordField(
            controller: ctrl,
            hintText: 'Password',
            autofocus: true,
            onSubmitted: (v) => Navigator.of(ctx).pop(v),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(null),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(ctrl.text),
            child: const Text('Continue'),
          ),
        ],
      ),
    );

    if (entered == null) return false; // cancelled
    if (await compute(
        verifyPasswordWrapper, {'stored': stored, 'candidate': entered})) {
      return true;
    }
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(content: Text('That password is not right. Try again.')),
    );
    return false;
  }

  String imageCount(int n) => n == 1 ? '1 image' : '$n images';

  bool get _onLockedTab => _tabController.index == 1;
  List<File> get _tabImages => _onLockedTab ? encryptedImages : originalImages;

  Future<void> _openSettings() async {
    await Navigator.of(context).push(MaterialPageRoute(
      builder: (context) => const Settings(),
    ));
    // Folders may have been removed or given a new password in settings.
    await loadFolder();
    if (currentPath.isNotEmpty && !folderPaths.contains(currentPath)) {
      deselectFolder();
    }
  }

  // Only offered for the open folder once its scan is done, so deleteFolder
  // always gets that folder's own key and full list of locked images.
  Future<void> _confirmRemove() async {
    final locked = encryptedImages.length;
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Remove "$folderName"?'),
        content: SizedBox(
          width: 380,
          child: Text(imgCount == 0
              ? 'Obscura can\'t see any images in this folder. If some are locked, removing it deletes their key and they can never be unlocked.'
              : locked == 0
                  ? 'The folder leaves Obscura. Its images stay where they are on your computer.'
                  : 'Obscura unlocks ${imageCount(locked)} first, then the folder leaves Obscura. Its images stay where they are on your computer.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
              foregroundColor: Theme.of(ctx).colorScheme.surface,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Remove folder'),
          ),
        ],
      ),
    );
    if (ok == true) await deleteFolder(currentPath, currentKey);
  }

  Widget _buildHeader() {
    final extra = ObscuraColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 20, 20, 16),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(folderName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 22, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(
                  checking
                      ? totalFiles > 0
                          ? 'Checking $processedFiles of ${imageCount(totalFiles)}'
                          : 'Opening folder'
                      : currentPath,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 13, color: extra.muted),
                ),
              ],
            ),
          ),
          const SizedBox(width: 16),
          IconButton(
            icon: const Icon(Icons.refresh, size: 20),
            tooltip: 'Reload folder',
            onPressed: checking
                ? null
                : () => loadImagesFromFolder(
                    currentPath, currentBookmark, currentKey),
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, size: 20),
            tooltip: 'Remove folder from Obscura',
            onPressed: checking || isSelecting ? null : _confirmRemove,
          ),
        ],
      ),
    );
  }

  Widget _buildToolbar() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(28, 0, 28, 14),
      child: Row(
        children: [
          IgnorePointer(
            ignoring: isSelecting,
            child: Opacity(
              opacity: isSelecting ? 0.5 : 1,
              child: SegmentedButton<int>(
                showSelectedIcon: false,
                style: SegmentedButton.styleFrom(
                  textStyle: Theme.of(context)
                      .textTheme
                      .labelLarge!
                      .copyWith(fontSize: 13, fontWeight: FontWeight.w600),
                  selectedBackgroundColor: ObscuraColors.of(context).selected,
                  selectedForegroundColor:
                      Theme.of(context).colorScheme.onSurface,
                  side: BorderSide(color: ObscuraColors.of(context).line),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(8)),
                ),
                segments: [
                  ButtonSegment(
                      value: 0,
                      icon: const Icon(Icons.lock_open, size: 16),
                      label: Text(checking
                          ? 'Unlocked'
                          : 'Unlocked  ${originalImages.length}')),
                  ButtonSegment(
                      value: 1,
                      icon: const Icon(Icons.lock_outline, size: 16),
                      label: Text(checking
                          ? 'Locked'
                          : 'Locked  ${encryptedImages.length}')),
                ],
                selected: {_tabController.index},
                onSelectionChanged: (v) =>
                    setState(() => _tabController.index = v.first),
              ),
            ),
          ),
          const Spacer(),
          if (!isSelecting && !checking && _tabImages.isNotEmpty)
            OutlinedButton(
              onPressed: () => setState(() => isSelecting = true),
              child: Text(_onLockedTab
                  ? 'Select images to unlock'
                  : 'Select images to lock'),
            ),
        ],
      ),
    );
  }

  Widget _buildSelectionBar() {
    final extra = ObscuraColors.of(context);
    final n = selectedImages.length;
    final all = _tabImages.isNotEmpty &&
        _tabImages.every((f) => selectedImages.contains(f));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 12),
      decoration: BoxDecoration(
        color: extra.sidebar,
        border: Border(top: BorderSide(color: extra.line)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              n == 0
                  ? 'Click images to select them'
                  : '${imageCount(n)} selected',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 14),
            ),
          ),
          TextButton(
            onPressed: selectAllImages,
            child: Text(all ? 'Deselect all' : 'Select all'),
          ),
          TextButton(onPressed: clearSelection, child: const Text('Cancel')),
          const SizedBox(width: 8),
          FilledButton.icon(
            onPressed: n == 0
                ? null
                : () => _onLockedTab
                    ? decryptSelectedImages(
                        currentPath, currentBookmark, currentKey)
                    : encryptSelectedImages(
                        currentPath, currentBookmark, currentKey),
            icon: Icon(_onLockedTab ? Icons.lock_open : Icons.lock, size: 16),
            label: Text(
                '${_onLockedTab ? 'Unlock' : 'Lock'}${n == 0 ? '' : ' ${imageCount(n)}'}'),
          ),
        ],
      ),
    );
  }

  Widget _buildMessage(IconData icon, String title, String body,
      {Widget? action}) {
    final extra = ObscuraColors.of(context);
    return Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(28),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 360),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 40, color: extra.muted),
              const SizedBox(height: 16),
              Text(title,
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                      fontSize: 18, fontWeight: FontWeight.w600)),
              const SizedBox(height: 6),
              Text(body,
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      fontSize: 14, height: 1.45, color: extra.muted)),
              if (action != null) ...[const SizedBox(height: 20), action],
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildGrid() {
    if (checking) {
      return Center(
        child: SizedBox(
          width: 220,
          child: LinearProgressIndicator(
            value: totalFiles > 0 ? processedFiles / totalFiles : null,
            borderRadius: BorderRadius.circular(4),
          ),
        ),
      );
    }
    if (_tabImages.isEmpty) {
      if (imgCount == 0) {
        return _buildMessage(
            Icons.image_not_supported_outlined,
            'No images here',
            'Obscura found no images it can open in this folder. If you moved or renamed it, put it back where it was.');
      }
      return _onLockedTab
          ? _buildMessage(Icons.lock_open, 'Nothing is locked',
              'Go to Unlocked and select the images you want to lock.')
          : _buildMessage(Icons.lock_outline, 'Everything is locked',
              'Go to Locked to view or unlock these images.');
    }
    return GridView.builder(
      key: PageStorageKey('$currentPath-${_tabController.index}'),
      padding: const EdgeInsets.fromLTRB(28, 4, 28, 28),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 220,
        crossAxisSpacing: 16,
        mainAxisSpacing: 16,
        childAspectRatio: 0.88,
      ),
      itemCount: _tabImages.length,
      itemBuilder: (context, i) {
        final file = _tabImages[i];
        return ImageTile(
          key: ValueKey(file.path),
          file: file,
          locked: _onLockedTab,
          selecting: isSelecting,
          selected: selectedImages.contains(file),
          onOpen: () => _onShowImage(file),
          onToggle: () {
            isSelecting = true;
            toggleSelection(file);
          },
        );
      },
    );
  }

  Widget _buildContent() {
    if (!isFolderSelected) {
      return folderPaths.isEmpty
          ? _buildMessage(Icons.lock_outline, 'Lock your first folder',
              'Add a folder of images, then choose which ones to scramble. Obscura puts them back when you unlock them.',
              action: FilledButton.icon(
                onPressed: pickFolder,
                icon: const Icon(Icons.add, size: 18),
                label: const Text('Add folder'),
              ))
          : _buildMessage(Icons.folder_open, 'Choose a folder',
              'Pick a folder on the left to see its images.');
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(),
        _buildToolbar(),
        Expanded(child: _buildGrid()),
        if (isSelecting) _buildSelectionBar(),
      ],
    );
  }

  Widget _buildBusy() {
    final total = selectedImages.length;
    final label = isDeleting
        ? 'Removing folder'
        : '${_onLockedTab ? 'Unlocking' : 'Locking'} $processedImages of ${imageCount(total)}';
    return ColoredBox(
      color: Colors.black54,
      child: Center(
        child: Container(
          width: 300,
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            color: Theme.of(context).dialogTheme.backgroundColor,
            borderRadius: BorderRadius.circular(14),
          ),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label,
                  style: const TextStyle(
                      fontSize: 15, fontWeight: FontWeight.w600)),
              const SizedBox(height: 14),
              LinearProgressIndicator(
                value:
                    isDeleting || total == 0 ? null : processedImages / total,
                borderRadius: BorderRadius.circular(4),
              ),
              const SizedBox(height: 12),
              Text('Keep Obscura open until this finishes.',
                  style: TextStyle(
                      fontSize: 13, color: ObscuraColors.of(context).muted)),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Stack(
        fit: StackFit.expand,
        children: [
          Row(
            children: [
              FolderSidebar(
                paths: folderPaths,
                selectedPath: currentPath,
                hasPassword: (i) =>
                    i < passwords.length && passwords[i].isNotEmpty,
                onOpen: (i) => loadImagesFromFolder(
                    folderPaths[i], bookmarkList[i], keys[i]),
                onAdd: pickFolder,
                onSettings: _openSettings,
              ),
              Expanded(child: _buildContent()),
            ],
          ),
          if (isProcessing || isDeleting) _buildBusy(),
        ],
      ),
    );
  }
}
