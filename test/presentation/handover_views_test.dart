/// The views of a handover (#176).
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/handover/handover_client.dart';
import 'package:quizmo/core/handover/handover_session.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/handover/handover_receive_page.dart';
import 'package:quizmo/presentation/handover/handover_send_dialog.dart';
import 'package:quizmo/presentation/quizmaster/editor/quiz_library_cubit.dart';

const _token = '0123456789abcdef0123456789abcdef';
final _link = handoverLinkFor(Uri.parse('http://192.168.2.5:8091'), _token);

HandoverOffer _offerOf(Uint8List file) => HandoverOffer(
  title: 'Party quiz',
  kind: HandoverKind.quiz,
  items: 1,
  bytes: file.length,
  sha256: '${sha256.convert(file)}',
);

void main() {
  testWidgets('the sender sees link, question, progress and end', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(340, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final session = HandoverSession(_offerOf(Uint8List(1000)), token: _token);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: HandoverSendDialog(session: session, links: [_link]),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('$_link'), findsOneWidget);
    expect(find.text('1 Fragen · 1 KB'), findsOneWidget);
    session.ask('Pixel');
    await tester.pumpAndSettle();
    expect(find.textContaining('„Pixel“ möchte'), findsOneWidget);
    expect(find.text('$_link'), findsNothing);
    await tester.tap(find.byKey(const ValueKey('handover-allow')));
    await tester.pump();
    session.pieceSent(500);
    await tester.pump();
    expect(
      tester
          .widget<LinearProgressIndicator>(find.byType(LinearProgressIndicator))
          .value,
      0.5,
    );
    session.finish(ok: true);
    await tester.pumpAndSettle();
    expect(find.textContaining('hat alles erhalten'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await session.close();
  });

  /// A sender that allows at once and serves [file].
  HandoverClient sender(Uri link, Uint8List file) => HandoverClient(
    link,
    pollInterval: Duration.zero,
    client: MockClient((request) async {
      final action = request.url.pathSegments.last;
      return switch (action) {
        'offer' => http.Response(jsonEncode(_offerOf(file).toJson()), 200),
        'ask' => http.Response('{"receiver":"key"}', 200),
        'phase' => http.Response('{"phase":"sending"}', 200),
        'file' => http.Response.bytes(file, 206),
        _ => http.Response('', 204),
      };
    }),
  );

  Future<QuizRepository> receive(
    WidgetTester tester,
    Uint8List file, {
    QuizRepository? repository,
  }) async {
    repository ??= InMemoryQuizRepository();
    final library = QuizLibraryCubit(repository: repository);
    addTearDown(library.close);
    await tester.pumpWidget(
      MaterialApp(
        home: HandoverReceivePage(
          library: library,
          createClient: (link) => sender(link, file),
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('handover-link')),
      'https://example.com',
    );
    await tester.tap(find.byKey(const ValueKey('handover-open')));
    await tester.pump();
    expect(find.byKey(const ValueKey('handover-error')), findsOneWidget);
    await tester.enterText(
      find.byKey(const ValueKey('handover-link')),
      '$_link',
    );
    await tester.tap(find.byKey(const ValueKey('handover-open')));
    await tester.pumpAndSettle();
    expect(find.text('Party quiz'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('handover-take')));
    // Temporary files need real time.
    bool ended() =>
        find.byKey(const ValueKey('handover-done')).evaluate().isNotEmpty ||
        find.byKey(const ValueKey('handover-error')).evaluate().isNotEmpty;
    for (var i = 0; i < 100 && !ended(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    await tester.pump(const Duration(seconds: 1));
    return repository;
  }

  testWidgets('a quiz lands in the library', (tester) async {
    final quiz = Quiz(
      id: 'q',
      name: 'Party quiz',
      description: 'x',
      category: 'x',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
      questions: const [
        TrueFalseQuestion(id: 'a', prompt: 'Yes?', correctAnswer: true),
      ],
    );
    final repository = await receive(tester, utf8.encode(exportQuizJson(quiz)));
    expect(find.byKey(const ValueKey('handover-done')), findsOneWidget);
    expect((await repository.loadAll()).single.name, 'Party quiz');
  });

  testWidgets('anything else is refused like a file', (tester) async {
    final repository = await receive(tester, utf8.encode('{"no":"quiz"}'));
    expect(find.byKey(const ValueKey('handover-error')), findsOneWidget);
    expect(find.byKey(const ValueKey('handover-done')), findsNothing);
    expect(await repository.loadAll(), isEmpty);
  });

  testWidgets('a failed import is repeated without a new transfer', (
    tester,
  ) async {
    final quiz = Quiz(
      id: 'q',
      name: 'Party quiz',
      description: 'x',
      category: 'x',
      createdAt: DateTime.utc(2026),
      updatedAt: DateTime.utc(2026),
    );
    final repository = await receive(
      tester,
      utf8.encode(exportQuizJson(quiz)),
      repository: _FailsOnce(),
    );
    expect(find.byKey(const ValueKey('handover-retry-note')), findsOneWidget);
    expect(find.byKey(const ValueKey('handover-error')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('handover-retry')));
    for (
      var i = 0;
      i < 100 && find.byKey(const ValueKey('handover-done')).evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(find.byKey(const ValueKey('handover-done')), findsOneWidget);
    expect(await repository.loadAll(), hasLength(1));
  });
}

/// Storage that is full once.
class _FailsOnce implements QuizRepository {
  @override
  Future<void> saveAll(List<Quiz> quizzes) async {
    for (final quiz in quizzes) {
      await save(quiz);
    }
  }

  final _inner = InMemoryQuizRepository();
  bool _failed = false;

  @override
  Future<List<Quiz>> loadAll() => _inner.loadAll();

  @override
  Future<int?> newerSchemaVersion() => _inner.newerSchemaVersion();

  @override
  Future<void> delete(String quizId) => _inner.delete(quizId);

  @override
  Future<void> recreateExamples(DateTime timestamp) =>
      _inner.recreateExamples(timestamp);

  @override
  Future<void> save(Quiz quiz) async {
    if (!_failed) {
      _failed = true;
      throw const QuizRepositoryException('full');
    }
    return _inner.save(quiz);
  }
}
