import '../models/status.dart';
import 'api_service.dart';

class StoryService {
  StoryService(this._api);

  final ApiService _api;

  Future<String> postStatus({
    required String kind,
    String? content,
    String? mediaId,
  }) => _api.postStatus(kind: kind, content: content, mediaId: mediaId);

  Future<List<StatusItem>> getStatuses() async {
    final values = await _api.getStatuses();
    return values
        .map((value) => StatusItem.fromJson(Map<String, dynamic>.from(value)))
        .toList();
  }

  Future<void> markViewed(String statusId) => _api.viewStatus(statusId);
}
