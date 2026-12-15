class User {
  User({
    required this.id,
    required this.phoneNumber,
    required this.publicKey,
  });

  final String id;
  final String phoneNumber;
  final String? publicKey;
}
