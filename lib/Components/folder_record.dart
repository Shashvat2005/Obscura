class FolderRecord {
  final int id;
  final String folderPath;
  final String bookmark;
  final String legacyKey;
  final String passwordHash;
  final String keyEnvelope;
  final int revision;
  final bool hidden;

  const FolderRecord({
    required this.id,
    required this.folderPath,
    this.bookmark = '',
    this.legacyKey = '',
    this.passwordHash = '',
    this.keyEnvelope = '',
    this.revision = 0,
    this.hidden = false,
  });

  factory FolderRecord.fromRow(Map<String, Object?> row) => FolderRecord(
    id: row['id'] as int,
    folderPath: row['folderPath'] as String,
    bookmark: row['bookmark'] as String? ?? '',
    legacyKey: row['key'] as String,
    passwordHash: row['password'] as String,
    keyEnvelope: row['key_envelope'] as String,
    revision: row['revision'] as int,
    hidden: row['hidden'] == 1,
  );

  bool get requiresPassword => keyEnvelope.isEmpty
      ? passwordHash.isNotEmpty
      : !keyEnvelope.startsWith('os:');
}
