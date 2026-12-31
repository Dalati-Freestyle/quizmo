/// The JSON message contract shared by the embedded host and every client.
///
/// Both directions are modelled as `sealed` hierarchies, so handlers dispatch
/// with exhaustive pattern matching instead of `if (type == '...')` chains.
library;

import 'dart:convert';

import 'package:equatable/equatable.dart';

import '../crypto/media_vault.dart';
import '../engine/co_host.dart';
import '../diagnostics/diagnostic_log.dart';
import '../models/models.dart';

/// A message sent from a client to the embedded host.
sealed class ClientMessage extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const ClientMessage();

  /// Serializes the message.
  JsonMap toJson();

  /// Encodes the message as a web socket text frame.
  String encode() => jsonEncode(toJson());

  /// Restores a message from [json].
  static ClientMessage fromJson(JsonMap json) => switch (json.readString(
    'type',
  )) {
    JoinRequest._type => JoinRequest.fromJson(json),
    'lobby' => const LobbyRequest(),
    'renameTeam' => RenameTeamMessage(name: json.readString('name')),
    SyncPing._type => SyncPing.fromJson(json),
    ClockReport._type => ClockReport.fromJson(json),
    SubmissionMessage._type => SubmissionMessage.fromJson(json),
    DraftMessage._type => DraftMessage.fromJson(json),
    WatchRequest._type => WatchRequest(
      joinCode: json.readStringOrNull('joinCode'),
      snapshotDeltas: json.readBool('snapshotDeltas', orElse: false),
      diagnosticLog: _logId(json),
    ),
    SnapshotResyncRequest.type => const SnapshotResyncRequest(),
    'jeopardyPick' => JeopardyPickMessage(json.readString('questionId')),
    'dailyDoubleWager' => DailyDoubleWagerMessage(
      questionId: json.readString('questionId'),
      wager: json.readInt('wager'),
    ),
    'pokerWager' => PokerWagerMessage(
      questionId: json.readStringOrNull('questionId'),
      roundStartedAt: json.readIntOrNull('roundStartedAt'),
      wager: json.readInt('wager'),
    ),
    UseJokerMessage._type => UseJokerMessage(
      roundStartedAt: json.readInt('roundStartedAt'),
      jokerId: json.readString('jokerId'),
      targetTeamId: json.readStringOrNull('targetTeamId'),
    ),
    LeaveNotice._type => const LeaveNotice(),
    MediaBlockedReport._type => MediaBlockedReport(json.readBool('blocked')),
    MediaPreloadReport._type => MediaPreloadReport(
      MediaPreloadStatus.fromJson(json.readObject('status')),
    ),
    DeviceCheckReply._type => DeviceCheckReply(json.readString('checkId')),
    ReactionMessage.type => ReactionMessage(
      Reaction.fromName(json.readString('reaction')) ??
          (throw const JsonContractException('Unknown reaction.')),
    ),
    ChatPostMessage.type => ChatPostMessage(json.readString('text')),
    TeamChatPostMessage.type => TeamChatPostMessage(json.readString('text')),
    CoHostRequest.type => CoHostRequest(
      json.readString('token'),
      diagnosticLog: _logId(json),
    ),
    DiagnosticsChunkMessage.type => DiagnosticsChunkMessage.fromJson(json),
    VoteMessage.type => VoteMessage(json.readString('entryId')),
    AvatarMessage.type => AvatarMessage(json.readStringOrNull('data')),
    DuelPressMessage.type => DuelPressMessage(
      signalAtMicros: json.readInt('signalAtMicros'),
      clientTimestampMicros: json.readInt('clientTimestampMicros'),
      clockOffsetMicros: json.readInt('clockOffsetMicros'),
    ),
    BuzzerReadyMessage.type => BuzzerReadyMessage(json.readInt('run')),
    WarmupPressMessage.type => WarmupPressMessage(
      clientTimestampMicros: json.readInt('clientTimestampMicros'),
      clockOffsetMicros: json.readInt('clockOffsetMicros'),
    ),
    RateQuestionMessage.type => RateQuestionMessage(
      questionId: json.readString('questionId'),
      up: json['up'] == null ? null : json.readBool('up'),
    ),
    MemeMessage.type => MemeMessage(
      MemeAction.fromJson(json.readObject('action')),
    ),
    UploadChunkMessage.type => UploadChunkMessage(
      uploadId: json.readString('uploadId'),
      index: json.readInt('index'),
      count: json.readInt('count'),
      mimeType: json.readString('mimeType'),
      data: json.readString('data'),
    ),
    CoHostCommandMessage.type => CoHostCommandMessage(
      CoHostCommand.fromJson(json.readObject('command')),
    ),
    final unknown => throw JsonContractException(
      'Unknown client message "$unknown".',
    ),
  };

  /// Decodes a raw web socket frame.
  static ClientMessage decode(String raw) =>
      fromJson(jsonDecode(raw) as JsonMap);
}

/// Registers the connection as a named participant.
final class JoinRequest extends ClientMessage {
  /// Creates a join request.
  const JoinRequest({
    required this.name,
    this.teamId,
    this.newTeamName,
    this.resumePlayerId,
    this.resumeToken,
    this.joinCode,
    this.clockOffsetMicros = 0,
    this.roundTripMicros = 0,
    this.snapshotDeltas = false,
    this.partDeltas = false,
    this.reportsReady = false,
    this.diagnosticLog,
  });

  /// Restores the request from [json].
  factory JoinRequest.fromJson(JsonMap json) => JoinRequest(
    name: json.readString('name'),
    teamId: json.readStringOrNull('teamId'),
    newTeamName: json.readStringOrNull('newTeamName'),
    resumePlayerId: json.readStringOrNull('resumePlayerId'),
    resumeToken: json.readStringOrNull('resumeToken'),
    joinCode: json.readStringOrNull('joinCode'),
    clockOffsetMicros: json.readInt('clockOffsetMicros'),
    roundTripMicros: json.readInt('roundTripMicros'),
    snapshotDeltas: json.readBool('snapshotDeltas', orElse: false),
    partDeltas: json.readBool('partDeltas', orElse: false),
    reportsReady: json.readBool('reportsReady', orElse: false),
    diagnosticLog: _logId(json),
  );

  static const String _type = 'join';

  /// Display name chosen by the participant.
  final String name;

  /// Optional team to score for.
  final String? teamId;

  final String? newTeamName;

  /// Previously assigned player id, used to survive a reconnect.
  final String? resumePlayerId;
  final String? resumeToken;
  final String? joinCode;

  /// Offset measured during the HTTP handshake.
  final int clockOffsetMicros;

  /// Round trip time of the best handshake probe.
  final int roundTripMicros;

  /// Whether the client answers a held buzzer with [BuzzerReadyMessage];
  /// without it the host does not wait for this device (#231).
  final bool reportsReady;

