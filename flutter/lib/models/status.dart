class StatusItem {
  StatusItem({
    required this.id,
    required this.userId,
    required this.kind,
    required this.content,
    required this.mediaId,
    required this.expiresAt,
    required this.viewCount,
  });

  final String id;
  final String userId;
  final String kind;
  final String? content;
  final String? mediaId;
  final String expiresAt;
  final int viewCount;

  factory StatusItem.fromJson(Map<String, dynamic> json) => StatusItem(
    id: json['id'] as String,
    userId: json['user_id'] as String,
    kind: json['kind'] as String,
    content: json['content'] as String?,
    mediaId: json['media_id'] as String?,
    expiresAt: json['expires_at'] as String,
    viewCount: json['view_count'] as int? ?? 0,
  );
}
