/// Client of self-paced runs (#113) on a Quizmo server (relay). Pure Dart:
/// `package:http` and `package:web_socket_channel`, never `dart:io`.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:web_socket_channel/web_socket_channel.dart';

import '../models/models.dart';
import 'origin_socket.dart';
import 'session_uri.dart';

/// Query value of `view` for the self-paced player page.
const String kSelfPacedView = 'selfpaced';

/// The run id of a self-paced link, or `null`.
String? selfPacedRunOf(Uri uri) => uri.queryParameters['view'] == kSelfPacedView
    ? uri.queryParameters['run']
    : null;

/// The invitation link of run [id] on [origin] (keeps the access key).
Uri selfPacedLinkFor(Uri origin, String id, {String? accessKey}) => Uri(
  scheme: origin.scheme,
  host: origin.host,
  port: origin.hasPort ? origin.port : null,
  path: '/',
  queryParameters: {
    'view': kSelfPacedView,
    'run': id,
    kAccessKeyParameter: ?accessKey,
  },
);

/// A run the owner published.
final class PublishedSelfPacedRun {
  const PublishedSelfPacedRun({
    required this.id,
    required this.ownerKey,
    required this.questions,
    required this.link,
  });

  final String id;
  final String ownerKey;
  final int questions;
  final Uri link;
}

/// What the start page shows.
final class SelfPacedInfo {
  const SelfPacedInfo({
    required this.title,
    required this.description,
    required this.deadline,
    required this.questions,
    required this.over,
    required this.serverOffset,
  });

  factory SelfPacedInfo.fromJson(JsonMap json, DateTime localNow) {
    final serverNow = DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('nowMicros'),
      isUtc: true,
    );
    return SelfPacedInfo(
      title: json.readString('title'),
      description: json['description'] as String? ?? '',
      deadline: DateTime.fromMicrosecondsSinceEpoch(
        json.readInt('deadlineMicros'),
        isUtc: true,
      ),
      questions: json.readInt('questions'),
      over: json['over'] == true,
      serverOffset: serverNow.difference(localNow),
    );
  }

  final String title;
  final String description;
  final DateTime deadline;
  final int questions;
  final bool over;

  /// Server clock minus the local clock.
  final Duration serverOffset;
}

/// The question on screen, or the end of the participation.
sealed class SelfPacedTurn {
  const SelfPacedTurn();
}

final class SelfPacedTurnQuestion extends SelfPacedTurn {
  const SelfPacedTurnQuestion({
    required this.question,
    required this.number,
    required this.count,
    required this.endsAtLocal,
  });

  final Question question;
  final int number;
  final int count;

  /// The end of the time, in the local clock.
  final DateTime endsAtLocal;
}

final class SelfPacedTurnDone extends SelfPacedTurn {
  const SelfPacedTurnDone(this.points);
  final int points;
}

/// A refusal of the server (`over`, `name`, `auth`, `early`, …).
final class SelfPacedException implements Exception {
  const SelfPacedException(this.code);
  final String code;
  @override
  String toString() => 'SelfPacedException($code)';
}

/// Publishing, playing and the results of runs on the server at [origin].
final class SelfPacedClient {
  SelfPacedClient({
    required this.origin,
    http.Client? httpClient,
    WebSocketChannel Function(Uri)? connect,
    DateTime Function()? now,
  }) : _http = httpClient ?? http.Client(),
       _connect = connect ?? ((uri) => connectWithOrigin(uri, origin)),
       _now = now ?? DateTime.now;

  /// Server origin, may carry the access key (`quizmo_key`).
  final Uri origin;
  final http.Client _http;
  final WebSocketChannel Function(Uri) _connect;
  final DateTime Function() _now;

  /// Pieces of the publish upload (frames stay far below the server limit).
  static const int chunkCharacters = 256 * 1024;

  Uri _api(String path) => sessionUri(origin).replace(path: '/$path');

  /// Uploads [quiz] (with its media) and opens it until [deadline].
  Future<PublishedSelfPacedRun> publish(
    Quiz quiz,
    DateTime deadline, {
    void Function(double progress)? onProgress,
  }) async {
    final api = _api('selfpaced/publish');
    final channel = _connect(
      api.replace(scheme: api.scheme == 'https' ? 'wss' : 'ws'),
    );
    final reply = Completer<JsonMap>();
    // Errors are read below; a failed handshake must not escape unhandled.
    reply.future.ignore();
    final subscription = channel.stream.listen(
      (frame) {
        if (frame is String && !reply.isCompleted) {
          reply.complete(jsonDecode(frame) as JsonMap);
        }
      },
      onError: (Object error) {
        if (!reply.isCompleted) reply.completeError(error);
      },
      onDone: () {
        if (!reply.isCompleted) {
          reply.completeError(const SelfPacedException('closed'));
        }
      },
    );
    try {
      await channel.ready;
      final body = jsonEncode({
        'quiz': quiz.toJson(),
        'deadlineMicros': deadline.toUtc().microsecondsSinceEpoch,
      });
      final count = (body.length / chunkCharacters).ceil().clamp(1, 1 << 20);
      for (var index = 0; index < count; index++) {
        final start = index * chunkCharacters;
        final end = (start + chunkCharacters).clamp(0, body.length);
        channel.sink.add(
          jsonEncode({
            'type': 'chunk',
            'index': index,
            'count': count,
            'data': body.substring(start, end),
          }),
        );
        onProgress?.call((index + 1) / count);
        // Lets the socket drain between large pieces.
        await Future<void>.delayed(Duration.zero);
      }
      final json = await reply.future.timeout(const Duration(minutes: 5));
      if (json['type'] != 'published') {
        throw SelfPacedException(json['error'] as String? ?? 'failed');
      }
      final id = json.readString('id');
      final accessKey =
          json['accessKey'] as String? ??
          origin.queryParameters[kAccessKeyParameter];
      return PublishedSelfPacedRun(
        id: id,
        ownerKey: json.readString('ownerKey'),
        questions: json.readInt('questions'),
        link: selfPacedLinkFor(origin, id, accessKey: accessKey),
      );
    } finally {
      await subscription.cancel();
      await channel.sink.close();
    }
  }

