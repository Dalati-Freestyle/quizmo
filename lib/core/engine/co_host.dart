/// Co-hosts (#98): further devices (e.g. a phone) that remote-control the
/// running game. They connect with a secret token of the host, receive host
/// data only over that authorised connection and send the same engine
/// events as the host's own buttons.
library;

import 'dart:async';
import 'dart:math';

import '../models/models.dart';
import 'quiz_engine_event.dart';

/// What a co-host may do.
enum CoHostRights {
  /// Run the game: next question, close, reveal, hints, media, slides,
  /// judging answers.
  flow,

  /// Also correct points.
  corrections;

  static CoHostRights fromName(String? name) =>
      name == corrections.name ? corrections : flow;
}

/// A connected co-host device.
final class CoHostDevice {
  const CoHostDevice({
    required this.id,
    required this.name,
    required this.since,
  });
  final String id;
  final String name;
  final DateTime since;
}

/// The host's current co-host access: one secret token and its rights.
/// Revoking replaces the token and disconnects every co-host.
final class CoHostRegistry {
  CoHostRegistry({Random? random}) : _random = random ?? Random.secure();

  final Random _random;
  String? _token;
  CoHostRights _rights = CoHostRights.flow;
  final Map<String, CoHostDevice> _devices = {};
  final _changes = StreamController<void>.broadcast(sync: true);
  final _revocations = StreamController<void>.broadcast(sync: true);
  var _count = 0;

  /// The token of the co-host link, `null` while no access is offered.
  String? get token => _token;
  CoHostRights get rights => _rights;
  List<CoHostDevice> get devices => List.unmodifiable(_devices.values);

  /// Fires when token, rights or devices change.
  Stream<void> get changes => _changes.stream;

  /// Fires when the access is revoked: connected co-hosts must go.
  Stream<void> get revocations => _revocations.stream;

  /// Offers access with [rights] (a new token unless one exists).
  String grant(CoHostRights rights) {
    _rights = rights;
    _token ??= [
      for (var i = 0; i < 16; i++)
        _random.nextInt(256).toRadixString(16).padLeft(2, '0'),
    ].join();
    _changes.add(null);
    return _token!;
  }

  /// Withdraws the access and disconnects every co-host.
  void revoke() {
    _token = null;
    _devices.clear();
    _revocations.add(null);
    _changes.add(null);
  }

  /// Whether [candidate] is the current token (constant time).
  bool accepts(String? candidate) {
    final token = _token;
    if (token == null ||
        candidate == null ||
        candidate.length != token.length) {
      return false;
    }
    var difference = 0;
    for (var i = 0; i < token.length; i++) {
      difference |= token.codeUnitAt(i) ^ candidate.codeUnitAt(i);
    }
    return difference == 0;
  }

  /// Takes over the link and the connected devices of [other] (the next
  /// game of a lobby, #141): co-hosts stay connected.
  void adopt(CoHostRegistry other) {
    _token = other._token;
    _rights = other._rights;
    _devices
      ..clear()
      ..addAll(other._devices);
    _count = other._count;
    _changes.add(null);
  }

  void connected(String connectionId, DateTime now) {
    _devices[connectionId] = CoHostDevice(
      id: connectionId,
      name: 'Co-Host ${++_count}',
      since: now,
    );
    _changes.add(null);
  }

  void disconnected(String connectionId) {
    if (_devices.remove(connectionId) != null) _changes.add(null);
  }

  Future<void> close() async {
    await _changes.close();
    await _revocations.close();
  }
}

/// A remote control command of a co-host. Deserialization boundary: the one
/// place that maps wire tags to commands.
sealed class CoHostCommand {
  const CoHostCommand();

  JsonMap toJson();

  /// Whether [rights] allow the command.
  bool allowedWith(CoHostRights rights) => true;

  /// The engine event for [game], or `null` when it does not fit.
  QuizEngineEvent? toEvent(GameState game);

  static CoHostCommand fromJson(JsonMap json) => switch (json.readString(
    'do',
  )) {
    'next' => const NextCommand(),
    'endRound' => const EndRoundCommand(),
    'reveal' => const RevealCommand(),
    'hint' => HintCommand(back: json.readBool('back', orElse: false)),
    'media' => MediaCommand(
      TvMediaAction.values.firstWhere(
        (action) => action.name == json.readString('action'),
        orElse: () => throw const JsonContractException('Unknown action.'),
      ),
    ),
    'slide' => SlideCommand(json.readStringOrNull('slideId')),
    'buzzer' => BuzzerJudgeCommand(correct: json.readBool('correct')),
    'grades' => GradesCommand({
      for (final entry in json.readObject('grades').entries)
        entry.key: entry.value == true,
    }),
    'closeBetting' => const CloseBettingCommand(),
    'points' => PointsCommand(
      participantId: json.readString('participantId'),
      delta: json.readInt('delta'),
      requestId: json.readString('requestId'),
    ),
    final unknown => throw JsonContractException('Unknown command "$unknown".'),
  };
}

