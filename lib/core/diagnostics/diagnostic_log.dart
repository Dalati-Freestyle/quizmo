/// The technical log every device keeps for itself (#227): connection, clock,
/// phases, refusals, media and uncaught errors. Never answers, chat, names,
/// keys, tokens, codes or addresses: callers write fixed texts and numbers,
/// and [scrubDiagnostic] removes what slips in with an error.
library;

import 'package:equatable/equatable.dart';

import '../models/game_state.dart';
import '../models/json.dart';
import '../models/meme_game.dart';
import '../models/question.dart';
import '../models/round.dart';
import '../models/warmup.dart';
import '../sync/clock.dart';

/// Severity of a [DiagnosticEntry].
enum DiagnosticLevel { info, warning, error }

/// What a [DiagnosticEntry] is about.
enum DiagnosticKind { app, connection, clock, phase, refused, media, server }

/// One line of the log.
final class DiagnosticEntry extends Equatable {
  /// Creates an entry.
  const DiagnosticEntry({
    required this.seq,
    required this.atMicros,
    required this.level,
    required this.kind,
    required this.message,
    this.stack,
  });

  /// Restores an entry another device or an earlier run wrote. Nothing in it
  /// is trusted: it is cut and scrubbed like an entry of this device.
  factory DiagnosticEntry.fromJson(JsonMap json) => DiagnosticEntry(
    seq: json.readInt('s'),
    atMicros: json.readInt('t'),
    level:
        DiagnosticLevel.values.asNameMap()[json.readString('l')] ??
        DiagnosticLevel.info,
    kind:
        DiagnosticKind.values.asNameMap()[json.readString('k')] ??
        DiagnosticKind.app,
    message: scrubDiagnostic(json.readString('m')),
    stack: switch (json.readStringOrNull('x')) {
      final stack? => scrubStack(stack),
      null => null,
    },
  );

  /// Place in the log of its device, never used twice there.
  final int seq;

  /// When it happened: on the clock of the device while it stays there, on
  /// the clock of the host once it is sent.
  final int atMicros;

  final DiagnosticLevel level;
  final DiagnosticKind kind;
  final String message;

  /// Stack trace of an uncaught error.
  final String? stack;

  /// Roughly what the entry costs in memory and on the wire.
  int get size => message.length + (stack?.length ?? 0) + 60;

  /// The entry with its moment on another clock.
  DiagnosticEntry at(int micros) => DiagnosticEntry(
    seq: seq,
    atMicros: micros,
    level: level,
    kind: kind,
    message: message,
    stack: stack,
  );

  /// The entry with another place in its log.
  DiagnosticEntry withSeq(int seq) => DiagnosticEntry(
    seq: seq,
    atMicros: atMicros,
    level: level,
    kind: kind,
    message: message,
    stack: stack,
  );

  JsonMap toJson() => {
    's': seq,
    't': atMicros,
    'l': level.name,
    'k': kind.name,
    'm': message,
    if (stack != null) 'x': stack,
  };

  @override
  List<Object?> get props => [seq, atMicros, level, kind, message, stack];
}

/// Entries up to a fixed size. Errors and warnings have a place of their own,
/// so a long quiet game never pushes them out.
class DiagnosticBuffer {
  /// Creates a buffer for [maxNormal] usual entries and [maxImportant]
  /// warnings and errors, together at most [maxSize] characters.
  DiagnosticBuffer({
    this.maxNormal = 800,
    this.maxImportant = 200,
    this.maxSize = 256 * 1024,
  });

  final int maxNormal;
  final int maxImportant;
  final int maxSize;

  final List<DiagnosticEntry> _normal = [];
  final List<DiagnosticEntry> _important = [];
  int _size = 0;

  /// Entries that had to go because the buffer was full.
  int dropped = 0;

  /// Adds [entry]; the oldest usual entry goes first when it gets tight.
  void add(DiagnosticEntry entry) {
    final important = entry.level != DiagnosticLevel.info;
    final list = important ? _important : _normal;
    list.add(entry);
    _size += entry.size;
    if (list.length > (important ? maxImportant : maxNormal)) _drop(list);
    while (_size > maxSize && _normal.length + _important.length > 1) {
      _drop(_normal.isEmpty ? _important : _normal);
    }
  }

  void _drop(List<DiagnosticEntry> list) {
    _size -= list.removeAt(0).size;
    dropped++;
  }

  /// Characters held.
  int get size => _size;

  /// All entries, oldest first.
  List<DiagnosticEntry> get entries =>
      [..._normal, ..._important]..sort((a, b) => a.seq.compareTo(b.seq));
}

/// The log of this device.
class DiagnosticLog {
  /// Creates a log; the app has one, [device].
  DiagnosticLog({NowMicros now = steadyNowMicros, DiagnosticBuffer? buffer})
    : _now = now,
      _buffer = buffer ?? DiagnosticBuffer();

  /// The log of this app run, shared by everything on this device.
  static DiagnosticLog device = DiagnosticLog();

  final NowMicros _now;
  final DiagnosticBuffer _buffer;

