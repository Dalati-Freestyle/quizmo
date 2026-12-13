/// Benchmark of the local libraries (#125): how long loading, saving and a
/// small change take for libraries of a given size, and how much memory the
/// process needs for it.
///
/// Every scenario runs in a process of its own, so the peak memory
/// (`ProcessInfo.maxRss`) belongs to that scenario alone:
///
/// ```text
/// dart run tool/bench/library_bench.dart <kind> <megabytes> <dir> [label]
///   kind: memes | quizzes
/// ```
///
/// It prints one JSON line with the results. `tool/bench/run_library_bench.dart`
/// runs the whole matrix and writes `docs/benchmarks/library.json`.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:quizmo/core/data/quiz_library_store_io.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';

import 'library_bench_setup.dart';

/// Size of one synthetic picture: about what a meme template or a quiz
/// photo weighs.
const pictureBytes = 200 * 1024;

Future<void> main(List<String> args) async {
  final kind = args[0];
  final megabytes = int.parse(args[1]);
  final directory = Directory(args[2]);
  final label = args.length > 3 ? args[3] : 'current';
  if (directory.existsSync()) directory.deleteSync(recursive: true);
  directory.createSync(recursive: true);
  final count = megabytes * 1024 * 1024 ~/ pictureBytes;
  final result = <String, Object?>{
    'kind': kind,
    'label': label,
    'megabytes': megabytes,
    'pictures': count,
  };
  final watch = Stopwatch();
  Future<int> time(Future<void> Function() work) async {
    watch
      ..reset()
      ..start();
    await work();
    watch.stop();
    return watch.elapsedMilliseconds;
  }

  final pictures = [for (var i = 0; i < count; i++) _picture(i)];
  if (kind == 'memes') {
    var library = const MemeLibrary();
    final (created, set) = library.createSet('Bench');
    library = created.addToSet(set.id, [
      for (final (i, bytes) in pictures.indexed)
        MemeImage(asset: MediaAsset.upload(bytes, 'jpg'), name: 'meme-$i'),
    ]);
    pictures.clear();
    final repository = memeRepositoryFor(directory);
    result['saveAllMs'] = await time(() => repository.save(library));
    // A fresh process would load from here; drop what we hold.
    library = const MemeLibrary();
    late MemeLibrary loaded;
    final fresh = freshMemeRepositoryFor(directory);
    result['loadMs'] = await time(() async {
      loaded = await fresh.load();
    });
    result['loadedPictures'] = loaded.images.length;
    final first = loaded.images.values.first;
    final changed = loaded.withImage(
      first.copyWith(
        boxes: [
          ...first.effectiveBoxes,
          const MemeTextBox(left: 0.1, top: 0.1, right: 0.5, bottom: 0.2),
        ],
      ),
    );
    result['saveSmallChangeMs'] = await time(() => fresh.save(changed));
  } else {
    final quizzes = <Quiz>[];
    const perQuiz = 20;
    for (var q = 0; q * perQuiz < pictures.length; q++) {
      quizzes.add(
        Quiz(
          id: 'quiz-$q',
          name: 'Bench $q',
          description: 'd',
          category: 'c',
          createdAt: DateTime.utc(2026),
          updatedAt: DateTime.utc(2026),
          questions: [
            for (
              var i = q * perQuiz;
              i < (q + 1) * perQuiz && i < pictures.length;
              i++
            )
              MultipleChoiceQuestion(
                id: 'q$i',
                prompt: 'Frage $i',
                options: const [
                  AnswerOption(id: 'a', label: 'A'),
                  AnswerOption(id: 'b', label: 'B'),
                ],
                correctOptionId: 'a',
                media: [
                  ImageAttachment(asset: MediaAsset.upload(pictures[i], 'jpg')),
                ],
              ),
          ],
        ),
      );
    }
    pictures.clear();
    final repository = quizRepositoryFor(directory);
    result['saveAllMs'] = await time(() async {
      for (final quiz in quizzes) {
        await repositoryAdd(repository, quiz);
      }
    });
    result['quizzes'] = quizzes.length;
    final last = quizzes.last;
    quizzes.clear();
    late List<Quiz> loaded;
    final fresh = freshQuizRepositoryFor(directory);
    result['loadMs'] = await time(() async {
      loaded = await fresh.loadAll();
    });
    result['loadedQuizzes'] = loaded.length;
    result['saveSmallChangeMs'] = await time(
      () => fresh.save(last.copyWith(name: 'Umbenannt')),
    );
  }
  result['diskBytes'] = _diskBytes(directory);
  result['maxRssMb'] = ProcessInfo.maxRss ~/ (1024 * 1024);
  stdout.writeln(jsonEncode(result));
  directory.deleteSync(recursive: true);
}

/// A JPEG-looking picture whose content (and so its id) is unique per [seed]
/// and does not compress, like a real photo.
Uint8List _picture(int seed) {
  final bytes = Uint8List(pictureBytes);
  var state = 0x9E3779B9 ^ (seed * 0x85EBCA6B);
  final words = bytes.buffer.asUint32List();
  for (var i = 0; i < words.length; i++) {
    state ^= (state << 13) & 0xffffffff;
    state ^= state >> 17;
    state ^= (state << 5) & 0xffffffff;
    words[i] = state;
  }
  bytes
    ..[0] = 0xFF
    ..[1] = 0xD8
    ..[2] = 0xFF
    ..[3] = 0xE0;
  return bytes;
}

int _diskBytes(Directory directory) => directory
    .listSync(recursive: true)
    .whereType<File>()
    .fold(0, (sum, file) => sum + file.lengthSync());

// Keep the imports used even when the setup changes.
// ignore: unused_element
final _keep = [FileQuizLibraryStore, QuizLibraryStore];