  /// Name of the technical log this device keeps and can send (#227); `null`
  /// for apps without one.
  final String? diagnosticLog;

  /// Whether the client applies [RosterDelta]s (#152). Hosts that do not know
  /// the key send the whole roster in every snapshot, as before.
  final bool snapshotDeltas;

  /// Whether the client applies [GameDelta.parts] (#216). Without it a
  /// Meme-Party travels whole with every rating.
  final bool partDeltas;

  @override
  JsonMap toJson() => {
    'type': _type,
    'name': name,
    'teamId': teamId,
    'newTeamName': newTeamName,
    'resumePlayerId': resumePlayerId,
    'resumeToken': resumeToken,
    'joinCode': joinCode,
    'clockOffsetMicros': clockOffsetMicros,
    'roundTripMicros': roundTripMicros,
    if (snapshotDeltas) 'snapshotDeltas': true,
    if (partDeltas) 'partDeltas': true,
    if (reportsReady) 'reportsReady': true,
    'log': ?diagnosticLog,
  };

  @override
  List<Object?> get props => [
    snapshotDeltas,
    partDeltas,
    reportsReady,
    diagnosticLog,
    name,
    teamId,
    newTeamName,
    resumePlayerId,
    resumeToken,
    joinCode,
    clockOffsetMicros,
    roundTripMicros,
  ];
}

/// Re-runs the clock handshake over the already open socket.
final class SyncPing extends ClientMessage {
  /// Creates a ping stamped with the client clock.
  const SyncPing({required this.clientSentAtMicros});

  /// Restores the ping from [json].
  factory SyncPing.fromJson(JsonMap json) =>
      SyncPing(clientSentAtMicros: json.readInt('clientSentAtMicros'));

  static const String _type = 'syncPing';

  /// `t0` of the probe.
  final int clientSentAtMicros;

  @override
  JsonMap toJson() => {'type': _type, 'clientSentAtMicros': clientSentAtMicros};

  @override
  List<Object?> get props => [clientSentAtMicros];
}

/// Publishes a refreshed clock estimate to the host.
final class ClockReport extends ClientMessage {
  /// Creates a clock report.
  const ClockReport({
    required this.clockOffsetMicros,
    required this.roundTripMicros,
    this.jitterMicros = 0,
  });

  /// Restores the report from [json].
  factory ClockReport.fromJson(JsonMap json) => ClockReport(
    clockOffsetMicros: json.readInt('clockOffsetMicros'),
    roundTripMicros: json.readInt('roundTripMicros'),
    jitterMicros: json.readInt('jitterMicros'),
  );

  static const String _type = 'clockReport';

  /// Current `client - host` offset.
  final int clockOffsetMicros;

  /// Round trip time backing the offset.
  final int roundTripMicros;

  /// How far the best probes disagree, 0 from older clients.
  final int jitterMicros;

  @override
  JsonMap toJson() => {
    'type': _type,
    'clockOffsetMicros': clockOffsetMicros,
    'roundTripMicros': roundTripMicros,
    'jitterMicros': jitterMicros,
  };

  @override
  List<Object?> get props => [clockOffsetMicros, roundTripMicros, jitterMicros];
}

/// Carries any [AnswerSubmission] — a choice or a buzzer press.
///
/// One envelope for every submission kind keeps the protocol stable when new
/// question types are added: the payload stays polymorphic and the host simply
/// pattern matches on it.
final class SubmissionMessage extends ClientMessage {
  /// Wraps [submission] for transport.
  const SubmissionMessage(this.submission);

  /// Restores the envelope from [json].
  factory SubmissionMessage.fromJson(JsonMap json) =>
      SubmissionMessage(AnswerSubmission.fromJson(json.readObject('payload')));

  static const String _type = 'submission';

  /// The wrapped submission.
  final AnswerSubmission submission;

  @override
  JsonMap toJson() => {'type': _type, 'payload': submission.toJson()};

  @override
  List<Object?> get props => [submission];
}

/// Reports input that is not sent yet, throttled by the client.
final class DraftMessage extends ClientMessage {
  const DraftMessage(this.draft);

  factory DraftMessage.fromJson(JsonMap json) =>
      DraftMessage(AnswerDraft.fromJson(json.readObject('payload')));

  static const String _type = 'draft';

  final AnswerDraft draft;

  @override
  JsonMap toJson() => {'type': _type, 'payload': draft.toJson()};

  @override
  List<Object?> get props => [draft];
}

/// Registers the connection as a read-only spectator, for example a TV.
///
/// A spectator is **not** a player: it creates no roster entry, needs no clock
/// handshake, cannot submit answers and only receives the redacted snapshots.
final class WatchRequest extends ClientMessage {
  /// Creates a watch request.
  const WatchRequest({
    this.joinCode,
    this.snapshotDeltas = false,
    this.diagnosticLog,
  });
  final String? joinCode;

  /// See [JoinRequest.snapshotDeltas].
  final bool snapshotDeltas;

  /// See [JoinRequest.diagnosticLog].
  final String? diagnosticLog;

  static const String _type = 'watch';

  @override
  JsonMap toJson() => {
    'type': _type,
    if (joinCode != null) 'joinCode': joinCode,
    if (snapshotDeltas) 'snapshotDeltas': true,
    'log': ?diagnosticLog,
  };

  @override
  List<Object?> get props => [joinCode, snapshotDeltas, diagnosticLog];
}

/// A client whose game or roster no longer fits a delta asks for the whole
/// game and roster with the next snapshot (#152). Only sent to hosts that sent
/// deltas.
final class SnapshotResyncRequest extends ClientMessage {
  const SnapshotResyncRequest();

  static const String type = 'snapshotResync';

  @override
  JsonMap toJson() => {'type': type};

  @override
  List<Object?> get props => const [];
}

/// A TV tells whether its browser refuses to start media with sound.
final class MediaBlockedReport extends ClientMessage {
  const MediaBlockedReport(this.blocked);

  static const String _type = 'mediaBlocked';

  final bool blocked;

  @override
  JsonMap toJson() => {'type': _type, 'blocked': blocked};

  @override
  List<Object?> get props => [blocked];
}

/// How far this device got with preloading the media of the quiz.
final class MediaPreloadReport extends ClientMessage {
  const MediaPreloadReport(this.status);

  static const String _type = 'mediaPreload';

  final MediaPreloadStatus status;

  @override
  JsonMap toJson() => {'type': _type, 'status': status.toJson()};

  @override
  List<Object?> get props => [status];
}

/// Announces a graceful disconnect.
final class LeaveNotice extends ClientMessage {
  /// Creates a leave notice.
  const LeaveNotice();

  static const String _type = 'leave';

  @override
  JsonMap toJson() => const {'type': _type};

  @override
  List<Object?> get props => const [];
}