final class NextCommand extends CoHostCommand {
  const NextCommand();
  @override
  JsonMap toJson() => {'do': 'next'};
  @override
  QuizEngineEvent? toEvent(GameState game) =>
      game.jeopardy != null ? null : const NextQuestionEvent();
}

final class EndRoundCommand extends CoHostCommand {
  const EndRoundCommand();
  @override
  JsonMap toJson() => {'do': 'endRound'};
  @override
  QuizEngineEvent? toEvent(GameState game) => const EndRoundEvent();
}

final class RevealCommand extends CoHostCommand {
  const RevealCommand();
  @override
  JsonMap toJson() => {'do': 'reveal'};
  @override
  QuizEngineEvent? toEvent(GameState game) => const RevealRoundEvent();
}

final class HintCommand extends CoHostCommand {
  const HintCommand({this.back = false});
  final bool back;
  @override
  JsonMap toJson() => {'do': 'hint', if (back) 'back': true};
  @override
  QuizEngineEvent? toEvent(GameState game) {
    final question = game.round.question;
    if (question == null) return null;
    final shown = game.round.shownHintCount;
    return back
        ? TakeBackHintEvent(questionId: question.id, shownHints: shown)
        : ShowHintEvent(questionId: question.id, shownHints: shown);
  }
}

final class MediaCommand extends CoHostCommand {
  const MediaCommand(this.action);
  final TvMediaAction action;
  @override
  JsonMap toJson() => {'do': 'media', 'action': action.name};
  @override
  QuizEngineEvent? toEvent(GameState game) => ControlTvMediaEvent(action);
}

/// Shows the slide [slideId] or, with `null`, hides the one on screen.
final class SlideCommand extends CoHostCommand {
  const SlideCommand(this.slideId);
  final String? slideId;
  @override
  JsonMap toJson() => {'do': 'slide', 'slideId': slideId};
  @override
  QuizEngineEvent? toEvent(GameState game) => switch (slideId) {
    final id? => ShowSlideEvent(id),
    null => const HideSlideEvent(),
  };
}

final class BuzzerJudgeCommand extends CoHostCommand {
  const BuzzerJudgeCommand({required this.correct});
  final bool correct;
  @override
  JsonMap toJson() => {'do': 'buzzer', 'correct': correct};
  @override
  QuizEngineEvent? toEvent(GameState game) {
    final round = game.round;
    if (round.activePlayerId == null) return null;
    return JudgeBuzzerEvent(
      wasCorrect: correct,
      playerId: round.activePlayerId,
      questionId: round.question?.id,
      startedAtHostMicros: round.startedAtHostMicros,
      resolvedAttempts: round.resolvedAttempts,
    );
  }
}

/// Verdicts of the answers the host has to judge, booked and revealed at
/// once (like the host's grading dialog).
final class GradesCommand extends CoHostCommand {
  const GradesCommand(this.grades);
  final Map<String, bool> grades;
  @override
  JsonMap toJson() => {'do': 'grades', 'grades': grades};
  @override
  QuizEngineEvent? toEvent(GameState game) {
    final round = game.round;
    final question = round.question;
    final started = round.startedAtHostMicros;
    if (question == null || started == null) return null;
    return ConfirmGradesEvent(
      questionId: question.id,
      startedAtHostMicros: started,
      grades: {
        for (final entry in grades.entries)
          entry.key: (correct: entry.value, reason: 'Co-Host'),
      },
    );
  }
}

final class CloseBettingCommand extends CoHostCommand {
  const CloseBettingCommand();
  @override
  JsonMap toJson() => {'do': 'closeBetting'};
  @override
  QuizEngineEvent? toEvent(GameState game) =>
      (game.poker?.questionHidden ?? false) &&
          !(game.poker?.stakesBeforeReveal ?? false)
      ? const RevealPokerQuestionEvent()
      : const OpenPokerAnswersEvent();
}

/// Points for a team (team game) or a player; needs [CoHostRights.corrections].
final class PointsCommand extends CoHostCommand {
  const PointsCommand({
    required this.participantId,
    required this.delta,
    required this.requestId,
  });
  final String participantId;
  final int delta;

  /// Makes a repeated frame harmless.
  final String requestId;

  @override
  bool allowedWith(CoHostRights rights) => rights == CoHostRights.corrections;

  @override
  JsonMap toJson() => {
    'do': 'points',
    'participantId': participantId,
    'delta': delta,
    'requestId': requestId,
  };

  @override
  QuizEngineEvent? toEvent(GameState game) => delta == 0
      ? null
      : CorrectScoreEvent(
          requestId: requestId,
          delta: delta,
          reason: 'Co-Host',
          teamId: game.mode is TeamMode ? participantId : null,
          playerId: game.mode is TeamMode ? null : participantId,
        );
}
