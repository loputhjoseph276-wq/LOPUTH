class Chat {
  Chat({
    required this.id,
    required this.memberIds,
    required this.createdAt,
  });

  final String id;
  final List<String> memberIds;
  final String createdAt;

  factory Chat.fromJson(Map<String, dynamic> json) => Chat(
        id: json['id'] as String,
        memberIds: (json['memberIds'] as List)
            .map((value) => value.toString())
            .toList(),
        createdAt: json['created_at'] as String,
      );
}
