import 'dart:io';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:path/path.dart' as p;

import 'Components/folder_record.dart';
import 'Components/folder_dialogs.dart';
import 'Components/gallery_thumbnail.dart';
import 'Components/full_screen_gallery.dart';
import 'services/folders.dart';
import 'services/bookmarks.dart';
import 'services/diagnostics.dart';
import 'services/media_files.dart';
import 'settings.dart';

class HomePage extends StatefulWidget {
  const HomePage({
    super.key,
    this.folders,
    this.media = const MediaFiles(),
    this.chooseDirectory,
    this.openLockSettings,
    this.sessionOpen,
  });

  final VoidCallback? openLockSettings;
  final bool Function()? sessionOpen;
  final Folders? folders;
  final MediaFiles media;
  final Future<String?> Function()? chooseDirectory;

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage>
    with SingleTickerProviderStateMixin {
  late final Folders folders = widget.folders ?? Folders();
  List<FolderRecord> records = [];
  List<File> originalImages = [];
  List<File> encryptedImages = [];
  FolderRecord? _selectedFolder;
  String get folderName =>
      _selectedFolder == null ? '' : p.basename(_selectedFolder!.folderPath);
  bool get isFolderSelected => _selectedFolder != null;
  bool checking = false;
  bool isProcessing = false;
  bool _cancelBatch = false;
  bool _batchRunning = false;
  bool _converting = false;
  bool isSelecting = false;
  int _scan = 0;
  Future<void> _scanQueue = Future.value();
  Future<void> _thumbnailQueue = Future.value();
  int _tab = 0;
  late final TabController _tabController;
  final Set<File> selectedImages = {};

  @override
  void initState() {
    super.initState();
    _tabController = TabController(length: 2, vsync: this)
      ..addListener(() {
        if (_tabController.index == _tab) return;
        _tab = _tabController.index;
        clearSelection();
      });
    loadFolder();
  }

  @override
  void dispose() {
    _tabController.dispose();
    super.dispose();
  }

  bool get _sessionOpen => mounted && (widget.sessionOpen?.call() ?? true);

  void _message(String text) {
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
    }
  }

  void deselectFolder() {
    if (isProcessing) return;
    ++_scan;
    setState(() {
      _selectedFolder = null;
      originalImages = [];
      encryptedImages = [];
      checking = false;
      selectedImages.clear();
      isSelecting = false;
    });
  }

  void toggleSelection(File image) {
    if (isProcessing) return;
    setState(() {
      if (!selectedImages.add(image)) selectedImages.remove(image);
      isSelecting = selectedImages.isNotEmpty;
    });
  }

  void selectAllImages() {
    if (isProcessing) return;
    final images = _tab == 0 ? originalImages : encryptedImages;
    setState(() {
      if (images.every(selectedImages.contains)) {
        selectedImages.clear();
      } else {
        selectedImages.addAll(images);
      }
      isSelecting = selectedImages.isNotEmpty;
    });
  }

  void clearSelection() => setState(() {
    selectedImages.clear();
    isSelecting = false;
  });

  Future<void> loadFolder() async {
    try {
      final list = await folders.database.folders();
      if (!mounted) return;
      setState(() => records = list);
      if (_selectedFolder != null &&
          list.every((r) => r.id != _selectedFolder!.id)) {
        deselectFolder();
      }
    } catch (_) {
      _message('Could not load saved folders.');
    }
  }

  Future<void> pickFolder() => _busy(() async {
    final chooseDirectory = widget.chooseDirectory;
    if (chooseDirectory == null && Platform.isMacOS) {
      final picked = await folders.bookmarks.pick();
      if (picked == null || !_sessionOpen) return;
      await folders.bookmarks.access(
        picked.bookmark,
        (path) => _importFolder(path, selectedBookmark: picked.bookmark),
      );
    } else {
      final path = await (chooseDirectory ?? getDirectoryPath)();
      if (path != null && _sessionOpen) await _importFolder(path);
    }
  });

