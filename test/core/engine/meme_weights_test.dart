/// Shares of the meme sets (#164) in quiz files and in the running party.
library;

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/meme_import.dart';
import 'package:quizmo/core/engine/quiz_engine_bloc.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/core/net/meme_server_store.dart';

MemeImage _template(String id) => MemeImage(
  asset: MediaAsset(id: id.padRight(64, '0'), mimeType: 'image/png'),
);

const _a = MemeSetRef(id: 'a', versionId: 'v', name: 'A');
const _b = MemeSetRef(id: 'b', versionId: 'v', name: 'B');
const _c = MemeSetRef(id: 'c', versionId: 'v', name: 'C');

Quiz _quiz(MemeFormat format) => Quiz(
  id: 'q',
  name: 'n',
  description: 'd',
  category: 'c',
  createdAt: DateTime.utc(2026),
  updatedAt: DateTime.utc(2026),
  format: format,
);

void main() {
  Map<String, dynamic> file(Quiz quiz) =>
      jsonDecode(jsonEncode(quiz.toJson())) as Map<String, dynamic>;

  test('files keep the shares; older ones draw by size', () {
    final quiz = _quiz(
      const MemeFormat(sets: [_a, _b], weights: {'a': 70, 'b': 0}),
    );
    final json = file(quiz);
    expect(json['schemaVersion'], Quiz.currentSchemaVersion);
    expect(Quiz.fromJson(json).format, quiz.format);
    expect(
      () => Quiz.fromJson({...json, 'schemaVersion': 28}),
      throwsA(isA<JsonContractException>()),
    );
    final old = file(_quiz(const MemeFormat(sets: [_a, _b])));
    expect((old['format'] as Map).containsKey('weights'), isFalse);
    final read = Quiz.fromJson({...old, 'schemaVersion': 28});
    expect((read.format as MemeFormat).weights, isEmpty);
  });

  test('invalid shares are refused', () {
    for (final weights in [
      {'a': 0, 'b': 0},
      {'a': -1, 'b': 5},
      {'a': 101, 'b': 5},
      {'a': 5},
      {'a': 5, 'b': 5, 'x': 5},
    ]) {
      final quiz = _quiz(MemeFormat(sets: const [_a, _b], weights: weights));
      expect(quiz.validationErrors(), isNotEmpty, reason: '$weights');
      expect(
        () => Quiz.fromJson(file(quiz)),
        throwsA(isA<Exception>()),
        reason: '$weights',
      );
    }
  });

  test('shares follow a change and a merge of the sets', () {
    const format = MemeFormat(sets: [_a, _b], weights: {'a': 60, 'b': 20});
    expect(format.copyWith(sets: [_a, _b, _c]).weights, {
      'a': 60,
      'b': 20,
      'c': 40,
    });
    expect(format.copyWith(sets: [_b]).weights, {'b': 20});
    const merged = MemeSetRef(id: 'm', versionId: 'v', name: 'M');
    final quiz = _quiz(
      const MemeFormat(
        sets: [_a, _b, _c],
        weights: {'a': 80, 'b': 50, 'c': 70},
      ),
    );
    final next = withMergedSets(quiz, {'a', 'c'}, merged);
    expect((next.format as MemeFormat).weights, {'b': 34, 'm': 100});
    expect(next.validationErrors(), isEmpty);
  });

  test('the party counts a template for its first set', () {
    var library = const MemeLibrary();
    MemeSetRef add(String name, List<MemeImage> images) {
      final (next, set) = library.createSet(name);
      library = next.addToSet(set.id, images);
      return library.sets[set.id]!.ref;
    }

    final one = add('one', [_template('1'), _template('2')]);
    final two = add('two', [_template('2'), _template('3'), _template('4')]);
    final meme = memePartyState(
      MemeFormat(sets: [two, one], weights: {one.id: 1, two.id: 3}),
      library,
    );
    expect(meme.setSizes, {two.id: 3, one.id: 1});
    final pools = meme.weightedPools!;
    expect(pools.map((pool) => pool.weight), [3, 1]);
    expect(pools.last.pool, [_template('1').id]);
  });

  group('in the running party', () {
    late QuizEngineBloc engine;
    MemeState meme() => engine.state.game.meme!;
    Future<void> send(QuizEngineEvent event) async {
      engine.add(event);
      await pumpEventQueue();
    }

    setUp(() async {
      engine = QuizEngineBloc(
        random: math.Random(3),
        meme: MemeState.start(
          const MemeFormat(
            sets: [_a, _b],
            weights: {'a': 100, 'b': 0},
            rerolls: 50,
          ),
          [
            for (var i = 0; i < 10; i++) _template('a$i'),
            for (var i = 0; i < 10; i++) _template('b$i'),
          ],
          setSizes: const {'a': 10, 'b': 10},
        ),
      );
      for (final id in ['p1', 'p2', 'p3']) {
        await send(PlayerJoinedEvent(Player(id: id, name: id)));
      }
    });
    tearDown(() => engine.close());

    test('the host changes them from the next draw on', () async {
      await send(const StartMemeRoundEvent());
      expect(
        meme().assignments.values.every((id) => id.startsWith('a')),
        isTrue,
      );
      await send(const SetMemeWeightsEvent({'a': 0, 'b': 10}));
      final p2 = meme().assignments['p2'];
      for (var i = 0; i < 8; i++) {
        await send(const RerollMemeEvent('p1'));
        expect(meme().assignments['p1'], startsWith('b'));
      }
      expect(meme().assignments['p2'], p2);
      expect(meme().quizWeights, {'a': 100, 'b': 0});
      await send(const SetMemeWeightsEvent({}));
      expect(meme().weightedPools, isNull);
    });

    test('refuses shares nobody could be dealt from', () async {
      await send(const SetMemeWeightsEvent({'a': 0, 'b': 0}));
      expect(meme().weights, {'a': 100, 'b': 0});
      expect(engine.state.notice, 'Ungültige Anteile der Meme-Sets.');
    });

    test('guests never see them, the saved game keeps them', () async {
      await send(const SetMemeWeightsEvent({'a': 40, 'b': 10}));
      final restored = MemeState.fromJson(
        jsonDecode(jsonEncode(meme().toJson())) as Map<String, dynamic>,
      );
      expect(restored.weights, meme().weights);
      expect(restored.weightedPools!.last.pool, hasLength(10));
      for (final view in [meme().forGuests(), meme().personalizedFor('p1')]) {
        expect(view.weights, isEmpty);
        expect(view.quizWeights, isEmpty);
        expect(view.setSizes, isEmpty);
      }
      expect(meme().reset().weights, meme().weights);
    });
  });
}
