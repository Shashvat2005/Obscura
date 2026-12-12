# Architecture

Home owns the active folder, tabs and selections. It serializes scan work and discards stale results when the folder changes. Thumbnail jobs are serialized and decode a bounded raster into a small PNG. The full-screen gallery loads one item at a time, shares the in-flight result with the widget, and evicts decoded images when navigating or closing.

`DatabaseHelper` stores typed folder records and opens SQLite lazily. Schema version 2 adds the key envelope, revision and hidden flag to the existing table. The migration keeps existing IDs, legacy keys, hashes and bookmarks. Gallery counts are derived from scans. The old count fields remain for schema compatibility. Windows uses the FFI database backend in the per-user application support directory. macOS continues to use the existing database path.

`Folders` resolves a folder ID to current authorization and key material. After a password prompt it checks the record revision again. Changes use a revision predicate so an older authorization cannot replace a newer database record. The Settings and Home removal flows share the same dialog and repository operation.

The macOS bookmark channel associates every successful resource grant with a distinct token the Dart service releases in a finally block. Re-picking an identified folder can refresh its bookmark, including a moved folder resolved from its saved data. Win32 file replacement and the macOS rename path publish verified output from a staging directory on the destination volume.

`MediaFiles` scans, converts and transforms files. Cryptography and image decoding run in isolates. The new format is distinguished by a file signature, while folders with a legacy recovery key can also show unverified marker matches. The application lock replaces the navigation stack on lock so plaintext routes and their image providers are discarded.