/// A message sent from the embedded host to a client.
sealed class ServerMessage extends Equatable {
  /// Const constructor for the sealed hierarchy.
  const ServerMessage();

  /// Serializes the message.
  JsonMap toJson();

  /// Encodes the message as a web socket text frame.
  String encode() => jsonEncode(toJson());

  /// Restores a message from [json].
  static ServerMessage fromJson(JsonMap json) => switch (json.readString(
    'type',
  )) {
    WelcomeMessage._type => WelcomeMessage.fromJson(json),
    'lobbySnapshot' => LobbySnapshotMessage(
      teams: json.readMap('teams', Team.fromJson),
      requiresTeam: json.readBool('requiresTeam'),
      codeRequired: json['codeRequired'] == true,
      locked: json['locked'] == true,
      requireApproval: json['requireApproval'] == true,
      allowTeamCreation: json['allowTeamCreation'] != false,
      solo: json['solo'] == true,
    ),
    'admissionPending' => AdmissionPendingMessage(
      avatars: json.readBool('avatars'),
    ),
    JoinQueuedMessage.type => JoinQueuedMessage(
      position: json.readInt('position'),
      waitMillis: json.readIntOrNull('waitMillis'),
    ),
    JoinAcceptedMessage._type => JoinAcceptedMessage.fromJson(json),
    WatchAcceptedMessage._type => WatchAcceptedMessage(
      accessToken: json.readStringOrNull('accessToken'),
      memePictures: json.readBool('memePictures', orElse: false),
    ),
    GuestWifiMessage._type => GuestWifiMessage(
      json['wifi'] == null ? null : GuestWifi.fromJson(json.readObject('wifi')),
    ),
    DeviceCheckMessage._type => DeviceCheckMessage(
      json.readStringOrNull('checkId'),
    ),
    DiagnosticsMessage.type => DiagnosticsMessage(
      collect: json.readBool('collect'),
      after: json.readIntOrNull('after'),
    ),
    SyncPong._type => SyncPong.fromJson(json),
    GameSnapshotMessage._type => GameSnapshotMessage.fromJson(json),
    MediaGrantsMessage._type => MediaGrantsMessage(
      json.readList('grants', BlockGrant.fromJson),
    ),
    MediaPreloadMessage._type => MediaPreloadMessage(
      MediaPreloadManifest.fromJson(json.readObject('manifest')),
    ),
    TeamDraftsMessage._type => TeamDraftsMessage.fromJson(json),
    ReactionsMessage.type => ReactionsMessage([
      for (final name in json.readStringList('reactions'))
        ?Reaction.fromName(name),
    ]),
    ChatMessage.type => ChatMessage(
      json.readList('entries', ChatEntry.fromJson),
    ),
    TeamChatMessage.type => TeamChatMessage(
      json.readList('entries', ChatEntry.fromJson),
    ),
    UploadDoneMessage.type => UploadDoneMessage(
      uploadId: json.readString('uploadId'),
      assetId: json.readStringOrNull('assetId'),
    ),
    CoHostAcceptedMessage.type => CoHostAcceptedMessage(
      CoHostRights.fromName(json.readStringOrNull('rights')),
    ),
    CoHostSnapshotMessage.type => CoHostSnapshotMessage(
      game: GameState.fromJson(json.readObject('game')),
      notice: json.readStringOrNull('notice'),
    ),
    ProtocolErrorMessage._type => ProtocolErrorMessage.fromJson(json),
    final unknown => throw JsonContractException(
      'Unknown server message "$unknown".',
    ),
  };

  /// Decodes a raw web socket frame.
  static ServerMessage decode(String raw) =>
      fromJson(jsonDecode(raw) as JsonMap);
}

/// Sent immediately after the socket upgrade, before the join handshake.
final class WelcomeMessage extends ServerMessage {
  /// Creates a welcome frame.
  const WelcomeMessage({
    required this.connectionId,
    required this.hostTimeMicros,
    required this.serverName,
  });

  /// Restores the frame from [json].
  factory WelcomeMessage.fromJson(JsonMap json) => WelcomeMessage(
    connectionId: json.readString('connectionId'),
    hostTimeMicros: json.readInt('hostTimeMicros'),
    serverName: json.readString('serverName'),
  );

  static const String _type = 'welcome';

  /// Transport level connection identifier.
  final String connectionId;

  /// Host clock at the time of the upgrade.
  final int hostTimeMicros;

  /// Friendly name of the hosting device.
  final String serverName;

  @override
  JsonMap toJson() => {
    'type': _type,
    'connectionId': connectionId,
    'hostTimeMicros': hostTimeMicros,
    'serverName': serverName,
  };

  @override
  List<Object?> get props => [connectionId, hostTimeMicros, serverName];
}

/// Confirms a [JoinRequest] and assigns the authoritative player id.
final class JoinAcceptedMessage extends ServerMessage {
  /// Creates a join confirmation.
  const JoinAcceptedMessage({
    required this.playerId,
    required this.hostTimeMicros,
    this.resumeToken,
    this.accessToken,
    this.avatars = false,
  });

  /// Restores the frame from [json].
  factory JoinAcceptedMessage.fromJson(JsonMap json) => JoinAcceptedMessage(
    playerId: json.readString('playerId'),
    hostTimeMicros: json.readInt('hostTimeMicros'),
    resumeToken: json.readStringOrNull('resumeToken'),
    accessToken: json.readStringOrNull('accessToken'),
    avatars: json.readBool('avatars'),
  );

  static const String _type = 'joinAccepted';

  /// Identifier every later submission is attributed to.
  final String playerId;
  final String? resumeToken;
  final String? accessToken;

  /// Host clock at the time of the confirmation.
  final int hostTimeMicros;

  /// Whether this host takes pictures of the players (#167).
  final bool avatars;

  @override
  JsonMap toJson() => {
    'type': _type,
    'playerId': playerId,
    'resumeToken': resumeToken,
    'accessToken': accessToken,
    'hostTimeMicros': hostTimeMicros,
    if (avatars) 'avatars': true,
  };

  @override
  List<Object?> get props => [
    playerId,
    hostTimeMicros,
    resumeToken,
    accessToken,
    avatars,
  ];
}

/// Confirms a [WatchRequest]; the first snapshot follows immediately.
final class WatchAcceptedMessage extends ServerMessage {
  /// Creates a watch confirmation.
  const WatchAcceptedMessage({this.accessToken, this.memePictures = false});
  final String? accessToken;

  /// Whether the host serves the meme pictures a TV shows (a LAN host, #192).
  final bool memePictures;

  static const String _type = 'watchAccepted';

  @override
  JsonMap toJson() => {
    'type': _type,
    if (accessToken != null) 'accessToken': accessToken,
    if (memePictures) 'memePictures': true,
  };

  @override
  List<Object?> get props => [accessToken, memePictures];
}