  Future<void> _importFolder(String path, {String? selectedBookmark}) async {
    var folder = await folders.findImport(path);
    if (!mounted || !_sessionOpen) return;
    final alreadyImported = folder != null;
    var convert = false;
    if (folder == null) {
      final password = await FolderDialogs.password(
        context,
        'Set folder password (optional)',
        confirm: true,
      );
      if (password == null || !mounted || !_sessionOpen) return;
      convert = await _confirmPngCopies();
      if (!_sessionOpen) return;
      folder = await folders.import(
        path,
        password,
        selectedBookmark: selectedBookmark,
      );
    }
    if (!mounted || !_sessionOpen) return;
    if (folder.hidden) {
      final access = await FolderDialogs.authorize(
        context,
        folders,
        folder.id,
        allowHidden: true,
      );
      if (access == null || !_sessionOpen) return;
      folder = await folders.refreshImport(
        access.record,
        path,
        restoreAccess: access,
        selectedBookmark: selectedBookmark,
      );
    } else if (alreadyImported) {
      folder = await folders.refreshImport(
        folder,
        path,
        selectedBookmark: selectedBookmark,
      );
    }
    try {
      if (convert && _sessionOpen) await _createPngCopies(folder);
    } finally {
      if (_sessionOpen) {
        await loadFolder();
        await loadImagesFromFolder(folder);
      }
    }
  }

  Future<bool> _confirmPngCopies() => FolderDialogs.confirm(
    context,
    'PNG copies',
    'Create PNG copies of supported still images in this folder? Originals are kept.',
    'Create copies',
    cancelLabel: 'Skip copies',
  );

  Future<void> _convertSelectedFolder() => _busy(() async {
    final folder = _selectedFolder;
    if (folder == null || !await _confirmPngCopies() || !_sessionOpen) return;
    await _createPngCopies(folder);
    await loadImagesFromFolder(folder);
  });

  Future<void> _createPngCopies(FolderRecord folder) async {
    setState(() => _converting = true);
    try {
      final result = await folders.withDirectory(
        folder,
        (root) => widget.media.convertCopies(
          root,
          legacy: folder.legacyKey.isNotEmpty,
          cancelled: () => !_sessionOpen,
        ),
      );
      final outcome = <String>[
        '${result.created} PNG copies created',
        if (result.existing > 0) '${result.existing} already exist',
        if (result.skipped > 0)
          '${result.skipped} skipped (encrypted, unsupported or unreadable)',
        if (result.failed > 0) '${result.failed} failed',
      ].join(' · ');
      _message('$outcome. Originals kept.');
    } finally {
      if (mounted) setState(() => _converting = false);
    }
  }

  Future<void> deleteFolder(FolderRecord folder) => _busy(() async {
    if (!await FolderDialogs.remove(context, folders, folder) || !mounted) {
      return;
    }
    await loadFolder();
    if (!mounted) return;
    if (_selectedFolder?.id == folder.id) {
      ++_scan;
      setState(() {
        _selectedFolder = null;
        originalImages = [];
        encryptedImages = [];
        checking = false;
        selectedImages.clear();
        isSelecting = false;
      });
    }
    _message('Folder removed from the gallery.');
  });

  Future<void> loadImagesFromFolder(FolderRecord folder) async {
    if (!mounted) return;
    final token = ++_scan;
    setState(() {
      _selectedFolder = folder;
      checking = true;
      originalImages = [];
      encryptedImages = [];
      selectedImages.clear();
      isSelecting = false;
    });
    try {
      final job = _scanQueue.then((_) async {
        if (!mounted || token != _scan) return;
        final latest = await folders.database.folder(folder.id);
        if (latest == null || latest.hidden) return;
        final scan = await folders.withDirectory(
          latest,
          (root) =>
              widget.media.scan(root, legacy: latest.legacyKey.isNotEmpty),
        );
        if (!mounted || token != _scan) return;
        setState(() {
          _selectedFolder = latest;
          originalImages = scan.originals;
          encryptedImages = scan.encrypted;
        });
      });
      _scanQueue = job.then<void>((_) {}, onError: (Object _, StackTrace _) {});
      await job;
    } catch (_) {
      if (token == _scan) {
        _message(
          'Could not read the selected folder. Re-select it using Add folder to renew access.',
        );
      }
    } finally {
      if (mounted && token == _scan) setState(() => checking = false);
    }
  }

  Future<void> _busy(Future<void> Function() run) async {
    if (isProcessing) return;
    setState(() => isProcessing = true);
    try {
      await run();
    } on FolderKeyUnavailable {
      _message(
        'The saved folder key is unavailable. Check the device credential store or restore its matching backup.',
      );
    } on FolderBookmarkException {
      _message(
        'macOS folder access is unavailable. Re-select it using Add folder.',
      );
    } catch (_) {
      recordDiagnostic(DiagnosticEvent.folderOperationFailed);
      _message('The operation could not be completed.');
    } finally {
      if (mounted) setState(() => isProcessing = false);
    }
  }

