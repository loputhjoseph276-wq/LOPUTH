import 'dart:async';
import 'dart:convert';

import 'package:flutter_webrtc/flutter_webrtc.dart';

import 'sync_service.dart';

class CallService {
  CallService(this._sync) : _configuration = _loadConfiguration();

  final SyncService _sync;
  final Map<String, dynamic> _configuration;
  RTCPeerConnection? _peer;
  MediaStream? _localStream;
  bool _remoteDescriptionSet = false;
  final List<RTCIceCandidate> _pendingCandidates = [];
  final RTCVideoRenderer localRenderer = RTCVideoRenderer();
  final RTCVideoRenderer remoteRenderer = RTCVideoRenderer();
  bool _renderersInitialized = false;
  final StreamController<Map<String, dynamic>> _incomingOfferController =
      StreamController<Map<String, dynamic>>.broadcast();
  final StreamController<void> _callEndedController =
      StreamController<void>.broadcast();

  Stream<Map<String, dynamic>> get incomingOffers =>
      _incomingOfferController.stream;
  Stream<void> get callEnded => _callEndedController.stream;

  static Map<String, dynamic> _loadConfiguration() {
    const rawServers = String.fromEnvironment('LOPUTH_ICE_SERVERS');
    if (rawServers.isEmpty) {
      return {
        'iceServers': [
          {'urls': 'stun:stun.l.google.com:19302'},
        ],
      };
    }
    final decoded = jsonDecode(rawServers);
    if (decoded is! List || decoded.isEmpty) {
      throw const FormatException(
        'LOPUTH_ICE_SERVERS must be a non-empty JSON list.',
      );
    }
    final servers = decoded.map((server) {
      if (server is! Map || server['urls'] == null) {
        throw const FormatException('Each ICE server requires a urls value.');
      }
      return Map<String, dynamic>.from(server);
    }).toList();
    return {'iceServers': servers};
  }

  Future<void> startCall(String targetUserId, bool video) async {
    await _createPeer(targetUserId);
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': video,
    });
    localRenderer.srcObject = video ? _localStream : null;
    for (final track in _localStream!.getTracks()) {
      await _peer!.addTrack(track, _localStream!);
    }
    final offer = await _peer!.createOffer();
    await _peer!.setLocalDescription(offer);
    _sync.sendEvent({
      'type': 'call-offer',
      'targetUserId': targetUserId,
      'sdp': offer.sdp,
      'kind': video ? 'video' : 'voice',
    });
  }

  Future<void> answerCall(Map<String, dynamic> event) async {
    final callerId = event['fromUserId'] as String;
    await _createPeer(callerId, preservePendingCandidates: true);
    await _peer!.setRemoteDescription(
      RTCSessionDescription(event['sdp'] as String, 'offer'),
    );
    _remoteDescriptionSet = true;
    await _flushCandidates();
    _localStream = await navigator.mediaDevices.getUserMedia({
      'audio': true,
      'video': event['kind'] == 'video',
    });
    localRenderer.srcObject = event['kind'] == 'video' ? _localStream : null;
    for (final track in _localStream!.getTracks()) {
      await _peer!.addTrack(track, _localStream!);
    }
    final answer = await _peer!.createAnswer();
    await _peer!.setLocalDescription(answer);
    _sync.sendEvent({
      'type': 'call-answer',
      'targetUserId': callerId,
      'sdp': answer.sdp,
    });
  }

  Future<void> handleIce(Map<String, dynamic> event) async {
    final candidate = RTCIceCandidate(
      event['candidate'] as String?,
      event['sdpMid'] as String?,
      event['sdpMLineIndex'] as int?,
    );
    if (!_remoteDescriptionSet) {
      _pendingCandidates.add(candidate);
      return;
    }
    await _peer?.addCandidate(candidate);
  }

  Future<void> handleEvent(Map<String, dynamic> event) async {
    switch (event['type']) {
      case 'call-offer':
        _incomingOfferController.add(event);
        break;
      case 'call-answer':
        await _peer?.setRemoteDescription(
          RTCSessionDescription(event['sdp'] as String, 'answer'),
        );
        _remoteDescriptionSet = true;
        await _flushCandidates();
        break;
      case 'ice-candidate':
        await handleIce(event);
        break;
      case 'call-end':
        await _closePeer();
        _callEndedController.add(null);
        break;
    }
  }

  Future<void> endCall(String targetUserId) async {
    _sync.sendEvent({'type': 'call-end', 'targetUserId': targetUserId});
    await _closePeer();
  }

  Future<void> toggleMute(bool muted) async {
    for (final track
        in _localStream?.getAudioTracks() ?? <MediaStreamTrack>[]) {
      track.enabled = !muted;
    }
  }

  Future<void> setSpeaker(bool enabled) => Helper.setSpeakerphoneOn(enabled);

  Future<void> switchCamera() async {
    final tracks = _localStream?.getVideoTracks() ?? <MediaStreamTrack>[];
    if (tracks.isNotEmpty) await Helper.switchCamera(tracks.first);
  }

  Future<void> _createPeer(
    String targetUserId, {
    bool preservePendingCandidates = false,
  }) async {
    await _initializeRenderers();
    await _peer?.close();
    if (!preservePendingCandidates) _pendingCandidates.clear();
    _remoteDescriptionSet = false;
    _peer = await createPeerConnection(_configuration);
    _peer!.onIceCandidate = (candidate) {
      if (candidate.candidate == null) return;
      _sync.sendEvent({
        'type': 'ice-candidate',
        'targetUserId': targetUserId,
        'candidate': candidate.candidate,
        'sdpMid': candidate.sdpMid,
        'sdpMLineIndex': candidate.sdpMLineIndex,
      });
    };
    _peer!.onTrack = (event) {
      if (event.streams.isNotEmpty) {
        remoteRenderer.srcObject = event.streams.first;
      }
    };
  }

  Future<void> _initializeRenderers() async {
    if (_renderersInitialized) return;
    await localRenderer.initialize();
    await remoteRenderer.initialize();
    _renderersInitialized = true;
  }

  Future<void> _flushCandidates() async {
    final pending = List<RTCIceCandidate>.from(_pendingCandidates);
    _pendingCandidates.clear();
    for (final candidate in pending) {
      await _peer?.addCandidate(candidate);
    }
  }

  Future<void> _closePeer() async {
    _remoteDescriptionSet = false;
    _pendingCandidates.clear();
    localRenderer.srcObject = null;
    remoteRenderer.srcObject = null;
    await _localStream?.dispose();
    _localStream = null;
    await _peer?.close();
    _peer = null;
  }

  Future<void> dispose() async {
    await _closePeer();
    if (_renderersInitialized) {
      await localRenderer.dispose();
      await remoteRenderer.dispose();
    }
    await _incomingOfferController.close();
    await _callEndedController.close();
  }
}
