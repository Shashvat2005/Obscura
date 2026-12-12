# Obscura

Obscura is a Flutter gallery for local image folders on macOS and Windows. You can browse original and encrypted media, view protected images in memory, and work with multiple folders.

## Run the app

Use Flutter 3.44 with Dart 3.12 or newer. macOS builds require macOS 12 or newer, Xcode and CocoaPods. Windows builds require the Flutter desktop toolchain and Visual Studio with Desktop development with C++.

```sh
flutter pub get
flutter run -d macos
```

Use `flutter run -d windows` on Windows.

## Work with media

- **Import a folder.** Choose a folder, set and confirm a password or leave the fields blank. Use **Create PNG copies** in the toolbar for a folder already in the gallery. On macOS this includes HEIC and HEIF stills. Copies appear beside the originals as files such as `photo.heic.copy.png`.
- **Encrypt or decrypt.** Select items in the matching tab. New encryption protects original file bytes with authenticated encryption. Decryption of the new format restores those bytes. Legacy decryption exports a PNG copy.
- **Preview.** Click a gallery image or use **Show**. The encrypted tab asks for the folder password when configured and renders the preview in memory. To use Finder Preview, explicitly decrypt the image first.
- **Remove a folder.** Obscura hides the folder and retains its recovery record. Re-import it to restore the same identity and key.
- **Migrate older media.** Select legacy images from the encrypted tab and choose **Migrate legacy**. Review the copies before changing your backups.
- **Lock the gallery.** Use **Settings → Folder & Gallery → Application lock** to enroll a passcode and choose inactivity and background preferences.

New encrypted files have a 64 MiB plaintext size limit. Original image previews and conversion depend on codec support. Legacy image recovery depends on the original folder record and the parts of the image preserved by the old format.

Read the [security model](docs/SECURITY.md), [legacy migration guide](docs/MIGRATION.md) and [recovery guide](docs/RECOVERY.md) before moving a vault or cleaning up old files. The [architecture](docs/ARCHITECTURE.md), [file format](docs/ENCRYPTION_FORMAT.md) and [test commands](docs/TESTING.md) describe the implementation.
