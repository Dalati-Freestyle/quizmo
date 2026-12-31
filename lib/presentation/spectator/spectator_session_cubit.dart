/// Spectator side controller: a read-only, self-healing view of the session.
library;

import '../../core/net/block_grants.dart';
import '../../core/net/media_preloader.dart';

import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../core/models/models.dart';
import '../../core/net/quiz_client.dart';
import '../../core/net/room_keys.dart';
import '../../core/net/sealed_channel.dart'
    show kRoomCodeNeeded, kRoomCodeWrong;
import '../../core/protocol/messages.dart';
import '../../core/sync/clock.dart';

/// Creates the [QuizClient] used by a [SpectatorSessionCubit].
typedef QuizClientFactory = QuizClient Function(Uri baseUri);

QuizClient _defaultClientFactory(Uri baseUri) => QuizClient(baseUri: baseUri);

/// UI state of the TV screen.
final class SpectatorSessionState extends Equatable {
  /// Creates a spectator state.
  const SpectatorSessionState({
    this.status = QuizClientStatus.disconnected,
    this.game,
    this.serverName,
    this.error,
    this.snapshotReceivedAt,
    this.reconnectAttempt = 0,
    this.extrapolateTime = true,
    this.mediaBaseUri,
    this.guestWifi,
    this.deviceCheckActive = false,
    this.chat = const [],
    this.needsJoinCode = false,
    this.needsRoomCode = false,
  });

  /// Whether the room is encrypted and this TV has no key yet (#228).
  final bool needsRoomCode;

  /// Whether the host asked this TV for the join code.
  final bool needsJoinCode;

  /// The chat, sent only while the host shows it on the TV (#112).
  final List<ChatEntry> chat;

  /// Connection lifecycle.
  final QuizClientStatus status;

  /// Latest redacted snapshot; kept across reconnects so the TV never goes
  /// blank because of a short Wi-Fi hiccup.
  final GameState? game;

  /// Friendly name of the host.
  final String? serverName;

  /// Message of the last failure.
  final String? error;

  /// Local instant at which [game] arrived, the anchor of the countdown.
  final DateTime? snapshotReceivedAt;

  /// How many reconnects were attempted since the last healthy connection.
  final int reconnectAttempt;
  final bool extrapolateTime;
  final Uri? mediaBaseUri;

  /// Guest Wi-Fi announced by a LAN host, shown as a second QR code.
  final GuestWifi? guestWifi;

  /// Whether the host's technical check currently runs a device test; the TV
  /// confirms it automatically and shows a short notice.
  final bool deviceCheckActive;

  /// Whether the socket is open and the host accepted the watch request.
  bool get isConnected => status == QuizClientStatus.connected;

  /// Time left for the running round, or `null` when no clock is ticking.
  ///
  /// The TV has no clock handshake, so the elapsed time is derived from the
  /// *host* timestamps inside the snapshot plus the local time that passed
  /// since the snapshot arrived. Both are durations, so the offset between the
  /// two wall clocks cancels out.
  Duration? remainingTime(DateTime now) {
    final game = this.game;
    final receivedAt = snapshotReceivedAt;
    final round = game?.round;
    final question = round?.question;
    final startedAt = round?.timerStartedAtHostMicros;
    if (game == null ||
        receivedAt == null ||
        round == null ||
        question == null ||
        !question.hasTimeLimit ||
        startedAt == null ||
        round.status != RoundStatus.acceptingAnswers) {
      return null;
    }
    final elapsed =
        Duration(microseconds: game.hostTimeMicros - startedAt) +
        (game.recoveryPaused || !extrapolateTime
            ? Duration.zero
            : now.difference(receivedAt));
    // Before a buzzer opens (#231) its clock has not started yet.
    final remaining =
        question.timeLimit - (elapsed.isNegative ? Duration.zero : elapsed);
    return remaining.isNegative ? Duration.zero : remaining;
  }

  /// Estimated host clock, see [remainingTime].
  int hostNowMicros(DateTime now) {
    final receivedAt = snapshotReceivedAt;
    final base = game?.hostTimeMicros ?? 0;
    return receivedAt == null || game!.recoveryPaused || !extrapolateTime
        ? base
        : base + now.difference(receivedAt).inMicroseconds;
  }

