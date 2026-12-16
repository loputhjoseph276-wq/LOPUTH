class CallSession {
  CallSession({
    required this.id,
    required this.peerUserId,
    required this.kind,
    required this.incoming,
  });

  final String id;
  final String peerUserId;
  final String kind;
  final bool incoming;
}