/// Guest Wi-Fi the LAN host shows on TV screens; `null` hides the code.
///
/// Sent to spectators only, never to players and never through the relay.
final class GuestWifiMessage extends ServerMessage {
  /// Creates the announcement.
  const GuestWifiMessage(this.wifi);

  static const String _type = 'guestWifi';

  /// Credentials to show, or `null`.
  final GuestWifi? wifi;

  @override
  JsonMap toJson() => {'type': _type, 'wifi': wifi?.toJson()};

  @override
  List<Object?> get props => [wifi];
}

/// Answers a [SyncPing] and closes one clock probe.
final class SyncPong extends ServerMessage {
  /// Creates a pong frame.
  const SyncPong({
    required this.clientSentAtMicros,
    required this.hostTimeMicros,
  });

  /// Restores the frame from [json].
  factory SyncPong.fromJson(JsonMap json) => SyncPong(
    clientSentAtMicros: json.readInt('clientSentAtMicros'),
    hostTimeMicros: json.readInt('hostTimeMicros'),
  );

  static const String _type = 'syncPong';

  /// `t0` echoed back so the client can match the probe.
  final int clientSentAtMicros;

  /// `t1` measured on the host clock.
  final int hostTimeMicros;

  @override
  JsonMap toJson() => {
    'type': _type,
    'clientSentAtMicros': clientSentAtMicros,
    'hostTimeMicros': hostTimeMicros,
  };

  @override
  List<Object?> get props => [clientSentAtMicros, hostTimeMicros];
}

/// Lets a device open encrypted media on the server (#228). Sent only over
/// the encrypted connection of an internet room.
final class MediaGrantsMessage extends ServerMessage {
  /// Hands over [grants].
  const MediaGrantsMessage(this.grants);

  static const String _type = 'mediaGrants';

  /// Only for media the receiver may show now.
  final List<BlockGrant> grants;

  @override
  JsonMap toJson() => {
    'type': _type,
    'grants': [for (final grant in grants) grant.toJson()],
  };

  @override
  List<Object?> get props => [grants];
}

/// The encrypted media a guest may preload; sent once after joining.
final class MediaPreloadMessage extends ServerMessage {
  const MediaPreloadMessage(this.manifest);

  static const String _type = 'mediaPreload';

  final MediaPreloadManifest manifest;

  @override
  JsonMap toJson() => {'type': _type, 'manifest': manifest.toJson()};

  @override
  List<Object?> get props => [manifest];
}

/// Broadcasts the redacted session state after every engine transition.
final class GameSnapshotMessage extends ServerMessage {
  /// Wraps [game] for transport.
  const GameSnapshotMessage(
    this.game, {
    this.ownSubmissionAccepted,
    this.answers,
    this.mediaKeys = const [],
    this.encodedGame,
    this.roster,
    this.gameDelta,
    this.rawGame,
  });

  /// `jsonEncode(game.toJson())`, when the sender already has it: a host
  /// sends the same game to many players and encodes it once (#121).
  final String? encodedGame;

  /// Restores the frame from [json].
  factory GameSnapshotMessage.fromJson(JsonMap json) {
    final delta = switch (json.readObjectOrNull('gameDelta')) {
      final value? => GameDelta.fromJson(value),
      null => null,
    };
    return GameSnapshotMessage(
      // A delta carries only the changed fields; the client merges them
      // with the game it holds before reading it (see [rawGame]).
      delta == null
          ? GameState.fromJson(json.readObject('game'))
          : const GameState(),
      rawGame: delta == null ? null : json.readObject('game'),
      gameDelta: delta,
      ownSubmissionAccepted: json['ownSubmissionAccepted'] == null
          ? null
          : json.readBool('ownSubmissionAccepted'),
      answers: switch (json.readObjectOrNull('answers')) {
        final value? => PlayerAnswers.fromJson(value),
        null => null,
      },
      mediaKeys: json['mediaKeys'] == null
          ? const []
          : json.readList('mediaKeys', MediaPreloadKey.fromJson),
      roster: switch (json.readObjectOrNull('roster')) {
        final value? => RosterDelta.fromJson(value),
        null => null,
      },
    );
  }

  static const String _type = 'snapshot';

  /// The player facing session snapshot.
  final GameState game;
  final bool? ownSubmissionAccepted;

  /// Answers only this player may see; `null` for spectators and from hosts
  /// of older versions.
  final PlayerAnswers? answers;

  /// Keys of the preloaded media guests may see now (see
  /// [MediaPreloadMessage]); never one of a hidden medium.
  final List<MediaPreloadKey> mediaKeys;

  /// Set when the game travels without its players (#152): the client keeps
  /// the roster and applies this change to it. Only for clients that asked
  /// for it ([JoinRequest.snapshotDeltas]).
  final RosterDelta? roster;

  /// Set when [encodedGame] holds only the fields of the guest game that
  /// changed since [GameDelta.base] (#152); the host always encodes such a
  /// frame itself. Received, the fields are in [rawGame] and [game] is empty
  /// until the client merged them.
  final GameDelta? gameDelta;

  /// The `game` object of a received delta frame, unread.
  final JsonMap? rawGame;

  @override
  JsonMap toJson() => {
    'type': _type,
    'game': rawGame ?? game.toJson(),
    if (gameDelta != null) 'gameDelta': gameDelta!.toJson(),
    if (ownSubmissionAccepted != null)
      'ownSubmissionAccepted': ownSubmissionAccepted,
    if (answers != null) 'answers': answers!.toJson(),
    if (mediaKeys.isNotEmpty)
      'mediaKeys': [for (final key in mediaKeys) key.toJson()],
    if (roster != null) 'roster': roster!.toJson(),
  };

  @override
  String encode() => encodeSpliced()?.joined ?? super.encode();

  /// The frame in three parts around the shared [encodedGame], or `null`
  /// without one. A relay host sends the shared part once for many guests
  /// (#152).
  SplicedFrame? encodeSpliced() {
    final encoded = encodedGame;
    if (encoded == null) return null;
    // The same frame as `jsonEncode(toJson())`, with the game spliced in.
    final rest = jsonEncode({
      if (ownSubmissionAccepted != null)
        'ownSubmissionAccepted': ownSubmissionAccepted,
      if (answers != null) 'answers': answers!.toJson(),
      if (mediaKeys.isNotEmpty)
        'mediaKeys': [for (final key in mediaKeys) key.toJson()],
      if (roster != null) 'roster': roster!.toJson(),
      if (gameDelta != null) 'gameDelta': gameDelta!.toJson(),
    });
    return SplicedFrame(
      head: '{"type":"$_type","game":',
      shared: encoded,
      tail: rest == '{}' ? '}' : ',${rest.substring(1)}',
    );
  }

  @override
  List<Object?> get props => [
    game,
    ownSubmissionAccepted,
    answers,
    mediaKeys,
    roster,
    gameDelta,
    rawGame,
  ];
}

