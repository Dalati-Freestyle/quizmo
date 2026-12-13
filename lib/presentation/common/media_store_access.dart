/// The one media store of this device (#125), shared by quiz library,
/// question pool, version history and meme library, so media they have in
/// common are stored and held in memory once.
library;

import 'dart:async';

import '../../core/data/media_store.dart';
import '../../core/data/quiz_repository.dart';
import '../memes/meme_library_store.dart';
import '../quizmaster/editor/quiz_history_store.dart';
import '../quizmaster/editor/quiz_library_repository.dart';
import '../quizmaster/pool/question_pool_store.dart';
import 'media_store_factory.dart';

/// The shared store, created on first use.
MediaStore get sharedMediaStore => _store ??= createMediaStore();
MediaStore? _store;

/// Deletes media no library references any more (#125): what the trash
/// purge, a deleted quiz or a removed meme set left behind. Runs inside the
/// store's lock, so no save can lose its media to it; gives up (deleting
/// nothing) when one library cannot be read.
Future<int> sweepSharedMedia() {
  final store = sharedMediaStore;
  return store.exclusive(() async {
    final referenced = <String>{};
    final quizzes = createQuizRepository();
    if (quizzes is PersistentQuizRepository) {
      referenced.addAll(await quizzes.referencedMedia());
    }
    referenced
      ..addAll(await createQuestionPoolRepository().referencedMedia())
      ..addAll(await createQuizHistoryRepository().referencedMedia())
      ..addAll(await createMemeLibraryRepository().referencedMedia());
    return store.sweep(referenced);
  });
}

/// Sweeps once, a while after the start, so it never competes with loading
/// the libraries.
void scheduleMediaSweep({Duration after = const Duration(seconds: 30)}) {
  if (_sweepScheduled || !mediaSweepEnabled) return;
  _sweepScheduled = true;
  Timer(after, () => unawaited(sweepSharedMedia().catchError((Object _) => 0)));
}

bool _sweepScheduled = false;

/// Off in widget tests (`test/flutter_test_config.dart`): a timer of half a
/// minute would outlive every test.
bool mediaSweepEnabled = true;