  /// Names this log, so that a host recognises it after a reconnect. Random
  /// and new with every start of the app.
  final String id = newId('log');

  /// Version of the app, e.g. `1.11.0+223`; empty until known.
  String app = '';

  /// What the app runs on, e.g. `android` or the browser.
  String platform = '';

  /// Offset of this device to the clock of its host, while one is measured.
  int? clockOffsetMicros;

  int _nextSeq = 1;
  int _sessionFrom = 1;
  Uri? _session;
  final Map<int, int> _offsets = {};

  /// Told after every new entry (the host saves its log).
  void Function(DiagnosticEntry entry)? onEntry;

  /// Entries that had to go because the log was full.
  int get dropped => _buffer.dropped;

  /// Everything still held, on the clock of this device.
  List<DiagnosticEntry> get entries => _buffer.entries;

  /// Whatever follows belongs to the room at [host]. Entries of an earlier
  /// room never go to another host.
  void beginSession(Uri host) {
    final room = host.replace(query: '').removeFragment();
    if (room == _session) return;
    _session = room;
    _sessionFrom = _nextSeq;
    clockOffsetMicros = null;
  }

  /// Writes an entry. [message] is a fixed text with numbers, never something
  /// a person typed.
  void add(
    DiagnosticKind kind,
    String message, {
    DiagnosticLevel level = DiagnosticLevel.info,
    String? stack,
    int? atMicros,
  }) {
    final entry = DiagnosticEntry(
      seq: _nextSeq++,
      atMicros: atMicros ?? _now(),
      level: level,
      kind: kind,
      message: scrubDiagnostic(message),
      stack: stack == null ? null : scrubStack(stack),
    );
    _buffer.add(entry);
    if (clockOffsetMicros case final offset?) _offsets[entry.seq] = offset;
    if (_offsets.length > 2000) {
      final kept = {for (final entry in _buffer.entries) entry.seq};
      _offsets.removeWhere((seq, _) => !kept.contains(seq));
    }
    onEntry?.call(entry);
  }

  String? _lastError;
  int _lastErrorAt = -1 << 62;

  int _lastAppErrorAt = -1 << 62;

  /// Whether the app itself (not the page around it) reported an error in the
  /// last [time].
  bool wroteAppErrorWithin(Duration time) =>
      _now() - _lastAppErrorAt < time.inMicroseconds;

  /// Writes an error nobody caught (or a failed medium with [kind] media).
  /// The same one again within a second is written once: Flutter and the
  /// browser both report it, and a broken frame repeats 60 times a second.
  /// [fromPage] tells that the browser reported it, not the app.
  void addError(
    Object error,
    StackTrace? stack, {
    DiagnosticKind kind = DiagnosticKind.app,
    String prefix = 'Uncaught',
    DiagnosticLevel level = DiagnosticLevel.error,
    String? stackText,
    bool fromPage = false,
  }) {
    if (!fromPage) _lastAppErrorAt = _now();
    final message = '$prefix: ${describeError(error)}';
    final now = _now();
    if (message == _lastError && now - _lastErrorAt < 1000000) return;
    _lastError = message;
    _lastErrorAt = now;
    add(kind, message, level: level, stack: stackText ?? stack?.toString());
  }

  /// The entries after [after] for the host of the running session, on the
  /// clock of that host, at most [maxChars] of them at once (at least one).
  ({List<DiagnosticEntry> entries, bool more}) sessionEntries({
    int after = 0,
    int maxChars = 16000,
  }) {
    final result = <DiagnosticEntry>[];
    var size = 0;
    for (final entry in _buffer.entries) {
      if (entry.seq <= after || entry.seq < _sessionFrom) continue;
      size += entry.size;
      if (result.isNotEmpty && size > maxChars) {
        return (entries: result, more: true);
      }
      final offset = _offsets[entry.seq] ?? clockOffsetMicros ?? 0;
      result.add(entry.at(entry.atMicros - offset));
    }
    return (entries: result, more: false);
  }
}

/// Longest message of an entry.
const kDiagnosticMessageLength = 300;

/// Longest stack trace of an entry.
const kDiagnosticStackLength = 4000;

final _url = RegExp(r'[A-Za-z][A-Za-z0-9+.\-]*://[^\s"<>)]+');
final _codePosition = RegExp(
  r'/([\w.\-]+\.(?:js|mjs|wasm|dart)(?::[\w\-\[\]]+)*)$',
);
final _homePath = RegExp(
  r'(?:[A-Za-z]:\\|/(?:home|Users|data|storage|var)/)[^\s:"]*',
);
final _quoted = RegExp('"[^"]*"|„[^“”"]*[“”"]|\'[^\']*\'');
final _address = RegExp(r'(^|[^\w/.])\d{1,3}(?:\.\d{1,3}){3}(?::\d+)?');
final _address6 = RegExp(r'\b(?:[0-9a-fA-F]{1,4}:){3,}[0-9a-fA-F:]*');
final _mail = RegExp(r'[\w.+\-]+@[\w\-]+\.[\w.\-]+');
final _token = RegExp(r'[A-Za-z0-9_\-+/=]{20,}');