/// Which fields of the guest game a snapshot carries (#152): with [base] the
/// top-level fields that changed since the client's revision [base] (the
/// others are as the client has them, [removed] ones are gone), without it
/// the whole game.
final class GameDelta extends Equatable {
  const GameDelta({
    required this.revision,
    this.base,
    this.removed = const [],
    this.parts = const {},
  });

  factory GameDelta.fromJson(JsonMap json) => GameDelta(
    revision: json.readInt('revision'),
    base: json.readIntOrNull('base'),
    removed: json['removed'] == null
        ? const []
        : json.readStringList('removed'),
    parts: switch (json.readObjectOrNull('parts')) {
      final value? => {
        for (final field in value.keys) field: value.readStringList(field),
      },
      null => const {},
    },
  );

  final int revision;
  final int? base;
  final List<String> removed;

  /// Fields that carry only what changed inside of them (#216), with the
  /// keys that are gone there: the state of a Meme-Party holds every meme of
  /// the evening, and a rating changes a few bytes of it. Only for clients
  /// that asked for it ([JoinRequest.partDeltas]).
  final Map<String, List<String>> parts;

  /// [held] (the game JSON at [base]) with [fields] of this delta applied.
  JsonMap applyTo(JsonMap held, JsonMap fields) {
    if (base == null) return {...fields};
    final next = {...held, ...fields}
      ..removeWhere((key, _) => removed.contains(key));
    for (final MapEntry(key: field, value: gone) in parts.entries) {
      next[field] = {
        if (held[field] case final JsonMap before) ...before,
        if (fields[field] case final JsonMap changed) ...changed,
      }..removeWhere((key, _) => gone.contains(key));
    }
    return next;
  }

  JsonMap toJson() => {
    'revision': revision,
    if (base != null) 'base': base,
    if (removed.isNotEmpty) 'removed': removed,
    if (parts.isNotEmpty) 'parts': parts,
  };

  @override
  List<Object?> get props => [revision, base, removed, parts];
}

/// A web socket frame as `head + shared + tail`: many connections get the
/// same [shared] part (the guest game of one broadcast), so a relay host
/// sends it once and the relay joins the parts per guest (#152).
final class SplicedFrame {
  const SplicedFrame({
    required this.head,
    required this.shared,
    required this.tail,
  });

  final String head;
  final String shared;
  final String tail;

  /// The whole frame.
  String get joined => '$head$shared$tail';
}

/// The change of the roster since the revision a client holds (#152).
///
/// A snapshot carrying one has an empty `players` map; the client applies the
/// change to its own copy. Each join used to send every player to every
/// device, so a filling room cost players² per join.
final class RosterDelta extends Equatable {
  const RosterDelta({
    required this.revision,
    this.base,
    this.upsert = const [],
    this.remove = const [],
  });

  factory RosterDelta.fromJson(JsonMap json) => RosterDelta(
    revision: json.readInt('revision'),
    base: json.readIntOrNull('base'),
    upsert: json['upsert'] == null
        ? const []
        : json.readList('upsert', Player.fromJson),
    remove: json['remove'] == null ? const [] : json.readStringList('remove'),
  );

  /// The roster revision after applying the change.
  final int revision;

  /// The revision the change starts from; `null` replaces the whole roster
  /// with [upsert].
  final int? base;

  /// New and changed players.
  final List<Player> upsert;

  /// Ids of players who left the roster.
  final List<String> remove;

  /// Whether [upsert] is the whole roster.
  bool get isFull => base == null;

  /// [current] (the roster at [base]) with this change applied.
  Map<String, Player> applyTo(Map<String, Player> current) => {
    if (!isFull)
      for (final entry in current.entries)
        if (!remove.contains(entry.key)) entry.key: entry.value,
    for (final player in upsert) player.id: player,
  };

  JsonMap toJson() => {
    'revision': revision,
    if (base != null) 'base': base,
    if (upsert.isNotEmpty) 'upsert': [for (final p in upsert) p.toJson()],
    if (remove.isNotEmpty) 'remove': remove,
  };

  @override
  List<Object?> get props => [revision, base, upsert, remove];
}

/// What the members of the own team enter right now. Sent only to them, never
/// part of a snapshot.
final class TeamDraftsMessage extends ServerMessage {
  const TeamDraftsMessage({
    required this.questionId,
    required this.roundStartedAt,
    required this.drafts,
  });

  factory TeamDraftsMessage.fromJson(JsonMap json) => TeamDraftsMessage(
    questionId: json.readString('questionId'),
    roundStartedAt: json.readInt('roundStartedAt'),
    drafts: json.readList('drafts', AnswerDraft.fromJson),
  );

  static const String _type = 'teamDrafts';

  final String questionId;
  final int roundStartedAt;
  final List<AnswerDraft> drafts;

  @override
  JsonMap toJson() => {
    'type': _type,
    'questionId': questionId,
    'roundStartedAt': roundStartedAt,
    'drafts': [for (final draft in drafts) draft.toJson()],
  };

  @override
  List<Object?> get props => [questionId, roundStartedAt, drafts];
}

/// Reports a rejected frame without tearing the connection down.
final class ProtocolErrorMessage extends ServerMessage {
  /// Creates an error frame.
  const ProtocolErrorMessage({required this.code, required this.message});

  /// Restores the frame from [json].
  factory ProtocolErrorMessage.fromJson(JsonMap json) => ProtocolErrorMessage(
    code: json.readString('code'),
    message: json.readString('message'),
  );

  static const String _type = 'error';

  /// Machine readable error code.
  final String code;

  /// Human readable explanation.
  final String message;

  @override
  JsonMap toJson() => {'type': _type, 'code': code, 'message': message};

  @override
  List<Object?> get props => [code, message];
}

final class LobbyRequest extends ClientMessage {
  const LobbyRequest();
  @override
  JsonMap toJson() => const {'type': 'lobby'};
  @override
  List<Object?> get props => const [];
}

final class RenameTeamMessage extends ClientMessage {
  const RenameTeamMessage({required this.name});
  final String name;
  @override
  JsonMap toJson() => {'type': 'renameTeam', 'name': name};
  @override
  List<Object?> get props => [name];
}

final class LobbySnapshotMessage extends ServerMessage {
  const LobbySnapshotMessage({
    required this.teams,
    this.requiresTeam = false,
    this.codeRequired = false,
    this.locked = false,
    this.requireApproval = false,
    this.allowTeamCreation = true,
    this.solo = false,
  });

  /// Whether everybody plays alone (Meme-Party): there is no team to choose.
  final bool solo;
  final Map<String, Team> teams;
  final bool requiresTeam;
  final bool codeRequired;
  final bool locked;
  final bool requireApproval;

