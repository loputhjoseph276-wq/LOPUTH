class Contact {
  Contact({
    required this.id,
    required this.phoneNumber,
    required this.name,
    required this.online,
    required this.publicKey,
    required this.lastSeen,
  });

  final String id;
  final String phoneNumber;
  final String name;
  final bool online;
  final String? publicKey;
  final String? lastSeen;

  Map<String, dynamic> toJson() => {
        'id': id,
        'phoneNumber': phoneNumber,
        'name': name,
        'online': online,
        'publicKey': publicKey,
        'lastSeen': lastSeen,
      };

  factory Contact.fromJson(Map<String, dynamic> json) => Contact(
        id: json['id'] as String,
        phoneNumber:
            (json['phoneNumber'] ?? json['phone_number'] ?? '') as String,
        name: (json['name'] ?? '') as String,
        online: json['online'] as bool? ?? false,
        publicKey: json['publicKey'] as String? ??
            json['public_key'] as String?,
        lastSeen:
            json['lastSeen'] as String? ?? json['last_seen'] as String?,
      );

  Contact copyWith({
    bool? online,
    String? lastSeen,
    bool clearLastSeen = false,
  }) =>
      Contact(
        id: id,
        phoneNumber: phoneNumber,
        name: name,
        online: online ?? this.online,
        publicKey: publicKey,
        lastSeen: clearLastSeen ? null : (lastSeen ?? this.lastSeen),
      );
}
