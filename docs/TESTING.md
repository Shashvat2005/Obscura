# Testing Obscura

Run from the repository root with Flutter 3.44 and the corresponding desktop toolchains.

```sh
flutter pub get
flutter analyze
flutter test --coverage
flutter test -d macos integration_test
flutter test benchmark/media_benchmark_test.dart
flutter build macos
```

On Windows, change `macos` to `windows`. The SQLite package can fetch its platform-native build asset when you run the tests or build for a new platform. Unit and widget tests cover isolated SQLite migration, authorization, cryptography, file fault injection, encrypted previews, settings and application locking. Test photos and databases are generated in temporary directories. `test/fixtures/legacy.png` is a synthetic 8×6 fixture produced by the old implementation with the documented fixture key in the tests.

Desktop integration runs exercise SQLite persistence, password rotation and the gallery path from importing through encrypting and restoring a synthetic image. Test seams replace the native picker and credentials so the workflow can run without interactive dialogs from the operating system. The CI matrix runs both desktops and uploads LCOV. Native Touch ID, Windows Hello, signed macOS permission persistence and filesystem-specific behavior still benefit from hands-on checks with a disposable profile.

On the tested Xcode release, the Flutter universal build hit a multi-architecture argument error in `lipo`. For a build targeting the current Mac, use `FLUTTER_XCODE_ARCHS="$(uname -m)" flutter build macos`. CI uses the runner's architecture.

## Audit regression map

| Original issue | Implementation | Regression |
| --- | --- | --- |
| Removing a folder could unlock or change the active folder's files | Shared folder-ID authorization and archival in `folder_dialogs.dart` and `folders.dart` | `folder_repository_test.dart` and the Home and manager removal widget tests |
| Re-import could activate an unsaved or replacement key | Durable records, canonical lookup and revision checks in `folders.dart` and `database_helper.dart` | Duplicate, concurrent, archived and failing imports in `folder_repository_test.dart` |
| PNG conversion collided with existing filenames or deleted sources | Staged copy creation with exclusive publication in `media_files.dart` and `file_commit.dart` | Same-stem, corrupt, pre-existing and concurrent-output cases in `media_files_test.dart` |
| A write or cancellation could corrupt media | Verified same-volume staging and atomic publication in `media_files.dart` | Short write, mismatched stage, concurrent write, cancellation and wrong-key tests in `media_files_test.dart` |
| Password edits replaced the database row or left old access active | Revision-bound key rewrapping and transactional update in `folders.dart` | Password changes during authorization, unavailable directory and key-retention cases in `folder_repository_test.dart` |
| Pixel scrambling could expose or degrade media | AES-GCM media container and bounded Argon2id key envelopes in `vault_crypto.dart` | Exact bytes, authentication failures, salts and the published Argon2id vector in `vault_crypto_test.dart` |
| Legacy migration could lose the only usable original | Preserved schema fields, legacy reader and repeatable migration copies | Legacy image fixture in `media_files_test.dart` and v1 schema in `folder_repository_test.dart` |
| UI lock was missing and sensitive state could remain visible | Application lifecycle lock replaces the navigation stack | Enrollment, retry throttling, startup, inactivity, backgrounding and app-lock Settings tests |
| Diagnostic output included secrets | Event-only logging and a bookmark channel without path logging | Storage/credential tests use synthetic values and production diagnostics are source-reviewed |
| Gallery loads polled and stale scans could mix folders or selections | Serialized loads and folder- and tab-bound selection state | Delayed scan, keyboard, preview, tab change and selection regressions in `widget_test.dart` |
| macOS scopes were unbalanced and Windows lacked a SQLite backend | Scoped macOS access and Windows SQLite FFI initialization | Scope callback tests plus desktop SQLite and gallery integration tests with disposable fixtures |

## Verified on 12 December 2026

- Unit and widget suite with coverage passed 64 tests with zero failures or skips.
- macOS integration passed both tests with zero failures or skips.
- The opt-in benchmark passed. It scanned 1,000 synthetic files in 76 ms and completed an 8 MiB file round trip in 17 seconds in the test runner. These are local observations.
- LCOV reported 91.28% line coverage overall and 95.46% across the database, encryption, authorization and file services. These measurements cover the Dart lines in the report.
- Static analysis passed for the application, test, benchmark and integration sources. A whole-workspace analysis also includes the pre-existing, Git-ignored encryption experiments and their lint findings.
- The Apple silicon macOS release app built successfully. Windows execution, native credential prompts, signed bookmark persistence and actual power-loss behavior still require their corresponding environments.

The application changes are in Home, Settings, Manage Folders, the gallery and the app lock. New services manage folder records, scoped bookmarks, authenticated encryption, file publication and privacy-conscious diagnostics. The legacy reader and renamed widgets replace their original source files, and the unused encryption setup prototype was removed. Desktop configuration and dependencies were updated for SQLite, file commits and plugin registration. Tests, the synthetic fixture, benchmark, desktop CI and these guides were added.

### macOS PNG and preview follow-up

The follow-up suite passed 69 unit and widget tests and three macOS integration tests. One integration test uses the native bookmark channel and ImageIO decoder to make a PNG copy of synthetic HEIC media, encrypt the original, reopen its folder record, and verify a rendered preview and an exact HEIC round trip. Another checks that clicking an encrypted card displays an actual image and that the toolbar creates a PNG copy in a folder already in the gallery.