  /// Whether a joining player may create a team (`GameState.allowTeamCreation`).
  final bool allowTeamCreation;
  @override
  JsonMap toJson() => {
    'type': 'lobbySnapshot',
    'teams': teams.map((id, team) => MapEntry(id, team.toJson())),
    'requiresTeam': requiresTeam,
    'codeRequired': codeRequired,
    'locked': locked,
    'requireApproval': requireApproval,
    'allowTeamCreation': allowTeamCreation,
    if (solo) 'solo': true,
  };
  @override
  List<Object?> get props => [
    solo,
    teams,
    requiresTeam,
    codeRequired,
    locked,
    requireApproval,
    allowTeamCreation,
  ];
}

final class AdmissionPendingMessage extends ServerMessage {
  const AdmissionPendingMessage({this.avatars = false});

  /// Whether the host shows a picture with the request (#167).
  final bool avatars;

  @override
  JsonMap toJson() => {
    'type': 'admissionPending',
    if (avatars) 'avatars': true,
  };
  @override
  List<Object?> get props => [avatars];
}

/// Tells a joining device that its request waits behind others (#152): many
/// devices asked at the same moment and the host lets them in one after the
/// other. Sent again whenever the place changes noticeably; the join is
/// answered with [JoinAcceptedMessage] (or an error) as before.
///
/// Clients older than 1.9.0 do not know this message and ignore it (every
/// unknown server message is dropped); they simply keep waiting.
final class JoinQueuedMessage extends ServerMessage {
  /// Creates the notice.
  const JoinQueuedMessage({required this.position, this.waitMillis});

  /// Wire tag.
  static const type = 'joinQueued';

  /// Place in the line, 1 = next.
  final int position;

  /// The host's estimate of the wait in milliseconds, from the joins it
  /// just served; `null` while it has none.
  final int? waitMillis;

  @override
  JsonMap toJson() => {
    'type': type,
    'position': position,
    'waitMillis': ?waitMillis,
  };

  @override
  List<Object?> get props => [position, waitMillis];
}

final class PokerWagerMessage extends ClientMessage {
  const PokerWagerMessage({
    required this.wager,
    this.questionId,
    this.roundStartedAt,
  });

  /// The question, when the player knows it.
  final String? questionId;

  /// Start of the round on stage: while teams bet on a category the question
  /// is still hidden from guests.
  final int? roundStartedAt;
  final int wager;
  @override
  JsonMap toJson() => {
    'type': 'pokerWager',
    if (questionId != null) 'questionId': questionId,
    if (roundStartedAt != null) 'roundStartedAt': roundStartedAt,
    'wager': wager,
  };
  @override
  List<Object?> get props => [questionId, roundStartedAt, wager];
}

/// A player plays a joker for their team in the question on stage.
final class UseJokerMessage extends ClientMessage {
  const UseJokerMessage({
    required this.roundStartedAt,
    required this.jokerId,
    this.targetTeamId,
  });

  static const String _type = 'useJoker';

  /// Start of the round on stage; guests do not know the question during
  /// the category phase.
  final int roundStartedAt;
  final String jokerId;
  final String? targetTeamId;

  @override
  JsonMap toJson() => {
    'type': _type,
    'roundStartedAt': roundStartedAt,
    'jokerId': jokerId,
    if (targetTeamId != null) 'targetTeamId': targetTeamId,
  };

  @override
  List<Object?> get props => [roundStartedAt, jokerId, targetTeamId];
}

final class JeopardyPickMessage extends ClientMessage {
  const JeopardyPickMessage(this.questionId);
  final String questionId;
  @override
  JsonMap toJson() => {'type': 'jeopardyPick', 'questionId': questionId};
  @override
  List<Object?> get props => [questionId];
}

final class DailyDoubleWagerMessage extends ClientMessage {
  const DailyDoubleWagerMessage({
    required this.questionId,
    required this.wager,
  });
  final String questionId;
  final int wager;
  @override
  JsonMap toJson() => {
    'type': 'dailyDoubleWager',
    'questionId': questionId,
    'wager': wager,
  };
  @override
  List<Object?> get props => [questionId, wager];
}

/// Asks every player device to confirm it by a tap (technical check), or
/// ends the request when [checkId] is `null`. Never touches the game.
final class DeviceCheckMessage extends ServerMessage {
  /// Creates the request.
  const DeviceCheckMessage(this.checkId);

  static const String _type = 'deviceCheck';

  /// Identifier of the running check, `null` when it ended.
  final String? checkId;

  @override
  JsonMap toJson() => {'type': _type, 'checkId': checkId};

  @override
  List<Object?> get props => [checkId];
}

/// A player confirms the device check [checkId] by a tap.
final class DeviceCheckReply extends ClientMessage {
  /// Creates the confirmation.
  const DeviceCheckReply(this.checkId);

  static const String _type = 'deviceCheckReply';

  /// The check that is confirmed.
  final String checkId;

  @override
  JsonMap toJson() => {'type': _type, 'checkId': checkId};

  @override
  List<Object?> get props => [checkId];
}

/// A player sends a live reaction (#106).
final class ReactionMessage extends ClientMessage {
  const ReactionMessage(this.reaction);

  static const String type = 'reaction';

  final Reaction reaction;

  @override
  JsonMap toJson() => {'type': type, 'reaction': reaction.name};

  @override
  List<Object?> get props => [reaction];
}

/// A player writes in the chat (#112).
final class ChatPostMessage extends ClientMessage {
  const ChatPostMessage(this.text);

  static const String type = 'chatPost';

  final String text;

  @override
  JsonMap toJson() => {'type': type, 'text': text};

  @override
  List<Object?> get props => [text];
}

/// A message for the own team only (#189). A type of its own, so a host
/// that does not know it refuses it instead of showing it to everybody.
final class TeamChatPostMessage extends ClientMessage {
  const TeamChatPostMessage(this.text);

  static const String type = 'teamChatPost';

  final String text;

  @override
  JsonMap toJson() => {'type': type, 'text': text};

  @override
  List<Object?> get props => [text];
}

/// Reactions of the last moment, anonymous, for the TV (#106).
final class ReactionsMessage extends ServerMessage {
  const ReactionsMessage(this.reactions);

  static const String type = 'reactions';

  final List<Reaction> reactions;

  @override
  JsonMap toJson() => {
    'type': type,
    'reactions': [for (final reaction in reactions) reaction.name],
  };

  @override
  List<Object?> get props => [reactions];
}

/// The chat as it is now (#112): players, and TVs when the host shows it.
final class ChatMessage extends ServerMessage {
  const ChatMessage(this.entries);

  static const String type = 'chat';

  final List<ChatEntry> entries;

  @override
  JsonMap toJson() => {
    'type': type,
    'entries': [for (final entry in entries) entry.toJson()],
  };

  @override
  List<Object?> get props => [entries];
}

/// The chat of the player's team as it is now (#189); only to its members,
/// empty for a player without one.
final class TeamChatMessage extends ServerMessage {
  const TeamChatMessage(this.entries);

