import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:bloc/bloc.dart';
import 'package:crypto/crypto.dart';

import '../models/json.dart';

enum AdmissionDecision { waiting, approved, rejected }

final class Admission {
  const Admission(
    this.name,
    this.decision, {
    this.teamName,
    this.newTeam = false,
    this.avatar,
  });
  final String name;
  final AdmissionDecision decision;

  /// The team the player asked for, or the name of the team they want to
  /// create ([newTeam]); `null` for solo.
  final String? teamName;
  final bool newTeam;

  /// The own picture the player would bring along (#167), already checked.
  final Uint8List? avatar;

  Admission decided(AdmissionDecision decision) => Admission(
    name,
    decision,
    teamName: teamName,
    newTeam: newTeam,
    avatar: avatar,
  );
}

final class SessionAccessState {
  const SessionAccessState({
    this.codeHash,
    this.locked = false,
    this.requireApproval = false,
    this.allowSpectators = true,
    this.bannedPlayerIds = const {},
    this.requests = const {},
  });

  final String? codeHash;
  final bool locked;
  final bool requireApproval;
  final bool allowSpectators;
  final Set<String> bannedPlayerIds;
  final Map<String, Admission> requests;

  JsonMap toJson() => {
    'codeHash': codeHash,
    'locked': locked,
    'requireApproval': requireApproval,
    'allowSpectators': allowSpectators,
    'bannedPlayerIds': bannedPlayerIds.toList(),
  };

  factory SessionAccessState.fromJson(JsonMap json) {
    final hash = json.readStringOrNull('codeHash');
    final ids = json['bannedPlayerIds'];
    if (json.length != 5 ||
        !json.containsKey('codeHash') ||
        json['locked'] is! bool ||
        json['requireApproval'] is! bool ||
        json['allowSpectators'] is! bool ||
        hash != null && !RegExp(r'^[0-9a-f]{64}$').hasMatch(hash) ||
        ids is! List ||
        ids.any((id) => id is! String)) {
      throw const JsonContractException('Invalid session access settings.');
    }
    return SessionAccessState(
      codeHash: hash,
      locked: json.readBool('locked'),
      requireApproval: json.readBool('requireApproval'),
      allowSpectators: json.readBool('allowSpectators'),
      bannedPlayerIds: ids.cast<String>().toSet(),
    );
  }
}

/// Session policy is host-owned, never accepted from a client message.
final class SessionAccess extends Cubit<SessionAccessState> {
  SessionAccess([super.initialState = const SessionAccessState()]);

  static String digestCredential(String code) =>
      sha256.convert(utf8.encode(code)).toString();
  final Map<String, String> _readCredentials = {};

  /// The connections of [_readCredentials] that belong to a TV.
  final Set<String> _spectators = {};

  bool get requiresCredential =>
      state.codeHash != null ||
      state.locked ||
      state.requireApproval ||
      !state.allowSpectators;

  /// A new read credential for [connectionId]; [spectator] for a TV, which
  /// may also load the memes it shows (#192).
  String issueReadCredential(String connectionId, {bool spectator = false}) {
    final token = base64UrlEncode(
      List.generate(32, (_) => Random.secure().nextInt(256)),
    );
    _readCredentials[connectionId] = digestCredential(token);
    spectator
        ? _spectators.add(connectionId)
        : _spectators.remove(connectionId);
    return token;
  }

  /// Takes over the media read credentials of [other] (the next game of a
  /// lobby, #141), so open connections keep loading media.
  void adoptReadCredentials(SessionAccess other) {
    _readCredentials.addAll(other._readCredentials);
    _spectators.addAll(other._spectators);
  }

  void revokeReadCredential(String connectionId) {
    _readCredentials.remove(connectionId);
    _spectators.remove(connectionId);
  }

  /// The digests of all read credentials, so a device in an encrypted room
  /// can name its own without sending it (#228).
  Iterable<String> get credentialDigests => _readCredentials.values;

  /// The connection of the watching TV that holds [token], or `null`.
  String? spectatorOf(String? token) {
    if (token == null || token.isEmpty || token.length > 128) return null;
    final digest = digestCredential(token);
    return _spectators
        .where((connection) => _readCredentials[connection] == digest)
        .firstOrNull;
  }

  bool mayRead(String? token) =>
      !requiresCredential ||
      token != null &&
          token.length <= 128 &&
          _readCredentials.containsValue(digestCredential(token));

  void configure({
    String? code,
    bool? locked,
    bool? requireApproval,
    bool? allowSpectators,
  }) {
    if (code != null &&
        code.isNotEmpty &&
        (code.length < 6 || code.length > 64)) {
      throw ArgumentError('Use a join code with 6 to 64 characters.');
    }
    emit(
      SessionAccessState(
        codeHash: code == null
            ? state.codeHash
            : code.isEmpty
            ? null
            : digestCredential(code),
        locked: locked ?? state.locked,
        requireApproval: requireApproval ?? state.requireApproval,
        allowSpectators: allowSpectators ?? state.allowSpectators,
        bannedPlayerIds: state.bannedPlayerIds,
        requests: state.requests,
      ),
    );
  }

  void request(
    String id,
    String name, {
    String? teamName,
    bool newTeam = false,
  }) => _requests({
    ...state.requests,
    id: Admission(
      name,
      AdmissionDecision.waiting,
      teamName: teamName,
      newTeam: newTeam,
    ),
  });

  /// Adds the picture of the waiting request [id].
  void showAvatar(String id, Uint8List? avatar) {
    final request = state.requests[id];
    if (request == null) return;
    _requests({
      ...state.requests,
      id: Admission(
        request.name,
        request.decision,
        teamName: request.teamName,
        newTeam: request.newTeam,
        avatar: avatar,
      ),
    });
  }

  /// Ids of the requests that still wait for a decision, oldest first.
  List<String> get waitingIds => [
    for (final entry in state.requests.entries)
      if (entry.value.decision == AdmissionDecision.waiting) entry.key,
  ];

  void decide(String id, {required bool approve}) {
    final request = state.requests[id];
    if (request == null) return;
    _requests({
      ...state.requests,
      id: request.decided(
        approve ? AdmissionDecision.approved : AdmissionDecision.rejected,
      ),
    });
  }

  void forget(String id) {
    if (!state.requests.containsKey(id)) return;
    _requests({...state.requests}..remove(id));
  }

  void ban(String playerId) => emit(
    SessionAccessState(
      codeHash: state.codeHash,
      locked: state.locked,
      requireApproval: state.requireApproval,
      allowSpectators: state.allowSpectators,
      bannedPlayerIds: {...state.bannedPlayerIds, playerId},
      requests: state.requests,
    ),
  );

  void _requests(Map<String, Admission> requests) => emit(
    SessionAccessState(
      codeHash: state.codeHash,
      locked: state.locked,
      requireApproval: state.requireApproval,
      allowSpectators: state.allowSpectators,
      bannedPlayerIds: state.bannedPlayerIds,
      requests: Map.unmodifiable(requests),
    ),
  );
}
