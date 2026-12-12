import 'dart:developer' as developer;

enum DiagnosticEvent {
  databaseUnavailable,
  folderOperationFailed,
  stagingCleanupFailed,
  deviceKeyCleanupFailed,
}

void recordDiagnostic(DiagnosticEvent event) {
  developer.log(event.name, name: 'obscura');
}
