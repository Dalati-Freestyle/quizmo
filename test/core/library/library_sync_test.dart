/// The rules of a library sync (#222, #223): overwrite, merge with its three
/// ways to decide, and repeating it.
library;

import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:quizmo/core/engine/meme_cleanup.dart';
import 'package:quizmo/core/library/library_document.dart';
import 'package:quizmo/core/library/library_sync.dart';
import 'package:quizmo/core/models/models.dart';

final _at = DateTime.utc(2026, 12, 19);
const _phone = LibraryDevice(id: 'phone', name: 'Handy');
const _pc = LibraryDevice(id: 'pc', name: 'PC');
const _box = MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.3);
const _other = MemeTextBox(left: 0.4, top: 0.6, right: 0.9, bottom: 0.9);
const _crop = MemeCrop(left: 0, top: 0, right: 0.5, bottom: 1);

/// The bytes of every picture, as a media store would hand them in.
final _bytes = <String, Uint8List>{};

MemeImage _image(int width, {List<MemeTextBox> boxes = const []}) => MemeImage(
  asset: MediaAsset.upload(
    Uint8List.fromList(img.encodePng(img.Image(width: width, height: 10))),
    'png',
  ),
  name: 'meme$width',
  boxes: boxes,
);

Quiz _quiz(String id, {String name = 'Quiz', String answer = 'Paris'}) => Quiz(
  id: id,
  name: name,
  description: 'd',
  category: 'c',
  createdAt: _at,
  updatedAt: _at,
  questions: [
    ShortAnswerQuestion(
      id: 'q1',
      prompt: 'Hauptstadt von $id?',
      acceptedAnswers: [answer],
    ),
  ],
);

var _id = 0;
String _newId() => 'new-${_id++}';

/// [from]'s library as [to] gets it: through the encoded document.
LibraryContents _send(LibraryContents contents, LibraryDevice from) {
  for (final image in contents.memes.images.values) {
    _bytes[image.id] = image.asset.bytes!;
  }
  final document = LibraryDocument.decode(
    LibraryDocument.of(
      contents,
      device: from,
      createdAt: _at,
      lengthOf: (asset) => asset.bytes?.length,
    ).encode(),
  );
  return MediaAsset.provideFrom(
    (id) => _bytes[id],
    () => document.contents(withMedia: true),
  );
}

LibraryContents _after(LibraryContents local, LibrarySyncResult result) =>
    LibraryContents(
      quizzes: [
        for (final quiz in local.quizzes)
          result.quizzes.where((q) => q.id == quiz.id).firstOrNull ?? quiz,
        for (final quiz in result.quizzes)
          if (!local.quizzes.any((q) => q.id == quiz.id)) quiz,
      ],
      memes: result.memes,
      pool: result.pool,
      cleanup: result.cleanup,
    );

LibraryContents _sync(
  LibraryContents local,
  LibraryContents sender, {
  LibraryDevice from = _phone,
  LibraryDevice to = _pc,
  LibrarySyncMode mode = LibrarySyncMode.overwrite,
  Map<String, SyncSide> Function(LibrarySyncPlan plan)? choose,
}) {
  final incoming = _send(sender, from);
  final plan = planLibrarySync(local, incoming);
  return _after(
    local,
    applyLibrarySync(
      local,
      incoming,
      plan,
      mode: mode,
      self: to.id,
      now: _at,
      createId: _newId,
      choices: choose?.call(plan) ?? const {},
    ),
  );
}

Map<String, SyncSide> Function(LibrarySyncPlan) _all(SyncSide side) =>
    (plan) => {for (final d in plan.differences) d.key: side};

