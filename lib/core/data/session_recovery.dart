import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../engine/quiz_engine_bloc.dart';
import '../models/models.dart';
import 'session_checkpoint.dart';

abstract interface class SessionRecoveryStore {
  Future<RecoveryRecord?> read();
  Future<void> acquire();
  Future<void> write(String contents, String quizDocument);
  Future<void> delete();
  Future<void> release();
}

String newRecoveryId() =>
    base64UrlEncode(List.generate(24, (_) => Random.secure().nextInt(256)))
        .replaceAll('=', '');

String hashResumeToken(String token) =>
    sha256.convert(utf8.encode(token)).toString();

final class SessionRecovery {
  SessionRecovery({
    required this.engine,
    required this.quiz,
    required this.store,
    this.previousJoinUri,
    this.interval = const Duration(seconds: 1),
    this.restored,
    this.continuesLobby = false,
  });

  /// Whether [engine] continues the lobby of the game saved before (#141):
  /// its checkpoint is replaced instead of being taken for a foreign one.
  final bool continuesLobby;

  final QuizEngineBloc engine;
  final Quiz quiz;
  final SessionRecoveryStore store;
  final Duration interval;
  final SessionCheckpoint? restored;
  Uri? previousJoinUri;
  final _errors = StreamController<RecoveryException>.broadcast();
  Stream<RecoveryException> get errors => _errors.stream;

  /// Tells after every successful save; see [lastSavedAtMicros].
  Stream<void> get saves => _saves.stream;
  final _saves = StreamController<void>.broadcast();
  StreamSubscription<QuizEngineState>? _subscription;
  StreamSubscription<Object?>? _accessSubscription;
  Timer? _timer;
  Future<void> _tail = Future.value();
  bool _closed = false;
  bool _ownsStore = false;

  /// The save being written and the one after it. Whoever asks for a save
  /// while one is being written shares the next one.
  _Save? _running;
  _Save? _next;

  /// The last save in the store.
  _Save? _done;

  /// The store still holds the game of the quiz before (#141). It goes right
  /// before the first save: a store never swaps the quiz below a saved game.
  bool _replacesEarlierQuiz = false;
  RecoveryException? lastError;
  int? lastSavedAtMicros;
  Future<void>? _closing;
  late final String _quizDocument = jsonEncode(quiz.toJson());
  late final String _quizDigest = sha256
      .convert(utf8.encode(_quizDocument))
      .toString();

  Future<void> start() async {
    if (_closed) throw const RecoveryException('Recovery is closed.');
    await store.acquire();
    _ownsStore = true;
    try {
      if (_closed) throw const RecoveryException('Recovery is closed.');
      final contents = await store.read();
      if (contents != null && !continuesLobby) {
        final current = contents.decode();
        if (restored == null || current.encode() != restored!.encode()) {
          throw const RecoveryException(
            'A saved game already exists or changed. Reopen recovery before hosting.',
          );
        }
      } else if (contents == null && restored != null) {
        throw const RecoveryException(
          'The saved game was removed. Reopen recovery.',
        );
      }
      _replacesEarlierQuiz =
          continuesLobby && contents != null && contents.quiz != _quizDocument;
    } on Object {
      _ownsStore = false;
      await store.release();
      rethrow;
    }
    engine.persistRecovery = _ensureSaved;
    _accessSubscription = engine.access.stream.listen((_) {
      unawaited(_saveAutomatically());
    });
    _subscription = engine.stream.listen((state) {
      if (state.game.players.keys.every(engine.resumeTokenHashes.containsKey)) {
        unawaited(_saveAutomatically());
      }
    });
    _timer = Timer.periodic(interval, (_) {
      if (engine.state.game.round.status.acceptsInput &&
          !engine.state.game.recoveryPaused) {
        // Only the time moved on; a resumed round continues from it.
        unawaited(_saveAutomatically(always: true));
      }
    });
    // Like the automatic saves: only once every player can resume (a lobby
    // that moved on may carry a player still joining, #141).
    if (!engine.state.game.players.keys.every(
      engine.resumeTokenHashes.containsKey,
    )) {
      return;
    }
    try {
      await checkpoint();
    } on Object {
      await close();
      rethrow;
    }
  }

  Future<void> _saveAutomatically({bool always = false}) async {
    try {
      await (always ? checkpoint() : _ensureSaved());
    } on RecoveryException {
      // checkpoint publishes a visible error; the last durable file is kept.
    }
  }