  static const String type = 'teamChat';

  final List<ChatEntry> entries;

  @override
  JsonMap toJson() => {
    'type': type,
    'entries': [for (final entry in entries) entry.toJson()],
  };

  @override
  List<Object?> get props => [entries];
}

/// A device asks to remote-control the game with the host's token (#98).
final class CoHostRequest extends ClientMessage {
  const CoHostRequest(this.token, {this.diagnosticLog});

  static const String type = 'coHost';

  final String token;

  /// See [JoinRequest.diagnosticLog].
  final String? diagnosticLog;

  @override
  JsonMap toJson() => {'type': type, 'token': token, 'log': ?diagnosticLog};

  @override
  List<Object?> get props => [token, diagnosticLog];
}

/// A remote control command of a co-host.
final class CoHostCommandMessage extends ClientMessage {
  const CoHostCommandMessage(this.command);

  static const String type = 'coHostCommand';

  final CoHostCommand command;

  @override
  JsonMap toJson() => {'type': type, 'command': command.toJson()};

  @override
  List<Object?> get props => [jsonEncode(command.toJson())];
}

/// The host accepted a co-host with [rights].
final class CoHostAcceptedMessage extends ServerMessage {
  const CoHostAcceptedMessage(this.rights);

  static const String type = 'coHostAccepted';

  final CoHostRights rights;

  @override
  JsonMap toJson() => {'type': type, 'rights': rights.name};

  @override
  List<Object?> get props => [rights];
}

/// The game as the host sees it (without media bytes), only for co-hosts.
final class CoHostSnapshotMessage extends ServerMessage {
  const CoHostSnapshotMessage({required this.game, this.notice});

  static const String type = 'coHostSnapshot';

  final GameState game;

  /// Last notice of the engine (e.g. why a command was refused).
  final String? notice;

  @override
  JsonMap toJson() => {
    'type': type,
    'game': game.toJson(),
    if (notice != null) 'notice': notice,
  };

  @override
  List<Object?> get props => [game, notice];
}

/// One piece of a picture of a creative task (#101). Pictures travel in
/// pieces because a frame may carry at most 64 KB.
final class UploadChunkMessage extends ClientMessage {
  const UploadChunkMessage({
    required this.uploadId,
    required this.index,
    required this.count,
    required this.mimeType,
    required this.data,
  });

  static const String type = 'uploadChunk';

  /// Base64 characters per piece.
  static const chunkChars = 48000;

  /// Most pieces of one picture.
  static const maxChunks = 20;

  final String uploadId;
  final int index;
  final int count;
  final String mimeType;

  /// Base64 of this piece of the bytes.
  final String data;

  @override
  JsonMap toJson() => {
    'type': type,
    'uploadId': uploadId,
    'index': index,
    'count': count,
    'mimeType': mimeType,
    'data': data,
  };

  @override
  List<Object?> get props => [uploadId, index, count, mimeType, data];
}

/// The host stored a picture ([assetId]) or refused it (`null`).
final class UploadDoneMessage extends ServerMessage {
  const UploadDoneMessage({required this.uploadId, this.assetId});

  static const String type = 'uploadDone';

  final String uploadId;
  final String? assetId;

  @override
  JsonMap toJson() => {
    'type': type,
    'uploadId': uploadId,
    if (assetId != null) 'assetId': assetId,
  };

  @override
  List<Object?> get props => [uploadId, assetId];
}

/// A player votes for a gallery entry of a creative task (#101).
final class VoteMessage extends ClientMessage {
  const VoteMessage(this.entryId);

  static const String type = 'vote';

  final String entryId;

  @override
  JsonMap toJson() => {'type': type, 'entryId': entryId};

  @override
  List<Object?> get props => [entryId];
}

/// The own picture of the player (#167) as Base64 of a small JPEG, `null`
/// takes it back. Sent only to a host that said it takes pictures
/// ([JoinAcceptedMessage.avatars], [AdmissionPendingMessage.avatars]).
final class AvatarMessage extends ClientMessage {
  const AvatarMessage(this.data);

  static const String type = 'avatar';

  final String? data;

  @override
  JsonMap toJson() => {'type': type, 'data': data};

  @override
  List<Object?> get props => [data];
}

/// A press in the reaction game of the lobby (#174).
final class WarmupPressMessage extends ClientMessage {
  const WarmupPressMessage({
    required this.clientTimestampMicros,
    required this.clockOffsetMicros,
  });

  static const String type = 'warmupPress';

  final int clientTimestampMicros;
  final int clockOffsetMicros;

  /// The press on the host clock.
  int get hostTimestampMicros => clientTimestampMicros - clockOffsetMicros;

  @override
  JsonMap toJson() => {
    'type': type,
    'clientTimestampMicros': clientTimestampMicros,
    'clockOffsetMicros': clockOffsetMicros,
  };

  @override
  List<Object?> get props => [clientTimestampMicros, clockOffsetMicros];
}

/// A press in a duel (#234), for the signal the device showed.
final class DuelPressMessage extends ClientMessage {
  const DuelPressMessage({
    required this.signalAtMicros,
    required this.clientTimestampMicros,
    required this.clockOffsetMicros,
  });

  static const String type = 'duelPress';

  final int signalAtMicros;
  final int clientTimestampMicros;
  final int clockOffsetMicros;

  /// The press on the host clock.
  int get hostTimestampMicros => clientTimestampMicros - clockOffsetMicros;

  @override
  JsonMap toJson() => {
    'type': type,
    'signalAtMicros': signalAtMicros,
    'clientTimestampMicros': clientTimestampMicros,
    'clockOffsetMicros': clockOffsetMicros,
  };

  @override
  List<Object?> get props => [
    signalAtMicros,
    clientTimestampMicros,
    clockOffsetMicros,
  ];
}

/// This device shows the question and measured its clock, so the buzzer of
/// release [run] may open (#231).
final class BuzzerReadyMessage extends ClientMessage {
  const BuzzerReadyMessage(this.run);

  static const String type = 'buzzerReady';

  final int run;

  @override
  JsonMap toJson() => {'type': type, 'run': run};

  @override
  List<Object?> get props => [run];
}

/// A thumb for a played question after the quiz (#173), `null` to take it
/// back.
final class RateQuestionMessage extends ClientMessage {
  const RateQuestionMessage({required this.questionId, required this.up});

  static const String type = 'rateQuestion';

  final String questionId;
  final bool? up;

  @override
  JsonMap toJson() => {'type': type, 'questionId': questionId, 'up': up};

  @override
  List<Object?> get props => [questionId, up];
}

/// A Meme-Party action of a player (#116).
final class MemeMessage extends ClientMessage {
  const MemeMessage(this.action);

  static const String type = 'meme';

  final MemeAction action;