void main() {
  final a = _image(20, boxes: const [_box]);
  final b = _image(30);

  LibraryContents phone() {
    final (memes, set) = const MemeLibrary().createSet('Klassiker');
    final filled = memes.addToSet(set.id, [a, b]).withFeedback({
      a.id: const MemeTemplateFeedback(good: 2, used: 5),
    });
    final party = _quiz('party').copyWith(
      questions: const [],
      format: MemeFormat(sets: [filled.sets[set.id]!.ref]),
    );
    final quizzes = [_quiz('q'), party];
    final pool = const QuestionPool().withGameStats(
      quizzes.first,
      {'q1': const QuestionStats(games: 2, answers: 8, accuracySum: 4)},
      createId: _newId,
      now: _at,
    );
    return LibraryContents(quizzes: quizzes, memes: filled, pool: pool);
  }

  test('an empty device gets everything; again nothing changes', () {
    final sender = phone();
    final pc = _sync(const LibraryContents(), sender);
    expect(pc.quizzes.map((quiz) => quiz.id), ['q', 'party']);
    expect(pc.memes.sets, sender.memes.sets);
    expect(pc.memes.images.keys, sender.memes.images.keys);
    expect(pc.memes.images[a.id]!.boxes, const [_box]);
    expect(pc.memes.feedback[a.id]!.used, 5);
    expect(pc.pool.entries.single.stats.games, 2);
    final format = pc.quizzes.last.format as MemeFormat;
    expect(pc.memes.missing(format.sets), isEmpty);

    for (final mode in LibrarySyncMode.values) {
      final plan = planLibrarySync(pc, _send(sender, _phone));
      expect(plan.differences, isEmpty);
      for (final counts in [
        plan.quizzes,
        plan.sets,
        plan.templates,
        plan.questions,
      ]) {
        expect((counts.added, counts.different), (0, 0));
      }
      final again = _sync(pc, sender, mode: mode);
      expect(again.memes, pc.memes);
      expect(again.pool, pc.pool);
      expect(again.quizzes, hasLength(2));
    }
  });

  /// Both devices know the same things in different versions, and each has
  /// something of its own.
  (LibraryContents, LibraryContents) apart() {
    final sender = phone();
    final own = _image(40);
    final pc = _sync(const LibraryContents(), sender);
    final set = pc.memes.sets.values.single;
    final changed = pc.memes
        .withImage(pc.memes.images[a.id]!.withLayout(const [_other], null))
        .addToSet(set.id, [own])
        .renameSet(set.id, 'Meine Klassiker')
        .withFeedback({a.id: const MemeTemplateFeedback(good: 1, used: 1)});
    return (
      LibraryContents(
        quizzes: [
          _quiz('q', answer: 'Rom'),
          _quiz('pc'),
        ],
        memes: changed,
        pool: pc.pool,
      ),
      LibraryContents(
        quizzes: [sender.quizzes.first, _quiz('phone'), sender.quizzes.last],
        memes: sender.memes.withImage(
          sender.memes.images[a.id]!.withLayout(const [_box], _crop),
        ),
        pool: sender.pool,
      ),
    );
  }

  test('overwriting: the sender counts, what only this device has stays', () {
    final (pc, sender) = apart();
    final incoming = _send(sender, _phone);
    final plan = planLibrarySync(pc, incoming);
    expect(plan.quizzes, (added: 2, same: 0, different: 1));
    final result = applyLibrarySync(
      pc,
      incoming,
      plan,
      mode: LibrarySyncMode.overwrite,
      self: 'pc',
      now: _at,
      createId: _newId,
    );
    // The old version goes into the history.
    expect(result.replaced.single.id, 'q');
    expect(
      (result.replaced.single.questions.single as ShortAnswerQuestion)
          .acceptedAnswers,
      ['Rom'],
    );
    final after = _after(pc, result);
    expect(
      after.quizzes.map((q) => q.id),
      unorderedEquals(['q', 'pc', 'phone', 'party']),
    );
    expect(
      (after.quizzes.first.questions.single as ShortAnswerQuestion)
          .acceptedAnswers,
      ['Paris'],
    );
    expect(after.memes.images[a.id]!.boxes, const [_box]);
    expect(after.memes.images[a.id]!.crop, _crop);
    final set = after.memes.sets.values.single;
    expect(set.name, 'Klassiker');
    expect(set.imageIds, hasLength(3), reason: 'no picture is lost');
    // Values of templates: the sender's (#223).
    expect(after.memes.feedback[a.id]!.used, 5);
    // The Meme-Party plays the set as it is here.
    final party = after.quizzes.firstWhere((q) => q.id == 'party');
    expect(after.memes.missing((party.format as MemeFormat).sets), isEmpty);
  });

  group('merging', () {
    test('needs an answer to every difference', () {
      final (pc, sender) = apart();
      final plan = planLibrarySync(pc, _send(sender, _phone));
      expect(
        plan.differences.map((d) => d.key),
        unorderedEquals([
          'quiz:q',
          'meme:${a.id}',
          'set:${pc.memes.sets.keys.single}',
        ]),
      );
      expect(
        () => _sync(pc, sender, mode: LibrarySyncMode.merge),
        throwsStateError,
      );
      expect(
        () => _sync(
          pc,
          sender,
          mode: LibrarySyncMode.merge,
          choose: (_) => {'quiz:q': SyncSide.sender},
        ),
        throwsStateError,
      );
    });

    test('only this device', () {
      final (pc, sender) = apart();
      final after = _sync(
        pc,
        sender,
        mode: LibrarySyncMode.merge,
        choose: _all(SyncSide.receiver),
      );
      expect(after.quizzes.first, pc.quizzes.first);
      expect(after.memes.images[a.id]!.boxes, const [_other]);
      expect(after.memes.images[a.id]!.crop, isNull);
      expect(after.memes.sets.values.single.name, 'Meine Klassiker');
      expect(after.quizzes.map((q) => q.id), contains('phone'));
    });

    test('only the other device', () {
      final (pc, sender) = apart();
      final after = _sync(
        pc,
        sender,
        mode: LibrarySyncMode.merge,
        choose: _all(SyncSide.sender),
      );
      expect(after.memes.images[a.id]!.crop, _crop);
      expect(after.memes.sets.values.single.name, 'Klassiker');
      expect(after.quizzes.map((q) => q.id), contains('pc'));
    });

    test('each on its own, and the counts of both together', () {
      final (pc, sender) = apart();
      Map<String, SyncSide> choose(LibrarySyncPlan plan) => {
        for (final d in plan.differences)
          d.key: d is QuizDifference ? SyncSide.receiver : SyncSide.sender,
      };
      var after = _sync(
        pc,
        sender,
        mode: LibrarySyncMode.merge,
        choose: choose,
      );
      expect(after.quizzes.first, pc.quizzes.first);
      expect(after.memes.images[a.id]!.crop, _crop);
      expect(after.memes.feedback[a.id]!.used, 6);
      expect(after.memes.feedback[a.id]!.good, 3);
      // Again, there and back: nothing counts twice.
      var back = sender;
      for (var i = 0; i < 2; i++) {
        back = _sync(
          back,
          after,
          from: _pc,
          to: _phone,
          mode: LibrarySyncMode.merge,
          choose: _all(SyncSide.receiver),
        );
        after = _sync(
          after,
          back,
          mode: LibrarySyncMode.merge,
          choose: _all(SyncSide.receiver),
        );
        for (final device in [back, after]) {
          expect(device.memes.feedback[a.id]!.used, 6);
          expect(
            device.pool.entries
                .firstWhere((entry) => entry.origin == 'q/q1')
                .stats
                .games,
            2,
          );
          expect(device.memes.sets, hasLength(1));
        }
      }
      expect(
        back.memes.sets.values.single.versionId,
        after.memes.sets.values.single.versionId,
      );
    });

    test('text boxes only one device has are taken without a question', () {
      final pc = _sync(const LibraryContents(), phone());
      final untouched = LibraryContents(
        memes: pc.memes.withImage(pc.memes.images[a.id]!.withLayout([], null)),
      );
      expect(
        planLibrarySync(
          untouched,
          _send(phone(), _phone),
        ).differences.whereType<TemplateDifference>(),
        isEmpty,
      );
      final after = _sync(untouched, pc, mode: LibrarySyncMode.merge);
      expect(after.memes.images[a.id]!.boxes, const [_box]);
      final kept = _sync(pc, untouched, choose: null);
      expect(kept.memes.images[a.id]!.boxes, const [_box]);
    });
  });

  group('question pool', () {
    PoolEntry entry(
      String id,
      String prompt, {
      PoolDifficulty? difficulty,
      List<String> tags = const [],
      int games = 0,
      int uses = 0,
    }) => PoolEntry(
      question: ShortAnswerQuestion(
        id: id,
        prompt: prompt,
        acceptedAnswers: const ['x'],
      ),
      difficulty: difficulty,
      tags: tags,
      addedAt: _at,
      timesUsed: uses,
      stats: QuestionStats(games: games, answers: games),
    );

    test('the same question under another id is found by its content', () {
      final pc = LibraryContents(
        pool: QuestionPool([
          entry('1', 'Gleich?', games: 3, tags: ['Geo']),
        ]),
      );
      final sender = LibraryContents(
        pool: QuestionPool([
          entry(
            '9',
            'Gleich?',
            games: 4,
            uses: 2,
            tags: ['geo', 'Schule'],
            difficulty: PoolDifficulty.hard,
          ),
          entry('1', 'Andere?'),
        ]),
      );
      // Id 1 is another question there: it lives in the pool only, so the
      // same id means the same entry, and the texts differ.
      final plan = planLibrarySync(pc, _send(sender, _phone));
      expect(plan.differences.single, isA<PoolDifference>());
      var after = _sync(
        pc,
        sender,
        mode: LibrarySyncMode.merge,
        choose: _all(SyncSide.receiver),
      );
      for (var i = 0; i < 2; i++) {
        final same = after.pool.entries.firstWhere(
          (e) => e.question.prompt == 'Gleich?',
        );
        expect(same.stats.games, 7);
        expect(same.timesUsed, 2);
        expect(same.tags, ['Geo', 'Schule']);
        expect(same.difficulty, PoolDifficulty.hard);
        expect(after.pool.entries, hasLength(1));
        after = _sync(
          after,
          sender,
          mode: LibrarySyncMode.merge,
          choose: _all(SyncSide.receiver),
        );
      }
      // Counts survive the store, and an exported pool has them as one.
      expect(QuestionPool.decode(after.pool.encode()), after.pool);
      final exported = after.pool.withJoinedCounts().entries.single;
      expect(exported.ownStats.games, 7);
      expect(exported.otherStats, isEmpty);
    });
  });

  group('running clean up (#223)', () {
    LibraryContents tidying(
      LibraryContents base,
      void Function(MemeCleanup session) work,
    ) {
      final session = MemeCleanup(memeCleanupQueue(base.memes));
      work(session);
      return LibraryContents(memes: base.memes, cleanup: session.toJson());
    }

    test('goes on at the same template, in the same order', () {
      final sender = tidying(
        phone(),
        (session) => session.decide(MemeCleanupChoice.keep),
      );
      final pc = _sync(const LibraryContents(), sender);
      final there = MemeCleanup.resume(sender.memes, sender.cleanup!)!;
      final here = MemeCleanup.resume(pc.memes, pc.cleanup!)!;
      expect(here.current, there.current);
      expect(here.queue, there.queue);
      expect(here.kept, there.kept);
    });

    test('replacing one is announced', () {
      final base = phone();
      final sender = tidying(
        base,
        (session) => session.decide(MemeCleanupChoice.keep),
      );
      final pc = tidying(
        _sync(const LibraryContents(), base),
        (session) => session.decide(MemeCleanupChoice.remove),
      );
      final plan = planLibrarySync(pc, _send(sender, _phone));
      expect(plan.replacesCleanup, isTrue);
      expect(_sync(pc, sender).cleanup, sender.cleanup);
      expect(
        planLibrarySync(
          const LibraryContents(),
          _send(sender, _phone),
        ).replacesCleanup,
        isFalse,
      );
    });

    test('different decisions are asked about, put off ones are none', () {
      final base = phone();
      final queue = memeCleanupQueue(base.memes);
      final sender = tidying(base, (session) {
        session
          ..decide(MemeCleanupChoice.keep)
          ..decide(MemeCleanupChoice.remove);
      });
      final pc = tidying(_sync(const LibraryContents(), base), (session) {
        session
          ..decide(MemeCleanupChoice.remove)
          ..decide(MemeCleanupChoice.later);
      });
      final plan = planLibrarySync(pc, _send(sender, _phone));
      expect(plan.differences.map((d) => d.key), ['cleanup:${queue.first}']);
      for (final side in SyncSide.values) {
        final after = _sync(
          pc,
          sender,
          mode: LibrarySyncMode.merge,
          choose: _all(side),
        );
        final session = MemeCleanup.resume(after.memes, after.cleanup!)!;
        expect(
          session.choices[queue.first],
          side == SyncSide.sender
              ? MemeCleanupChoice.keep
              : MemeCleanupChoice.remove,
        );
        expect(session.choices[queue.last], MemeCleanupChoice.remove);
      }
    });
  });
}
