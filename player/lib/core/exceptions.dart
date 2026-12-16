class AppException implements Exception {
  AppException(this.message);

  final String message;

  @override
  String toString() => message;
}

class ConfigException extends AppException {
  ConfigException(super.message);
}

class SyncException extends AppException {
  SyncException(super.message);
}

class SearchException extends AppException {
  SearchException(super.message);
}

class DownloadException extends AppException {
  DownloadException(super.message);
}
