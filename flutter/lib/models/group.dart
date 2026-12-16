class GroupInfo {
  GroupInfo({
    required this.id,
    required this.name,
    required this.memberIds,
    required this.roles,
  });

  final String id;
  final String name;
  final List<String> memberIds;
  final Map<String, String> roles;

  Map<String, dynamic> toJson() => {
    'id': id,
    'name': name,
    'memberIds': memberIds,
    'roles': roles,
  };

  factory GroupInfo.fromJson(Map<String, dynamic> json) => GroupInfo(
    id: json['id'] as String,
    name: json['name'] as String,
    memberIds: (json['memberIds'] as List)
        .map((value) => value.toString())
        .toList(),
    roles: Map<String, String>.from(json['roles'] as Map),
  );
}