/// Ids of the roster (`newId`): no secret, the export turns them into numbers.
final _publicId = RegExp(r'^(?:player|team)-[a-z0-9]{1,20}$');

final _typeMismatch = RegExp(
  r"type '([^']*)' is not a subtype of type '([^']*)'",
);

String _withoutLinks(String text) => text
    .replaceAllMapped(_url, (match) {
      final link = match[0]!;
      if (link.startsWith('package:')) return link;
      final position = _codePosition.firstMatch(link)?[1];
      return position == null ? '[link]' : '[link]/$position';
    })
    .replaceAll(_homePath, '[path]');

/// Takes everything out of [text] that could name a person, a device or a
/// secret: links, paths, quoted text, addresses and long random strings.
String scrubDiagnostic(String text) {
  var clean = _withoutLinks(text)
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(_quoted, '"…"')
      .replaceAll(_mail, '[mail]')
      .replaceAllMapped(_address, (match) => '${match[1]}[ip]')
      .replaceAll(_address6, '[ip]')
      .replaceAllMapped(
        _token,
        (match) =>
            !match[0]!.contains(RegExp(r'\d')) || _publicId.hasMatch(match[0]!)
            ? match[0]!
            : '[…]',
      )
      .trim();
  if (clean.length > kDiagnosticMessageLength) {
    clean = '${clean.substring(0, kDiagnosticMessageLength - 1)}…';
  }
  return clean;
}

final _frame = RegExp(
  r'^\s*(?:#\d+\s|at .*:\d+|.*@.*:\d+|.*wasm-function|<asynchronous suspension>|'
  r'(?:package:|dart:|org-dartlang).*\d+:\d+)',
);

/// The code positions of [stack] and nothing else: a browser puts the message
/// of the error in front of them.
String scrubStack(String stack) {
  final lines = [
    for (final line in stack.split('\n'))
      if (_frame.hasMatch(line)) _withoutLinks(line).trimRight(),
  ];
  final clean = lines.join('\n');
  return clean.length > kDiagnosticStackLength
      ? '${clean.substring(0, kDiagnosticStackLength - 1)}…'
      : clean;
}

/// Kind and reason of [error] without the value that caused it.
String describeError(Object error) {
  if (error is TypeError) {
    // In the browser it starts with the value.
    final types = _typeMismatch.firstMatch('$error');
    return scrubDiagnostic(
      types == null
          ? 'TypeError'
          : 'TypeError: ${types[1]} is not a ${types[2]}',
    );
  }
  final text = switch (error) {
    // Their texts repeat the input.
    FormatException(:final message) => 'FormatException: $message',
    RangeError(:final name) => 'RangeError${name == null ? '' : ' ($name)'}',
    ArgumentError(:final name, :final message) =>
      'ArgumentError${name == null ? '' : ' ($name)'}: ${message ?? ''}',
    _ => describeNamedError(
      '${error.runtimeType}',
      '$error'.trimLeft().split('\n').first,
    ),
  };
  return scrubDiagnostic(text);
}

/// [text] with the name of its class, unless a release build on the web
/// shortened that to something that says nothing.
String describeNamedError(String type, String text) =>
    type.startsWith('minified:') ? text : '$type: $text';

/// Name of the kind of [question]. Written out: a release build shortens the
/// names of classes.
String _kindOf(Question question) => switch (question) {
  MultipleChoiceQuestion() => 'multiple choice',
  BuzzerQuestion() => 'buzzer',
  ShortAnswerQuestion() => 'short answer',
  OrderingQuestion() => 'ordering',
  MatchingQuestion() => 'matching',
  EstimationQuestion() => 'estimation',
  TrueFalseQuestion() => 'true or false',
  LocationQuestion() => 'location',
  ImagePinQuestion() => 'image pin',
  CreativeQuestion() => 'creative',
};

/// Where the game stands, without any text of the quiz.
String describePhase(GameState game) {
  final paused = game.recoveryPaused ? ' (paused)' : '';
  if (game.meme case final meme?) {
    return 'Meme round ${meme.round}: ${meme.phase.name}$paused';
  }
  if (game.isFinished) return 'Finished';
  if (!game.isStarted) return 'Lobby';
  final round = game.round;
  final kind = round.question == null ? '' : ' (${_kindOf(round.question!)})';
  final extra = round.duel != null
      ? ', duel'
      : round.release?.isWaiting ?? false
      ? ', buzzer held'
      : '';
  return 'Round ${round.status.name}$kind$extra$paused';
}

/// Whether nobody can answer, buzz or caption right now: only then devices
/// send their logs.
bool diagnosticsMayTravel(GameState game, int hostNowMicros) =>
    game.round.status != RoundStatus.acceptingAnswers &&
    game.round.duel == null &&
    (game.warmup == null ||
        hostNowMicros >
            game.warmup!.signalAtMicros + WarmupState.window.inMicroseconds) &&
    game.meme?.phase != MemePhase.writing &&
    game.meme?.phase != MemePhase.voting &&
    game.meme?.phase != MemePhase.finaleVote;
