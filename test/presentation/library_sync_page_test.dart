/// The page that takes a library over (#222, #223): overview, overwrite,
/// merge with its three ways, and what stands in the way.
library;

import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/data/media_store.dart';
import 'package:quizmo/core/data/meme_cleanup_progress.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/question_pool_repository.dart';
import 'package:quizmo/core/data/quiz_history.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/engine/meme_cleanup.dart';
import 'package:quizmo/core/library/library_document.dart';
import 'package:quizmo/core/library/library_media.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/library_sync/library_sync_page.dart';
import 'package:quizmo/presentation/library_sync/library_sync_service.dart';
import 'package:quizmo/presentation/library_sync/library_transfer.dart';
import 'package:quizmo/presentation/memes/meme_library_access.dart';

const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.6, bottom: 0.3);
const _other = MemeTextBox(left: 0.3, top: 0.6, right: 0.9, bottom: 0.9);

final _picture = MediaAsset.upload(
  Uint8List.fromList(
    img.encodePng(
      img.Image(width: 120, height: 80)..clear(img.ColorRgb8(40, 90, 120)),
    ),
  ),
  'png',
);

/// The file of a medium somebody deleted.
final class _GoneFile implements MediaSource {
  const _GoneFile();

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

LibrarySyncService _service(String name) {
  final media = MemoryMediaStore();
  return LibrarySyncService(
    quizzes: InMemoryQuizRepository(),
    history: QuizHistoryRepository.memory(),
    memes: MemeLibraryAccess(MemeLibraryRepository.memory()),
    pool: QuestionPoolRepository(MemoryQuizLibraryStore()),
    cleanup: MemeCleanupProgress(MemoryQuizLibraryStore()),
    media: media,
    self: LibraryDevice(id: name, name: name),
    now: () => DateTime.utc(2026, 12, 19),
  );
}

Future<LibrarySyncService> _filled(
  String name,
  MemeTextBox box, {
  MemeCleanupChoice? tidied,
}) async {
  final service = _service(name);
  final at = DateTime.utc(2026, 12, 1);
  await service.quizzes.save(
    Quiz(
      id: 'q',
      name: 'Quiz von $name',
      description: 'd',
      category: 'c',
      createdAt: at,
      updatedAt: at,
    ),
  );
  const set = MemeSet(id: 'set', versionId: 'v', name: 'Klassiker');
  final library = await service.memes.update(
    (library) => library.withSet(set).addToSet('set', [
      MemeImage(asset: _picture, name: 'drake', boxes: [box]),
    ]),
  );
  if (tidied != null) {
    await service.cleanup.replace(
      (MemeCleanup(memeCleanupQueue(library))..decide(tidied)).toJson(),
    );
  }
  return service;
}

void main() {
  Future<LibrarySyncService> open(
    WidgetTester tester, {
    MemeCleanupChoice? mine,
    MemeCleanupChoice? theirs,
    Size size = const Size(700, 1800),
  }) async {
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    late LibrarySyncService pc;
    late LibraryDocument document;
    late LibraryMediaReader read;
    await tester.runAsync(() async {
      final phone = await _filled('Handy', _box, tidied: theirs);
      pc = await _filled('PC', _other, tidied: mine);
      final sent = await phone.document(await phone.load());
      final opened = await openLibrary(
        MemoryLibraryBytes(libraryFileBytes(sent)),
      );
      document = opened.document;
      read = opened.read;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<bool>(
                  builder: (_) => LibrarySyncPage(
                    document: document,
                    service: pc,
                    read: read,
                  ),
                ),
              ),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('öffnen'));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 50)),
    );
    await tester.pumpAndSettle();
    return pc;
  }

  Finder key(String value) => find.byKey(ValueKey('library-sync-$value'));

  Future<void> take(WidgetTester tester) async {
    await tester.tap(key('take'));
    for (var i = 0; i < 10; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    await tester.pumpAndSettle();
  }

  Future<List<MemeTextBox>> boxes(LibrarySyncService service) async =>
      (await service.memes.load()).images[_picture.id]!.boxes;

  testWidgets('overwriting is the standard and warns about a clean up', (
    tester,
  ) async {
    final pc = await open(
      tester,
      mine: MemeCleanupChoice.remove,
      theirs: MemeCleanupChoice.keep,
    );
    expect(find.text('Bibliothek von „Handy“'), findsOneWidget);
    expect(find.text('1 unterschiedlich'), findsNWidgets(2));
    expect(key('cleanup'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await take(tester);
    expect(find.text('öffnen'), findsOneWidget);
    expect((await pc.quizzes.loadAll()).single.name, 'Quiz von Handy');
    expect(await boxes(pc), [_box]);
    final history = await pc.history.load();
    expect(history.versionsOf('q'), hasLength(2));
  });

  testWidgets('merging asks: all of one device, or each on its own', (
    tester,
  ) async {
    final pc = await open(tester);
    expect(key('cleanup'), findsNothing);
    await tester.tap(key('merge'));
    await tester.pumpAndSettle();
    await tester.tap(key('take'));
    await tester.pumpAndSettle();
    expect(find.text('Nur PC (dieses Gerät)'), findsOneWidget);
    expect(find.text('Nur Handy'), findsOneWidget);
    FilledButton button() => tester.widget<FilledButton>(key('take'));
    expect(button().onPressed, isNull, reason: 'nothing chosen');
    await tester.tap(key('by-sender'));
    await tester.pumpAndSettle();
    expect(button().onPressed, isNotNull);

    // One by one: both versions side by side.
    await tester.tap(key('by-each'));
    await tester.pumpAndSettle();
    expect(button().onPressed, isNull);
    expect(find.text('Noch 2 offen'), findsOneWidget);
    expect((await pc.quizzes.loadAll()).single.name, 'Quiz von PC');
    await tester.tap(key('quiz:q-receiver'));
    await tester.pumpAndSettle();
    final theirs = key('meme:${_picture.id}-sender');
    await tester.scrollUntilVisible(theirs, 200);
    await tester.pumpAndSettle();
    await tester.tap(theirs);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await take(tester);
    expect((await pc.quizzes.loadAll()).single.name, 'Quiz von PC');
    expect(await boxes(pc), [_box]);
  });

  testWidgets('a file too large for a browser is refused before reading', (
    tester,
  ) async {
    final service = _service('Browser');
    bool? taken;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () async => taken = await importLibrary(
                context,
                service,
                pick: () async =>
                    (path: null, bytes: null, size: 3 * 1024 * 1024 * 1024),
              ),
              child: const Text('import'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('import'));
    await tester.pumpAndSettle();
    expect(find.textContaining('zu groß für den Browser'), findsOneWidget);
    expect(taken, isFalse);
  });

  testWidgets('the export forgets an error once its cause is left out', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(700, 1800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final service = await tester.runAsync(() async {
      final service = await _filled('PC', _box);
      final quiz = (await service.quizzes.loadAll()).single;
      await service.quizzes.save(
        quiz.copyWith(
          questions: [
            TrueFalseQuestion(
              id: 'gone',
              prompt: 'Bild?',
              correctAnswer: true,
              media: [
                ImageAttachment(
                  asset: MediaAsset.stored(
                    id: 'a' * 64,
                    mimeType: 'image/png',
                    source: const _GoneFile(),
                  ),
                ),
              ],
            ),
          ],
        ),
      );
      return service;
    });
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => exportLibrary(context, service!),
              child: const Text('öffnen'),
            ),
          ),
        ),
      ),
    );
    Future<void> settle() async {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pumpAndSettle();
    }

    await tester.tap(find.text('öffnen'));
    await tester.pump();
    await settle();
    const gone = 'Ein Bild, Ton oder Video fehlt auf diesem Gerät.';
    expect(find.text(gone), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('library-export-quizzes')));
    await tester.tap(find.byKey(const ValueKey('library-export-pool')));
    await settle();
    expect(find.text(gone), findsNothing);
    expect(
      tester
          .widget<FilledButton>(find.byKey(const ValueKey('library-export-go')))
          .enabled,
      isTrue,
    );
  });
}
