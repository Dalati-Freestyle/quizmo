import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/diagnostics/diagnostic_log.dart';

void main() {
  test('nothing that names a person, a device or a secret stays in a text', () {
    final secrets = {
      'https://quiz.example.com/rooms/aB3dE5?quizmo_key=geheim1': 'geheim1',
      'token dGhpc2lzYXNlY3JldHRva2VuMTIzNDU2Nzg5': 'dGhpc2lz',
      'connection to 192.168.1.42:8080 refused': '192.168',
      'open fe80:0:0:0:1c2b:3a4d:5e6f:7a8b failed': '1c2b',
      r'cannot read C:\Users\Ada\quiz.json': 'Ada',
      'cannot read /home/ada/quiz.json': 'ada',
      'invalid value "Paris"': 'Paris',
      'mail ada@example.com': 'ada@',
    };
    for (final MapEntry(key: text, value: secret) in secrets.entries) {
      expect(scrubDiagnostic(text), isNot(contains(secret)), reason: text);
    }
    // What helps to find a problem stays.
    expect(
      scrubDiagnostic('Offset +12.4 ms, round trip 3.0 ms'),
      'Offset +12.4 ms, round trip 3.0 ms',
    );
    expect(
      scrubDiagnostic('player-mfz1abcdefg1234 joined'),
      'player-mfz1abcdefg1234 joined',
    );
    expect(scrubDiagnostic('x ' * 1000).length, kDiagnosticMessageLength);
  });

  test('an error is described without the input that caused it', () {
    expect(
      describeError(const FormatException('Unexpected character', 'Paris')),
      'FormatException: Unexpected character',
    );
    expect(
      describeError(ArgumentError.value('Paris', 'answer', 'too long')),
      isNot(contains('Paris')),
    );
    Object? caught;
    try {
      (('Paris' as Object) as int).isEven;
    } on TypeError catch (error) {
      caught = error;
    }
    expect(describeError(caught!), 'TypeError: String is not a int');
  });

  test('a stack trace keeps the positions only', () {
    final stack = scrubStack(
      'Error: Meine Antwort ist Paris\n'
      '    at Foo.bar (http://192.168.1.4:8080/main.dart.js:12:34)\n'
      '#0      main (package:quizmo/main.dart:5:3)\n'
      'baz@https://quiz.example.com/rooms/geheim/main.dart.mjs:9:1\n'
      '    at main.wasm-function[123]:0x4f\n',
    );
    expect(stack, isNot(contains('Paris')));
    expect(stack, isNot(contains('192.168')));
    expect(stack, isNot(contains('geheim')));
    expect(stack, contains('main.dart.js:12:34'));
    expect(stack, contains('package:quizmo/main.dart:5:3'));
    expect(stack, contains('main.dart.mjs:9:1'));
    expect(stack, contains('wasm-function[123]:0x4f'));
  });

  test('a long game drops usual entries and keeps the errors', () {
    final log = DiagnosticLog();
    log.addError(StateError('early'), StackTrace.current);
    for (var i = 0; i < 5000; i++) {
      log.add(DiagnosticKind.connection, 'Entry $i');
    }
    expect(log.entries.length, 801);
    expect(log.dropped, 4200);
    expect(log.entries.first.message, contains('early'));
    expect(log.entries.first.stack, contains('diagnostic_log_test'));
    expect(log.entries.last.message, 'Entry 4999');
  });

  test('the size is limited, too', () {
    final buffer = DiagnosticBuffer(maxSize: 10000);
    for (var i = 0; i < 100; i++) {
      buffer.add(
        DiagnosticEntry(
          seq: i,
          atMicros: i,
          level: DiagnosticLevel.error,
          kind: DiagnosticKind.app,
          message: 'x' * 300,
          stack: 'y' * 4000,
        ),
      );
      expect(buffer.size, lessThanOrEqualTo(10000));
    }
    expect(buffer.entries.last.seq, 99);
  });

  test('an error that repeats is written once a second', () {
    var now = 0;
    final log = DiagnosticLog(now: () => now);
    for (var i = 0; i < 60; i++) {
      log.addError(StateError('broken frame'), null);
      now += 16000;
    }
    expect(log.entries, hasLength(1));
    now += 1000000;
    log.addError(StateError('broken frame'), null);
    expect(log.entries, hasLength(2));
  });

  test('an error of the page is only left out when the app wrote it', () {
    var now = 0;
    final log = DiagnosticLog(now: () => now);
    const time = Duration(milliseconds: 500);
    log.addError(StateError('of the page'), null, fromPage: true);
    expect(log.wroteAppErrorWithin(time), isFalse);
    log.addError(StateError('of the app'), null);
    expect(log.wroteAppErrorWithin(time), isTrue);
    now += 600000;
    expect(log.wroteAppErrorWithin(time), isFalse);
  });

  test('a shortened class name of a release build is left out', () {
    expect(describeNamedError('StateError', 'broken'), 'StateError: broken');
    expect(describeNamedError('minified:Class5208', 'broken'), 'broken');
  });

  test('another host never gets the entries of an earlier room', () {
    var now = 1000;
    final log = DiagnosticLog(now: () => now);
    log.beginSession(Uri.parse('http://192.168.1.2:8080'));
    log.add(DiagnosticKind.phase, 'Room one');
    // The same room after a reconnect goes on.
    log.beginSession(Uri.parse('http://192.168.1.2:8080?session=abc'));
    log.add(DiagnosticKind.phase, 'Still room one');
    expect(log.sessionEntries().entries, hasLength(2));
    log.beginSession(Uri.parse('https://quiz.example.com/rooms/x'));
    log.add(DiagnosticKind.phase, 'Room two');
    expect(log.sessionEntries().entries.single.message, 'Room two');
    expect(log.entries, hasLength(3));

    // On the clock of the host, with the offset of that moment.
    log.clockOffsetMicros = 400;
    now = 2000;
    log.add(DiagnosticKind.phase, 'Measured');
    log.clockOffsetMicros = 900;
    expect(log.sessionEntries().entries.last.atMicros, 1600);

    final first = log.sessionEntries(maxChars: 10);
    expect(first.entries, hasLength(1));
    expect(first.more, isTrue);
  });
}
