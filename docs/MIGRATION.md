# Legacy migration

1. Back up the gallery folders and their matching database. Keep a record of the old folder passwords.
2. Open Obscura. The database upgrade adds columns without rewriting media.
3. Select the existing folder and inspect the encrypted tab. An old marker is a hint. Preview a known legacy file and confirm that the folder key yields recognizable pixels before selecting files for migration.
4. Select known legacy files and choose **Migrate legacy**. Authenticate when asked. Obscura writes a verified copy alongside each legacy source with `.migrated` inserted before its extension.
5. Confirm a migrated copy opens after reopening the app. Keep the old sources and their recovery records until you have verified the copies and created a new backup.

The original legacy media and key remain available across partial failures and cancellation. Repeating a migration skips an existing authenticated copy if its recovered bytes match. An unrelated output with the same name is preserved. Resolve that conflict explicitly before retrying. Legacy data lost by the original transform, including the marker pixel and any discarded metadata, stays lost.
