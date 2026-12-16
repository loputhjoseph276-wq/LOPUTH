import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:audioplayers/audioplayers.dart';
import 'package:cryptography/cryptography.dart';
import 'package:file_picker/file_picker.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:record/record.dart';

import '../models/media.dart';
import 'api_service.dart';
import 'encryption_service.dart';

class MediaEnvelope {
  MediaEnvelope({
    required this.ciphertext,
    required this.nonce,
    required this.mac,
    required this.recipientKeys,
  });

  final Uint8List ciphertext;
  final Uint8List nonce;
  final Uint8List mac;
  final Map<String, dynamic> recipientKeys;
}

class MediaService {
  MediaService(this._api, this._encryption);

  final ApiService _api;
  final EncryptionService _encryption;
  final _aesGcm = AesGcm.with256bits(nonceLength: 12);
  final _record = AudioRecorder();
  final _player = AudioPlayer();

  Future<MediaEnvelope> encryptFile(
    Uint8List bytes,
    Map<String, String> recipientPublicKeys,
  ) async {
    final fileKey = SecretKeyData.random(length: 32);
    final fileKeyBytes = await fileKey.extractBytes();
    final secretBox = await _aesGcm.encrypt(
      bytes,
      secretKey: SecretKey(fileKeyBytes),
    );
    final recipientKeys = <String, dynamic>{};
    for (final entry in recipientPublicKeys.entries) {
      final envelope = await _encryption.encryptForRecipient(
        entry.value,
        base64Encode(fileKeyBytes),
      );
      recipientKeys[entry.key] = {
        'ciphertext': envelope.ciphertext,
        'nonce': envelope.nonce,
        'mac': envelope.mac,
        'ephemeralPublicKey': envelope.ephemeralPublicKey,
      };
    }
    return MediaEnvelope(
      ciphertext: Uint8List.fromList(secretBox.cipherText),
      nonce: Uint8List.fromList(secretBox.nonce),
      mac: Uint8List.fromList(secretBox.mac.bytes),
      recipientKeys: recipientKeys,
    );
  }

  Future<Uint8List> decryptFile(
    Uint8List ciphertext,
    Uint8List nonce,
    Uint8List mac,
    Map<String, dynamic> recipientKeyEnvelope,
  ) async {
    final fileKeyBase64 = await _encryption.decryptMessage(
      recipientKeyEnvelope['ephemeralPublicKey'] as String,
      recipientKeyEnvelope['ciphertext'] as String,
      recipientKeyEnvelope['nonce'] as String,
      recipientKeyEnvelope['mac'] as String,
    );
    final clearText = await _aesGcm.decrypt(
      SecretBox(ciphertext, nonce: nonce, mac: Mac(mac)),
      secretKey: SecretKey(base64Decode(fileKeyBase64)),
    );
    return Uint8List.fromList(clearText);
  }

  Future<MediaItem?> pickImage() async {
    final file = await ImagePicker().pickImage(source: ImageSource.gallery);
    if (file == null) return null;
    return MediaItem(
      id: '',
      kind: 'image',
      fileName: file.name,
      mimeType: file.mimeType ?? 'image/jpeg',
      localPath: file.path,
      ciphertext: null,
      nonce: null,
      mac: null,
    );
  }

  Future<MediaItem?> pickVideo() async {
    final file = await ImagePicker().pickVideo(source: ImageSource.gallery);
    if (file == null) return null;
    return MediaItem(
      id: '',
      kind: 'video',
      fileName: file.name,
      mimeType: file.mimeType ?? 'video/mp4',
      localPath: file.path,
      ciphertext: null,
      nonce: null,
      mac: null,
    );
  }

  Future<MediaItem?> pickDocument() async {
    final result = await FilePicker.pickFiles(
      withData: false,
      allowMultiple: false,
    );
    final file = result?.files.single;
    if (file == null || file.path == null) return null;
    return MediaItem(
      id: '',
      kind: 'document',
      fileName: file.name,
      mimeType: file.extension ?? 'application/octet-stream',
      localPath: file.path!,
      ciphertext: null,
      nonce: null,
      mac: null,
    );
  }

  Future<String?> startVoiceNote() async {
    if (!await _record.hasPermission()) return null;
    final directory = await getApplicationDocumentsDirectory();
    final path =
        '${directory.path}/voice_${DateTime.now().millisecondsSinceEpoch}.m4a';
    await _record.start(const RecordConfig(), path: path);
    return path;
  }

  Future<String?> stopVoiceNote() => _record.stop();

  Future<void> playVoiceNote(String path) async {
    await _player.stop();
    await _player.play(DeviceFileSource(path));
  }

  Future<String> upload(
    MediaItem item,
    Map<String, String> recipientPublicKeys,
  ) async {
    final bytes = Uint8List.fromList(await _readFile(item.localPath));
    final envelope = await encryptFile(bytes, recipientPublicKeys);
    return _api.postMedia(
      ciphertext: envelope.ciphertext,
      kind: item.kind,
      fileName: item.fileName,
      mimeType: item.mimeType,
      nonce: base64Encode(envelope.nonce),
      mac: base64Encode(envelope.mac),
      recipientIds: recipientPublicKeys.keys.toList(),
      recipientKeys: envelope.recipientKeys,
    );
  }

  Future<List<int>> download(String mediaId) async {
    final response = await _api.getMedia(mediaId);
    final keyEnvelope = Map<String, dynamic>.from(
      response['keyEnvelope'] as Map,
    );
    final clearBytes = await decryptFile(
      Uint8List.fromList(base64Decode(response['ciphertext'] as String)),
      Uint8List.fromList(base64Decode(response['nonce'] as String)),
      Uint8List.fromList(base64Decode(response['mac'] as String)),
      keyEnvelope,
    );
    return clearBytes;
  }

  Future<List<int>> _readFile(String path) async =>
      (await File(path).readAsBytes()).toList();
}
