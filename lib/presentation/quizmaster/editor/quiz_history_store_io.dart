import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/data/quiz_history.dart';
import '../../../core/data/quiz_library_store_io.dart';
import '../../common/media_store_access.dart';

/// Versions and trash live in their own file next to the quiz library.
QuizHistoryRepository createQuizHistoryRepository() => QuizHistoryRepository(
  FileQuizLibraryStore(
    () async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'quiz-history'),
    ),
  ),
  media: sharedMediaStore,
);
