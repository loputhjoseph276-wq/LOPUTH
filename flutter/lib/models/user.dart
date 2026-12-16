class User {
  User({
    required this.id,
    required this.phoneNumber,
    required this.publicKey,
    this.username,
    this.displayName,
    this.about,
    this.isBot = false,
  });

  final String id;
  final String phoneNumber;
  final String? publicKey;
  final String? username;
  final String? displayName;
  final String? about;
  final bool isBot;
}