  /// Returns a copy with the given fields replaced.
  SpectatorSessionState copyWith({
    QuizClientStatus? status,
    GameState? game,
    String? serverName,
    String? error,
    DateTime? snapshotReceivedAt,
    int? reconnectAttempt,
    bool clearError = false,
    bool? extrapolateTime,
    Uri? mediaBaseUri,
    GuestWifi? guestWifi,
    bool clearGuestWifi = false,
    bool? deviceCheckActive,
    List<ChatEntry>? chat,
    bool? needsJoinCode,
    bool? needsRoomCode,
  }) => SpectatorSessionState(
    needsRoomCode: needsRoomCode ?? this.needsRoomCode,
    needsJoinCode: needsJoinCode ?? this.needsJoinCode,
    chat: chat ?? this.chat,
    deviceCheckActive: deviceCheckActive ?? this.deviceCheckActive,
    guestWifi: clearGuestWifi ? null : guestWifi ?? this.guestWifi,
    extrapolateTime: extrapolateTime ?? this.extrapolateTime,
    status: status ?? this.status,
    game: game ?? this.game,
    serverName: serverName ?? this.serverName,
    error: clearError ? null : error ?? this.error,
    snapshotReceivedAt: snapshotReceivedAt ?? this.snapshotReceivedAt,
    reconnectAttempt: reconnectAttempt ?? this.reconnectAttempt,
    mediaBaseUri: mediaBaseUri ?? this.mediaBaseUri,
  );

  @override
  List<Object?> get props => [
    status,
    game,
    serverName,
    error,
    snapshotReceivedAt,
    reconnectAttempt,
    extrapolateTime,
    mediaBaseUri,
    guestWifi,
    deviceCheckActive,
    chat,
    needsJoinCode,
    needsRoomCode,
  ];
}

/// Drives one TV screen: watch, and keep watching.
///
/// A TV runs unattended for hours, so unlike the player cubit this one never
/// gives up: whenever the socket closes or the host is unreachable it retries
/// with a growing back-off (capped at [maxReconnectDelay]).
class SpectatorSessionCubit extends Cubit<SpectatorSessionState> {
  /// Creates a controller that watches the host at [baseUri].
  SpectatorSessionCubit({
    required this.baseUri,
    QuizClientFactory clientFactory = _defaultClientFactory,
    this.reconnectDelay = const Duration(seconds: 2),
    this.maxReconnectDelay = const Duration(seconds: 10),
    DateTime Function() now = steadyNow,
  }) : _clientFactory = clientFactory,
       _now = now,
       super(const SpectatorSessionState());

  /// Base address of the host.
  final Uri baseUri;

  /// Back-off step between two reconnect attempts.
  final Duration reconnectDelay;

  /// Upper bound of the back-off.
  final Duration maxReconnectDelay;

  final QuizClientFactory _clientFactory;
  final DateTime Function() _now;

  /// Media of the quiz, preloaded encrypted in the lobby; a TV always
  /// preloads. Kept across reconnects.
  final MediaPreloader preloader = MediaPreloader();

  /// What the host lets this TV open of an encrypted room (#228).
  final BlockGrants blockGrants = BlockGrants();
  late final _preloadLink = MediaPreloadLink(preloader);

  QuizClient? _client;
  StreamSubscription<GameState>? _gameSubscription;
  StreamSubscription<void>? _clockSubscription;
  StreamSubscription<QuizClientStatus>? _statusSubscription;
  StreamSubscription<ProtocolErrorMessage>? _errorSubscription;
  StreamSubscription<GuestWifi?>? _guestWifiSubscription;
  StreamSubscription<String?>? _deviceCheckSubscription;
  StreamSubscription<List<Reaction>>? _reactionSubscription;
  StreamSubscription<List<ChatEntry>>? _chatSubscription;
  final _reactions = StreamController<List<Reaction>>.broadcast();

  /// Anonymous live reactions of the players (#106), across reconnects.
  Stream<List<Reaction>> get reactions => _reactions.stream;
  String? _joinCode;

  Future<void> setJoinCode(String code) {
    _joinCode = code;
    return reconnect();
  }

  /// See [QuizClient.tvMemeCredential].
  String? get memeCredential => _client?.tvMemeCredential;

  final Set<Object> _blockedMedia = {};

  /// Called when a player on this TV could (not) start by itself.
  void mediaBlocked(Object source, bool blocked) {
    final before = _blockedMedia.isNotEmpty;
    blocked ? _blockedMedia.add(source) : _blockedMedia.remove(source);
    if (before != _blockedMedia.isNotEmpty) {
      _client?.reportMediaBlocked(_blockedMedia.isNotEmpty);
    }
  }

  Timer? _retryTimer;
  var _attempt = 0;

  /// Opens the connection and starts watching.
  Future<void> start() => _connect();

  /// Drops the current connection and connects again right away.
  Future<void> reconnect() {
    _attempt = 0;
    return _connect();
  }

  @override
  Future<void> close() async {
    _retryTimer?.cancel();
    _retryTimer = null;
    await _teardown();
    await _reactions.close();
    _preloadLink.dispose();
    preloader.dispose();
    return super.close();
  }