  /// Completes once the game as it is now is in the store; writes only what
  /// is not there yet. Every state asks twice for its save (the listener and
  /// the message to the room), and a notice alone changes nothing (#216).
  Future<void> _ensureSaved() {
    if (_closed || lastError != null) return checkpoint();
    final latest = _next ?? _running ?? _done;
    if (latest == null || !latest.holds(this)) return checkpoint();
    return latest.done.future;
  }

  /// Writes the game with the current time of the host. Completes with this
  /// save, not with the ones asked for while it is being written.
  Future<void> checkpoint() {
    if (_closed) {
      return Future.error(const RecoveryException('Recovery is closed.'));
    }
    final game = engine.state.game;
    final snapshot = SessionCheckpoint(
      sessionId: engine.recoverySessionId!,
      quiz: quiz,
      game: game.copyWith(hostTimeMicros: engine.hostNowMicros),
      savedAtMicros: DateTime.now().microsecondsSinceEpoch,
      resumeTokenHashes: {
        for (final id in game.players.keys) id: ?engine.resumeTokenHashes[id],
      },
      previousJoinUri: previousJoinUri,
      accessState: engine.access.state,
    );
    final save = _next = _Save(
      game: game,
      snapshot: snapshot,
      done: _next?.done ?? Completer<void>(),
    );
    if (_running == null) _tail = _drain();
    return save.done.future;
  }

  Future<void> _drain() async {
    while (_next != null) {
      final save = _running = _next!;
      _next = null;
      try {
        await _write(save.snapshot);
        _done = save;
        _running = null;
        lastError = null;
        save.done.complete();
        _saves.add(null);
      } on Object catch (cause) {
        final error = cause is RecoveryException
            ? cause
            : const RecoveryException(
                'Recovery could not be saved. Check free space and storage permissions; '
                'the last successful save is retained. Retry before continuing.',
              );
        _running = null;
        lastError = error;
        _errors.add(error);
        if (!engine.isClosed && !engine.state.game.recoveryPaused && !_closed) {
          engine.add(const PauseForRecoveryEvent());
        }
        save.done.completeError(error);
      }
    }
  }

  Future<void> _write(SessionCheckpoint snapshot) async {
    snapshot.validate();
    final contents = snapshot.encode(
      quizDocument: _quizDocument,
      quizDigest: _quizDigest,
    );
    if (_replacesEarlierQuiz) {
      await store.delete();
      _replacesEarlierQuiz = false;
    }
    await store.write(contents, _quizDocument);
    engine.committedRecoveryGame = snapshot.game;
    lastSavedAtMicros = snapshot.savedAtMicros;
  }

  Future<void> close() => _closing ??= _close();

  /// Closes and removes the saved game: there was nothing worth resuming.
  Future<void> discard() => _closing ??= _close(delete: true);

  Future<void> _close({bool delete = false}) async {
    _closed = true;
    _timer?.cancel();
    await _subscription?.cancel();
    await _accessSubscription?.cancel();
    if (_ownsStore) engine.persistRecovery = null;
    // Errors were already surfaced and never stop the drain: the lease goes.
    await _tail;
    if (_ownsStore) {
      _ownsStore = false;
      try {
        if (delete) await store.delete();
      } finally {
        await store.release();
      }
    }
    await _errors.close();
    await _saves.close();
  }
}

/// One save on its way into the store.
final class _Save {
  _Save({required this.game, required this.snapshot, required this.done});

  /// The game of the engine; [snapshot] carries it with its own time.
  final GameState game;
  final SessionCheckpoint snapshot;
  final Completer<void> done;

  /// Whether the state of [recovery] is what this save holds, apart from
  /// the time and the measured clocks (a resumed game measures them anew).
  bool holds(SessionRecovery recovery) {
    final engine = recovery.engine;
    final now = engine.state.game;
    final tokens = engine.resumeTokenHashes;
    return snapshot.sessionId == engine.recoverySessionId &&
        snapshot.previousJoinUri == recovery.previousJoinUri &&
        identical(snapshot.accessState, engine.access.state) &&
        (identical(game, now) || game.sameButClocks(now)) &&
        now.players.keys.every(
          (id) => snapshot.resumeTokenHashes[id] == tokens[id],
        );
  }
}
