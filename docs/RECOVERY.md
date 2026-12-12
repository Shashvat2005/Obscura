# Backup and recovery

Back up local media and a matching copy of `encryption.db` with the app closed. Treat that database as sensitive. Password-protected new folders require the password corresponding to the backed-up envelope. Device-only folders require the matching OS credential store on the original profile. Set a folder password before exporting a portable backup, and verify the new backup after a password change.

Hidden folders keep their key and files. Re-import a hidden folder to show it again. On macOS, re-pick a known folder to refresh a revoked or stale filesystem grant. If the app can no longer identify a moved folder, restore its original location or recover the database and media together.

Each replacement writes and verifies a staging file in `.obscura-stage-*` on the same volume before commit. Cancellation or an ordinary failed write leaves the original destination. Explicit decryption can leave a plaintext staging file if the process is terminated before cleanup. Close the app, confirm the authoritative file and backups are intact, then remove staging directories created by that interrupted run. These are temporary copies. A failed conversion or migration leaves the source available for another attempt.

Obscura provides no secure erasure guarantee for operating system snapshots, backups, SSD blocks or other copies. Hardware failure, volume failure and power-loss durability depend on your filesystem and backup strategy.
