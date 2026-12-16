import '../models/message.dart';
import 'storage_service.dart';

class LocalSearchService {
  LocalSearchService(this._storage);

  final StorageService _storage;

  List<Message> search(String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return [];
    return _storage
        .allMessages()
        .where(
          (message) => message.plaintext.toLowerCase().contains(normalized),
        )
        .toList()
      ..sort((a, b) => b.clientTimestamp.compareTo(a.clientTimestamp));
  }
}