  Future<void> _onShowImage(File file) => _openGallery(file);

  Future<void> showTempDecrypted(File file) =>
      _openGallery(file, encryptedOnly: true);

  Future<void> _openGallery(
    File file, {
    bool encryptedOnly = false,
  }) => _busy(() async {
    final target = _selectedFolder;
    if (target == null) return;
    final token = _scan;
    final encrypted = encryptedOnly || encryptedImages.contains(file);
    final images = List<File>.of(encrypted ? encryptedImages : originalImages);
    final index = images.indexOf(file);
    if (index < 0) return;
    final access = encrypted
        ? await FolderDialogs.authorize(context, folders, target.id)
        : null;
    if ((encrypted && access == null) ||
        !mounted ||
        !_sessionOpen ||
        token != _scan) {
      return;
    }
    final media = widget.media;
    final folderService = folders;
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => FullscreenImageGallery(
          images: images,
          startIndex: index,
          load: (file) async {
            final latest = await folderService.database.folder(target.id);
            if (latest == null ||
                latest.hidden ||
                (access != null && latest.revision != access.record.revision)) {
              throw StateError('Folder access changed.');
            }
            return folderService.withDirectory(
              latest,
              (root) => media.imageForDisplay(
                root,
                file,
                encrypted: encrypted,
                key: access?.key,
                legacyKey: latest.legacyKey,
              ),
            );
          },
        ),
      ),
    );
  });

  Future<void> _transform({
    required bool encrypt,
    bool migrate = false,
  }) => _busy(() async {
    final target = _selectedFolder;
    if (target == null || selectedImages.isEmpty || checking) return;
    final token = _scan;
    final visible = encrypt && !migrate ? originalImages : encryptedImages;
    final files = selectedImages.where(visible.contains).toList();
    if (files.isEmpty) return;
    var access = await FolderDialogs.authorize(context, folders, target.id);
    if (access == null || !mounted || !_sessionOpen || token != _scan) return;
    if (migrate) {
      if (!await FolderDialogs.confirm(
            context,
            'Migrate legacy images?',
            'Create verified encrypted copies of selected legacy images. Legacy originals and their recovery key are kept. Confirm that these images were scrambled by Obscura.',
            'Migrate',
          ) ||
          !mounted) {
        return;
      }
    } else if (!encrypt) {
      if (!await FolderDialogs.confirm(
            context,
            'Decrypt to disk?',
            'The selected images will be saved as readable files. Legacy images are exported as PNG copies because their recovery key cannot be verified.',
            'Decrypt',
          ) ||
          !mounted) {
        return;
      }
    }
    if ((encrypt || migrate) && access.key == null) {
      access = await folders.enableVault(
        access,
        () => mounted
            ? FolderDialogs.password(
                context,
                'Confirm password for the new vault',
                allowEmpty: false,
              )
            : Future.value(null),
      );
      if (access == null || !mounted) return;
    }
    if (!_sessionOpen || token != _scan) return;
    final authorized = access;
    final media = widget.media;
    var completed = 0;
    var failed = 0;
    _cancelBatch = false;
    setState(() => _batchRunning = true);
    try {
      await folders.withDirectory(authorized.record, (root) async {
        for (final file in files) {
          bool cancelled() => !_sessionOpen || _cancelBatch || token != _scan;
          if (cancelled()) break;
          if ((await folders.database.folder(target.id))?.revision !=
              authorized.record.revision) {
            break;
          }
          try {
            await media.transform(
              root,
              file,
              authorized.key,
              authorized.record.legacyKey,
              encrypt: encrypt,
              migrate: migrate,
              cancelled: cancelled,
            );
            if (cancelled()) break;
            completed++;
            await FileImage(file).evict();
          } catch (_) {
            failed++;
          }
        }
      });
    } finally {
      if (mounted) setState(() => _batchRunning = false);
    }
    if (!mounted || token != _scan) return;
    _message(
      '$completed completed, $failed failed, ${files.length - completed - failed} skipped.',
    );
    await loadImagesFromFolder(authorized.record);
  });

  Widget _buildImageGrid(
    List<File> imagesToShow,
    bool checking, {
    bool showEncryptButton = true,
  }) {
    if (imagesToShow.isEmpty) {
      return Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            checking
                ? CircularProgressIndicator()
                : Icon(Icons.photo_library, size: 64, color: Colors.grey[400]),
            const SizedBox(height: 16),
            Text(
              checking
                  ? "Loading Images..."
                  : records.isEmpty
                  ? "Import a folder to get started"
                  : isFolderSelected
                  ? "No images found"
                  : "Select a folder from the left panel",
              style: TextStyle(color: Colors.grey[600], fontSize: 18),
            ),
          ],
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.all(16),
      gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
        crossAxisCount: 4,
        crossAxisSpacing: 12.0,
        mainAxisSpacing: 12.0,
        childAspectRatio: 0.8,
      ),
      itemCount: imagesToShow.length,
      itemBuilder: (context, index) {
        final file = imagesToShow[index];
        final isSelected = selectedImages.contains(file);

        return _buildImageCard(
          file,
          showEncryptButton,
          isSelected,
          showDecryptButton: !showEncryptButton,
        );
      },
    );
  }

  Widget _buildImageCard(
    File file,
    bool showEncryptButton,
    bool isSelected, {
    bool showDecryptButton = false,
  }) {
    return GestureDetector(
      onLongPress: () {
        if (!isSelecting && !isProcessing) {
          setState(() {
            isSelecting = true;
            selectedImages.add(file);
          });
        }
      },
      onTap: () {
        if (isSelecting) {
          toggleSelection(file);
        } else {
          _onShowImage(file);
        }
      },
      child: Stack(
        children: [
          Card(
            elevation: 2,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            color: isSelected ? Colors.blue[50] : null,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: showDecryptButton
                  ? const Center(child: Icon(Icons.lock_outline, size: 32))
                  : GalleryThumbnail(
                      key: ValueKey((file.path, _scan)),
                      read: () {
                        final folder = _selectedFolder!;
                        final token = _scan;
                        final job = _thumbnailQueue.then((_) async {
                          if (!mounted || token != _scan) {
                            throw StateError('Selection changed.');
                          }
                          return folders.withDirectory(
                            folder,
                            (root) => widget.media.thumbnail(root, file),
                          );
                        });
                        _thumbnailQueue = job.then<void>(
                          (_) {},
                          onError: (Object _, StackTrace _) {},
                        );
                        return job;
                      },
                    ),
            ),
          ),
          if (isSelecting)
            Positioned(
              top: 8,
              right: 8,
              child: Container(
                padding: const EdgeInsets.all(2),
                decoration: BoxDecoration(
                  color: isSelected
                      ? Theme.of(context).colorScheme.primary
                      : Colors.white,
                  shape: BoxShape.circle,
                ),
                child: Icon(
                  isSelected
                      ? Icons.check_circle
                      : Icons.radio_button_unchecked,
                  color: isSelected ? Colors.white : Colors.grey,
                  size: 20,
                ),
              ),
            ),
          // Add Show button overlay for encrypted items (only when not selecting)
          if (showDecryptButton && !isSelecting)
            Positioned(
              bottom: 8,
              left: 8,
              right: 8,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  ElevatedButton(
                    style: ElevatedButton.styleFrom(
                      backgroundColor: Colors.black54,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 6,
                      ),
                    ),
                    onPressed: () => showTempDecrypted(file),
                    child: const Text(
                      'Show',
                      style: TextStyle(color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Obscura Gallery'),
        toolbarHeight: 50,
        leading: IconButton(
          tooltip: 'Settings',
          onPressed: isProcessing
              ? null
              : () => _busy(() async {
                  await Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (_) => Settings(
                        folders: folders,
                        openLockSettings: widget.openLockSettings,
                      ),
                    ),
                  );
                  await loadFolder();
                  if (!mounted) return;
                  final selected = _selectedFolder;
                  if (selected != null &&
                      records.any((r) => r.id == selected.id)) {
                    await loadImagesFromFolder(selected);
                  } else if (selected != null) {
                    ++_scan;
                    setState(() {
                      _selectedFolder = null;
                      originalImages = [];
                      encryptedImages = [];
                      checking = false;
                      isSelecting = false;
                      selectedImages.clear();
                    });
                  }
                }),
          icon: Icon(Icons.settings),
        ),
        actions: <Widget>[
          IconButton(
            tooltip: 'Create PNG copies',
            onPressed: isProcessing || checking || _selectedFolder == null
                ? null
                : _convertSelectedFolder,
            icon: const Icon(Icons.image_outlined),
          ),
          IconButton(
            // Reload Button
            tooltip: 'Refresh folder',
            onPressed: isProcessing || _selectedFolder == null
                ? null
                : () => loadImagesFromFolder(_selectedFolder!),
            icon: Icon(Icons.replay_rounded),
          ),
        ],
      ),

      body: Stack(
        children: [
          Row(
            children: [
              // LEFT SIDEBAR - Folder List
              GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: () {
                  // clicking the empty/anywhere area of the left pane deselects current folder
                  deselectFolder();
                },
                child: Container(
                  width: (MediaQuery.sizeOf(context).width * 0.27).clamp(
                    140,
                    280,
                  ),
                  // Decoration of Container
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    boxShadow: [
                      BoxShadow(
                        color: Colors.grey.withValues(alpha: 0.2),
                        blurRadius: 4,
                        offset: const Offset(2, 0),
                      ),
                    ],
                  ),

                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.all(4.0),
                        //Header
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            Text(
                              "Folders",
                              style: TextStyle(
                                fontSize: 18,
                                fontWeight: FontWeight.bold,
                                color: Colors.grey[700],
                              ),
                            ),
                            IconButton(
                              icon: const Icon(Icons.add_circle_outline),
                              onPressed: isProcessing ? null : pickFolder,
                              color: Theme.of(context).colorScheme.primary,
                              tooltip: "Add folder",
                            ),
                          ],
                        ),
                      ),

                      const Divider(height: 1),

                      const SizedBox(height: 2),

                      // Folders List
                      Expanded(
                        child: ListView.builder(
                          itemCount: records.length,
                          itemBuilder: (context, index) {
                            final folder = records[index];
                            final name = p.basename(folder.folderPath);
                            return GestureDetector(
                              behavior: HitTestBehavior.translucent,
                              onTap: isProcessing
                                  ? null
                                  : () => loadImagesFromFolder(folder),
                              child: ListTile(
                                leading: const Icon(
                                  Icons.folder,
                                  color: Colors.amber,
                                ),
                                title: Text(
                                  name,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontWeight: _selectedFolder?.id == folder.id
                                        ? FontWeight.bold
                                        : FontWeight.normal,
                                    color: _selectedFolder?.id == folder.id
                                        ? Theme.of(context).colorScheme.primary
                                        : Colors.grey[700],
                                  ),
                                ),
                                subtitle: Text(
                                  folder.folderPath,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: Colors.grey[600],
                                  ),
                                ),
                                trailing: IconButton(
                                  icon: const Icon(
                                    Icons.delete_forever_outlined,
                                    size: 20,
                                    color: Colors.red,
                                  ),
                                  onPressed: isProcessing
                                      ? null
                                      : () => deleteFolder(folder),
                                  tooltip: "Remove folder",
                                ),
                                shape: RoundedRectangleBorder(
                                  borderRadius: BorderRadius.circular(8),
                                ),
                                contentPadding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 4,
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),

              // MAIN CONTENT AREA
              Expanded(
                child: Container(
                  color: Theme.of(context).colorScheme.surface,
                  child: Column(
                    children: [
                      // Folder name and status (finalized)
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 24,
                          vertical: 10,
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.start,
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Icon(
                              Icons.folder,
                              color: Theme.of(context).colorScheme.primary,
                              size: 28,
                            ),
                            const SizedBox(width: 12),
                            Flexible(
                              child: Text(
                                (folderName.isEmpty
                                    ? "No folder selected"
                                    : folderName),
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w500,
                                ),
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            const SizedBox(width: 8),
                            if (folderName.isNotEmpty)
                              Text(
                                '(${originalImages.length + encryptedImages.length})',
                                style: TextStyle(
                                  color: Colors.grey[600],
                                  fontSize: 14,
                                ),
                              ),
                            const Spacer(),
                            // Single "Show" button — shows the first image of the current tab
                            if (!isSelecting &&
                                ((_tabController.index == 0 &&
                                        originalImages.isNotEmpty) ||
                                    (_tabController.index == 1 &&
                                        encryptedImages.isNotEmpty)))
                              Row(
                                children: [
                                  TextButton(
                                    onPressed: () {
                                      setState(() {
                                        isSelecting = true;
                                      });
                                    },
                                    child: const Text("Select"),
                                  ),
                                  TextButton(
                                    onPressed: () {
                                      final images = _tabController.index == 1
                                          ? encryptedImages
                                          : originalImages;
                                      if (images.isNotEmpty) {
                                        _onShowImage(images.first);
                                      }
                                    },
                                    child: const Text("Show"),
                                  ),
                                ],
                              ),
                            if (isSelecting)
                              Row(
                                children: [
                                  TextButton(
                                    onPressed: selectAllImages,
                                    child: Text(
                                      // label toggles between Select All / Deselect All depending on current selection
                                      ((_tabController.index == 0
                                                      ? originalImages
                                                      : encryptedImages)
                                                  .isNotEmpty &&
                                              (_tabController.index == 0
                                                      ? originalImages
                                                      : encryptedImages)
                                                  .every(
                                                    (f) => selectedImages
                                                        .contains(f),
                                                  ))
                                          ? 'Deselect All'
                                          : 'Select All',
                                    ),
                                  ),
                                  if (_tab == 1 &&
                                      _selectedFolder?.legacyKey.isNotEmpty ==
                                          true)
                                    TextButton(
                                      onPressed: () => _transform(
                                        encrypt: true,
                                        migrate: true,
                                      ),
                                      child: const Text('Migrate legacy'),
                                    ),
                                  TextButton(
                                    onPressed: clearSelection,
                                    child: Text("Cancel"),
                                  ),
                                ],
                              ),
                          ],
                        ),
                      ),

                      // Selection mode info bar (finalized)
                      if (isSelecting)
                        Container(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          color: Colors.blue[50],
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              const Icon(
                                Icons.info_outline,
                                size: 16,
                                color: Colors.blue,
                              ),
                              const SizedBox(width: 8),
                              Text(
                                _tabController.index == 0
                                    ? "Select images to encrypt (${selectedImages.length} selected)"
                                    : "Select images to decrypt (${selectedImages.length} selected)",
                                style: const TextStyle(
                                  color: Colors.blue,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                            ],
                          ),
                        ),

                      // Tabs
                      Container(
                        decoration: BoxDecoration(
                          color: Theme.of(context).colorScheme.tertiary,
                          boxShadow: [
                            BoxShadow(
                              color: Colors.grey.withValues(alpha: 0.1),
                              blurRadius: 2,
                              offset: const Offset(0, 2),
                            ),
                          ],
                        ),
                        child: IgnorePointer(
                          ignoring: isProcessing,
                          child: TabBar(
                            controller: _tabController,
                            labelStyle: const TextStyle(
                              fontWeight: FontWeight.w600,
                            ),
                            tabs: [
                              Tab(
                                text:
                                    "Original Images ${originalImages.isNotEmpty ? '(${originalImages.length})' : ''}",
                              ),
                              Tab(
                                text:
                                    "Encrypted Images ${encryptedImages.isNotEmpty ? '(${encryptedImages.length})' : ''}",
                              ),
                            ],
                          ),
                        ),
                      ),

                      // Tab content
                      Expanded(
                        child: TabBarView(
                          controller: _tabController,
                          physics: isSelecting
                              ? const NeverScrollableScrollPhysics()
                              : null,
                          children: [
                            // Original Images Tab
                            _buildImageGrid(
                              originalImages,
                              checking,
                              showEncryptButton: true,
                            ),

                            // Encrypted Images Tab
                            _buildImageGrid(
                              encryptedImages,
                              checking,
                              showEncryptButton: false,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          if (_batchRunning || _converting)
            Container(
              color: Colors.black45,
              child: Center(
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    const Text(
                      "Processing...",
                      style: TextStyle(color: Colors.white, fontSize: 18),
                    ),
                    const SizedBox(height: 16),
                    const CircularProgressIndicator(),
                    if (_batchRunning)
                      TextButton(
                        onPressed: () => setState(() => _cancelBatch = true),
                        child: Text(
                          _cancelBatch ? "Cancelling…" : "Cancel batch",
                        ),
                      ),
                  ],
                ),
              ),
            ),
        ],
      ),

      // Bottom action button when in selection mode
      floatingActionButton:
          !isProcessing && isSelecting && selectedImages.isNotEmpty
          ? (_tabController.index == 0
                ? FloatingActionButton.extended(
                    onPressed: () => _transform(encrypt: true),
                    backgroundColor: Theme.of(context).colorScheme.secondary,
                    icon: const Icon(Icons.lock),
                    label: Text('Encrypt ${selectedImages.length} image(s)'),
                  )
                : FloatingActionButton.extended(
                    onPressed: () => _transform(encrypt: false),
                    backgroundColor: Theme.of(context).colorScheme.primary,
                    icon: const Icon(Icons.lock_open),
                    label: Text('Decrypt ${selectedImages.length} image(s)'),
                  ))
          : null,
    );
  }
}
