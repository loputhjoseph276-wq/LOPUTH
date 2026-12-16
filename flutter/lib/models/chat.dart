class Chat {
  Chat({
    required this.id,
    required this.memberIds,
    required this.createdAt,
    this.type = 'direct',
    this.title,
    this.avatarMediaId,
    this.archived = false,
    this.mutedUntil,
    this.disappearingSeconds = 0,
    this.wallpaper,
    this.draft,
    this.unreadCount = 0,
  });

  final String id;
  final List<String> memberIds;
  final String createdAt;
  final String type;
  final String? title;
  final String? avatarMediaId;
  final bool archived;
  final String? mutedUntil;
  final int disappearingSeconds;
  final String? wallpaper;
  final String? draft;
  final int unreadCount;

  factory Chat.fromJson(Map<String, dynamic> json) => Chat(
    id: json['id'] as String,
    memberIds: (json['memberIds'] as List)
        .map((value) => value.toString())
        .toList(),
    createdAt: json['created_at'] as String,
    type: json['type'] as String? ?? 'direct',
    title: json['title'] as String?,
    avatarMediaId: json['avatar_media_id'] as String?,
    archived: json['archived'] == 1,
    mutedUntil: json['muted_until'] as String?,
    disappearingSeconds: json['disappearing_seconds'] as int? ?? 0,
    wallpaper: json['wallpaper'] as String?,
    draft: json['draft'] as String?,
    unreadCount: json['unread_count'] as int? ?? 0,
  );

  Map<String, dynamic> toJson() => {
    'id': id,
    'memberIds': memberIds,
    'created_at': createdAt,
    'type': type,
    'title': title,
    'avatar_media_id': avatarMediaId,
    'archived': archived ? 1 : 0,
    'muted_until': mutedUntil,
    'disappearing_seconds': disappearingSeconds,
    'wallpaper': wallpaper,
    'draft': draft,
    'unread_count': unreadCount,
  };
}
