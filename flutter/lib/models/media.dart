class MediaItem {
  MediaItem({
    required this.id,
    required this.kind,
    required this.fileName,
    required this.mimeType,
    required this.localPath,
    required this.ciphertext,
    required this.nonce,
    required this.mac,
  });

  final String id;
  final String kind;
  final String fileName;
  final String mimeType;
  final String localPath;
  final String? ciphertext;
  final String? nonce;
  final String? mac;

  Map<String, dynamic> toJson() => {
    'id': id,
    'kind': kind,
    'fileName': fileName,
    'mimeType': mimeType,
    'localPath': localPath,
    'ciphertext': ciphertext,
    'nonce': nonce,
    'mac': mac,
  };

  factory MediaItem.fromJson(Map<String, dynamic> json) => MediaItem(
    id: json['id'] as String,
    kind: json['kind'] as String,
    fileName: json['fileName'] as String,
    mimeType: json['mimeType'] as String,
    localPath: json['localPath'] as String,
    ciphertext: json['ciphertext'] as String?,
    nonce: json['nonce'] as String?,
    mac: json['mac'] as String?,
  );
}