  Future<JsonMap> _post(String run, String action, JsonMap body) async {
    final response = await _http.post(
      _api('selfpaced/$run/$action'),
      headers: {'content-type': 'application/json'},
      body: jsonEncode(body),
    );
    return _decode(response);
  }

  JsonMap _decode(http.Response response) {
    final Object? json;
    try {
      json = jsonDecode(utf8.decode(response.bodyBytes));
    } on FormatException {
      throw SelfPacedException('http-${response.statusCode}');
    }
    if (json is! JsonMap) throw const SelfPacedException('format');
    if (response.statusCode != 200) {
      throw SelfPacedException(json['error'] as String? ?? 'failed');
    }
    return json;
  }

  Future<SelfPacedInfo> info(String run) async {
    final response = await _http.get(_api('selfpaced/$run/info'));
    return SelfPacedInfo.fromJson(_decode(response), _now());
  }

  /// Joins as [name]; returns participant id and token.
  Future<({String participantId, String token})> join(
    String run, {
    required String name,
    required String device,
  }) async {
    final json = await _post(run, 'join', {'name': name, 'device': device});
    return (
      participantId: json.readString('participantId'),
      token: json.readString('token'),
    );
  }

  Future<SelfPacedTurn> current(
    String run, {
    required String participantId,
    required String token,
  }) async {
    final localNow = _now();
    final json = await _post(run, 'current', {
      'participantId': participantId,
      'token': token,
    });
    if (json['done'] == true) return SelfPacedTurnDone(json.readInt('points'));
    final serverNow = DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('nowMicros'),
      isUtc: true,
    );
    final endsAt = DateTime.fromMicrosecondsSinceEpoch(
      json.readInt('endsAtMicros'),
      isUtc: true,
    );
    return SelfPacedTurnQuestion(
      question: Question.fromJson(json.readObject('question')),
      number: json.readInt('number'),
      count: json.readInt('count'),
      endsAtLocal: localNow.add(endsAt.difference(serverNow)),
    );
  }

  Future<void> answer(
    String run, {
    required String participantId,
    required String token,
    required AnswerSubmission answer,
  }) => _post(run, 'answer', {
    'participantId': participantId,
    'token': token,
    'answer': answer.toJson(),
  });

  /// Results after the deadline; before it only the owner gets
  /// [SelfPacedResults.progress].
  Future<SelfPacedResults> results(String run, {String? ownerKey}) async =>
      SelfPacedResults.fromJson(
        await _post(run, 'results', {'ownerKey': ?ownerKey}),
      );

  /// Media of [run] for the participant (`rooms/sp-<id>?access=…`).
  Uri mediaBase(String run, {String? participantId, String? token}) {
    final base = sessionUri(origin);
    return base.replace(
      path: '/rooms/sp-$run',
      queryParameters: {
        ...base.queryParameters,
        if (participantId != null && token != null)
          'access': '$participantId.$token',
      },
    );
  }

  void close() => _http.close();
}

final class SelfPacedRanking {
  const SelfPacedRanking({
    required this.name,
    required this.points,
    required this.correct,
    required this.answered,
    required this.timeMs,
  });

  factory SelfPacedRanking.fromJson(JsonMap json) => SelfPacedRanking(
    name: json.readString('name'),
    points: json.readInt('points'),
    correct: json.readInt('correct'),
    answered: json.readInt('answered'),
    timeMs: json.readInt('timeMs'),
  );

  final String name;
  final int points;
  final int correct;
  final int answered;
  final int timeMs;
}

final class SelfPacedQuestionResult {
  const SelfPacedQuestionResult({
    required this.question,
    required this.answers,
  });

  factory SelfPacedQuestionResult.fromJson(JsonMap json) =>
      SelfPacedQuestionResult(
        question: Question.fromJson(json.readObject('question')),
        answers: [
          for (final answer in json.readList('answers', (a) => a))
            (
              name: answer.readString('name'),
              points: answer.readInt('points'),
              accuracy: (answer['accuracy'] as num?)?.toDouble() ?? 0,
              answer: switch (answer['answer']) {
                final JsonMap a => AnswerSubmission.fromJson(a),
                _ => null,
              },
            ),
        ],
      );

  final Question question;
  final List<
    ({String name, int points, double accuracy, AnswerSubmission? answer})
  >
  answers;
}

final class SelfPacedResults {
  const SelfPacedResults({
    required this.title,
    this.leaderboard = const [],
    this.questions = const [],
    this.participants,
    this.finished,
  });

  factory SelfPacedResults.fromJson(JsonMap json) {
    if (json['progress'] case final JsonMap progress) {
      return SelfPacedResults(
        title: progress.readString('title'),
        participants: progress.readInt('participants'),
        finished: progress.readInt('finished'),
      );
    }
    return SelfPacedResults(
      title: json.readString('title'),
      leaderboard: json.readList('leaderboard', SelfPacedRanking.fromJson),
      questions: json.readList('questions', SelfPacedQuestionResult.fromJson),
    );
  }

  final String title;
  final List<SelfPacedRanking> leaderboard;
  final List<SelfPacedQuestionResult> questions;

  /// Only before the deadline (owner): participants so far.
  final int? participants;
  final int? finished;

  bool get isProgress => participants != null;
}
