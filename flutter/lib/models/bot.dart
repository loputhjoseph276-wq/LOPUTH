class BotAccount {
  BotAccount({
    required this.id,
    required this.name,
    required this.token,
    required this.commands,
  });

  final String id;
  final String name;
  final String token;
  final Map<String, dynamic> commands;

  Map<String, dynamic> toJson() => {
    'botId': id,
    'name': name,
    'token': token,
    'commands': commands,
  };

  factory BotAccount.fromJson(Map<String, dynamic> json) => BotAccount(
    id: json['botId'] as String,
    name: json['name'] as String? ?? 'Bot',
    token: json['token'] as String,
    commands: json['commands'] == null
        ? const {}
        : Map<String, dynamic>.from(json['commands'] as Map),
  );
}
