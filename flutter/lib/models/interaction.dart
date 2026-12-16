class Interaction {
  Interaction({
    required this.messageId,
    required this.userId,
    required this.emoji,
  });

  final String messageId;
  final String userId;
  final String emoji;

  Map<String, dynamic> toJson() => {
    'messageId': messageId,
    'userId': userId,
    'emoji': emoji,
  };

  factory Interaction.fromJson(Map<String, dynamic> json) => Interaction(
    messageId: json['messageId'] as String,
    userId: json['userId'] as String,
    emoji: json['emoji'] as String,
  );
}
