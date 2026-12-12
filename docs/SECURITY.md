# Security model

For new encrypted media, a password-protected folder requires its folder password and a copy of its database envelope. A deliberately passwordless folder depends on the operating system credential store. Folder passwords are checked by authenticating a wrapped key. The app lock is a separate UI control for a shared desktop session. It can use Touch ID, Windows system authentication or the configured passcode. Passcode attempts are throttled within the running app.

The database contains paths, folder names, bookmarks and encrypted key envelopes. The application uses file names and extensions as visible labels. Keep these values private if names themselves are sensitive. Backup snapshots, synced files and other copies can retain earlier plaintext or key material. App lock drops gallery routes and caches, while Dart and graphics memory remain managed by the runtime. File modification assumes a trusted local directory and OS account. Another process with write access can still change files or links. Application checks and authenticated encryption address different parts of that boundary.

Legacy images use a 32-bit pixel permutation and an unauthenticated marker. Their old key and bcrypt verifier may remain in the upgraded database until legacy originals are no longer needed. Legacy media and any existing backups retain the old format's confidentiality and fidelity limits. The marker can also occur in an ordinary PNG, so legacy restores export a copy and migration requires confirmation.

Authorizations are rechecked against the target folder independently of the current tab. Production diagnostics contain event names and avoid raw exception strings and records. A release package and native device credential flow still need platform-specific verification.