  Future<void> _connect() async {
    if (isClosed) return;
    _retryTimer?.cancel();
    _retryTimer = null;
    await _teardown();
    if (isClosed) return;

    emit(
      state.copyWith(
        status: QuizClientStatus.connecting,
        reconnectAttempt: _attempt,
        clearError: true,
      ),
    );

    final client = _clientFactory(baseUri);
    _client = client;
    client.grants = blockGrants;
    _preloadLink.attach(client);
    _gameSubscription = client.games.listen(_onSnapshot);
    _clockSubscription = client.clockChanges.listen((_) => _onClock());
    _guestWifiSubscription = client.guestWifi.listen((wifi) {
      if (isClosed || _client != client) return;
      emit(state.copyWith(guestWifi: wifi, clearGuestWifi: wifi == null));
    });
    _reactionSubscription = client.reactions.listen((reactions) {
      if (!isClosed && _client == client) _reactions.add(reactions);
    });
    _chatSubscription = client.chat.listen((entries) {
      if (isClosed || _client != client) return;
      emit(state.copyWith(chat: entries));
    });
    _deviceCheckSubscription = client.deviceChecks.listen((checkId) {
      if (isClosed || _client != client) return;
      if (checkId != null) client.confirmDeviceCheck(checkId);
      emit(state.copyWith(deviceCheckActive: checkId != null));
    });
    _statusSubscription = client.statuses.listen(
      (status) => _onStatus(client, status),
    );
    _errorSubscription = client.errors.listen((error) {
      if (isClosed || _client != client) return;
      if (error.code == 'invalidCode') _joinCode = null;
      emit(
        state.copyWith(
          error: error.message,
          needsJoinCode:
              state.needsJoinCode ||
              const {'codeRequired', 'invalidCode'}.contains(error.code),
        ),
      );
    });

    try {
      await client.watch(joinCode: _joinCode);
    } on Object catch (error) {
      if (isClosed || _client != client) return;
      final code = error is JoinRejectedException ? error.code : null;
      if (code == kRoomCodeWrong) await RoomKeys.forget(baseUri);
      if (isClosed || _client != client) return;
      emit(
        state.copyWith(
          status: QuizClientStatus.failed,
          error: '$error',
          needsRoomCode: code == kRoomCodeNeeded || code == kRoomCodeWrong
              ? true
              : null,
        ),
      );
      _scheduleReconnect();
    }
  }

  void _onStatus(QuizClient client, QuizClientStatus status) {
    if (isClosed || _client != client) return;
    emit(
      state.copyWith(
        status: status,
        serverName: client.serverName,
        needsJoinCode: status == QuizClientStatus.connected ? false : null,
        needsRoomCode: status == QuizClientStatus.connected ? false : null,
      ),
    );
    switch (status) {
      case QuizClientStatus.connected:
        _attempt = 0;
      case QuizClientStatus.disconnected ||
          QuizClientStatus.failed ||
          QuizClientStatus.closed:
        _scheduleReconnect();
      case QuizClientStatus.connecting || QuizClientStatus.reconnecting:
        break;
    }
  }

  void _onSnapshot(GameState game) {
    if (isClosed) return;
    emit(
      state.copyWith(
        game: game,
        snapshotReceivedAt: _anchorOf(game),
        serverName: _client?.serverName,
        mediaBaseUri: _client?.mediaBaseUri,
      ),
    );
  }

  /// The local instant that belongs to the host time inside [game]: from the
  /// measured clock when there is one, else the moment it arrived.
  DateTime _anchorOf(GameState game) {
    final clock = _client?.clock;
    return clock == null || !clock.isSynced
        ? _now()
        : DateTime.fromMicrosecondsSinceEpoch(
            game.hostTimeMicros + clock.clockOffsetMicros,
          );
  }

  /// A new measurement, also after the TV slept: the countdown follows it.
  void _onClock() {
    final game = state.game;
    final before = state.snapshotReceivedAt;
    if (isClosed || game == null || before == null) return;
    final anchor = _anchorOf(game);
    if (_client?.clock.isSynced != true ||
        anchor.difference(before).abs() < const Duration(milliseconds: 20)) {
      return;
    }
    emit(state.copyWith(snapshotReceivedAt: anchor));
  }

  void _scheduleReconnect() {
    if (isClosed || _retryTimer != null) return;
    _attempt++;
    final delay = reconnectDelay * _attempt;
    _retryTimer = Timer(
      delay > maxReconnectDelay ? maxReconnectDelay : delay,
      () {
        _retryTimer = null;
        unawaited(_connect());
      },
    );
  }

  Future<void> _teardown() async {
    await _gameSubscription?.cancel();
    await _clockSubscription?.cancel();
    await _statusSubscription?.cancel();
    await _errorSubscription?.cancel();
    await _guestWifiSubscription?.cancel();
    await _deviceCheckSubscription?.cancel();
    await _reactionSubscription?.cancel();
    await _chatSubscription?.cancel();
    _reactionSubscription = null;
    _chatSubscription = null;
    _deviceCheckSubscription = null;
    _guestWifiSubscription = null;
    _gameSubscription = null;
    _statusSubscription = null;
    final client = _client;
    _client = null;
    await client?.dispose();
  }
}