  @override
  JsonMap toJson() => {'type': type, 'action': action.toJson()};

  @override
  List<Object?> get props => [action];
}

/// What a player does in a Meme-Party.
sealed class MemeAction extends Equatable {
  const MemeAction();

  /// Wire form of the action.
  JsonMap toJson();

  /// Restores an action (deserialization boundary).
  static MemeAction fromJson(JsonMap json) => switch (json.readString('kind')) {
    'reroll' => const MemeRerollAction(),
    'submit' => MemeSubmitAction(
      entry: MemeEntry.fromJson(json.readObject('entry')),
      done: json.readBool('done'),
      suggestBoxes: json['suggestBoxes'] == true,
    ),
    'verdict' => MemeTemplateVerdictAction(
      imageId: json.readString('imageId'),
      verdict: switch (json.readStringOrNull('verdict')) {
        final name? => MemeTemplateVerdict.byName(name),
        null => null,
      },
    ),
    'rate' => MemeRateAction(
      votingIndex: json.readInt('votingIndex'),
      vote: MemeVote.byName(json.readString('vote')),
      buddy: json.readBool('buddy'),
    ),
    'guess' => MemeGuessAction(
      votingIndex: json.readInt('votingIndex'),
      authorId: json.readString('author'),
    ),
    'finaleVote' => MemeFinaleVoteAction(json.readString('author')),
    'sets' => MemeSetsAction(json.readList('available', MemeSetRef.fromJson)),
    final unknown => throw JsonContractException(
      'Unknown meme action "$unknown".',
    ),
  };
}

/// Draw another template.
final class MemeRerollAction extends MemeAction {
  const MemeRerollAction();
  @override
  JsonMap toJson() => {'kind': 'reroll'};
  @override
  List<Object?> get props => const [];
}

/// The caption (a draft unless [done]).
final class MemeSubmitAction extends MemeAction {
  const MemeSubmitAction({
    required this.entry,
    required this.done,
    this.suggestBoxes = false,
  });
  final MemeEntry entry;
  final bool done;

  /// Proposes the template's boxes plus the own extra boxes as its boxes.
  final bool suggestBoxes;
  @override
  JsonMap toJson() => {
    'kind': 'submit',
    'entry': entry.toJson(),
    'done': done,
    if (suggestBoxes) 'suggestBoxes': true,
  };
  @override
  List<Object?> get props => [entry, done, suggestBoxes];
}

/// The player's verdict on the template being captioned (`null` takes it
/// back).
final class MemeTemplateVerdictAction extends MemeAction {
  const MemeTemplateVerdictAction({required this.imageId, this.verdict});
  final String imageId;
  final MemeTemplateVerdict? verdict;
  @override
  JsonMap toJson() => {
    'kind': 'verdict',
    'imageId': imageId,
    if (verdict case final verdict?) 'verdict': verdict.name,
  };
  @override
  List<Object?> get props => [imageId, verdict];
}

/// The rating of the meme on stage.
final class MemeRateAction extends MemeAction {
  const MemeRateAction({
    required this.votingIndex,
    required this.vote,
    this.buddy = false,
  });
  final int votingIndex;
  final MemeVote vote;
  final bool buddy;
  @override
  JsonMap toJson() => {
    'kind': 'rate',
    'votingIndex': votingIndex,
    'vote': vote.name,
    'buddy': buddy,
  };
  @override
  List<Object?> get props => [votingIndex, vote, buddy];
}

/// Whom the player takes for the author of the meme on stage ("Wer war's?"),
/// empty for "no idea".
final class MemeGuessAction extends MemeAction {
  const MemeGuessAction({required this.votingIndex, required this.authorId});
  final int votingIndex;
  final String authorId;
  @override
  JsonMap toJson() => {
    'kind': 'guess',
    'votingIndex': votingIndex,
    'author': authorId,
  };
  @override
  List<Object?> get props => [votingIndex, authorId];
}

/// The favourite of the finale (#245): the meme of [authorId].
final class MemeFinaleVoteAction extends MemeAction {
  const MemeFinaleVoteAction(this.authorId);
  final String authorId;
  @override
  JsonMap toJson() => {'kind': 'finaleVote', 'author': authorId};
  @override
  List<Object?> get props => [authorId];
}

/// The meme sets this device holds.
final class MemeSetsAction extends MemeAction {
  const MemeSetsAction(this.available);
  final List<MemeSetRef> available;
  @override
  JsonMap toJson() => {
    'kind': 'sets',
    'available': [for (final ref in available) ref.toJson()],
  };
  @override
  List<Object?> get props => [available];
}

/// The log name of a join request; anything but a plain id counts as none.
String? _logId(JsonMap json) {
  final id = json['log'];
  return id is String && RegExp(r'^[A-Za-z0-9-]{1,40}$').hasMatch(id)
      ? id
      : null;
}

/// The host tells a device whether it collects technical logs (#227) and,
/// with [after], asks for the entries that follow that one. Only sent to
/// devices that named their log.
final class DiagnosticsMessage extends ServerMessage {
  const DiagnosticsMessage({required this.collect, this.after});

  static const String type = 'diagnostics';

  /// Whether the log of this device may leave it.
  final bool collect;

  /// The last entry the host has, `null` when it asks for nothing.
  final int? after;

  @override
  JsonMap toJson() => {'type': type, 'collect': collect, 'after': ?after};

  @override
  List<Object?> get props => [collect, after];
}

/// A piece of the technical log, the answer to one [DiagnosticsMessage].
/// The host takes one per request, so no device can flood it.
final class DiagnosticsChunkMessage extends ClientMessage {
  const DiagnosticsChunkMessage({
    required this.logId,
    required this.entries,
    required this.more,
    this.app = '',
    this.platform = '',
    this.dropped = 0,
  });

  factory DiagnosticsChunkMessage.fromJson(JsonMap json) =>
      DiagnosticsChunkMessage(
        logId: json.readString('log'),
        entries: json.readList('entries', DiagnosticEntry.fromJson),
        more: json.readBool('more'),
        app: json.readString('app'),
        platform: json.readString('platform'),
        dropped: json.readInt('dropped'),
      );

  static const String type = 'diagnosticsChunk';

  /// Most characters of entries in one piece; a frame carries at most 64 KB.
  static const maxChars = 16000;

  final String logId;

  /// The entries on the clock of the host.
  final List<DiagnosticEntry> entries;

  /// Whether the device has more.
  final bool more;

  /// Version of the app and what it runs on.
  final String app;
  final String platform;

  /// Entries the device had to drop.
  final int dropped;

  @override
  JsonMap toJson() => {
    'type': type,
    'log': logId,
    'entries': [for (final entry in entries) entry.toJson()],
    'more': more,
    'app': app,
    'platform': platform,
    'dropped': dropped,
  };

  @override
  List<Object?> get props => [logId, entries, more, app, platform, dropped];
}
