import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../core/data/question_pool_repository.dart';
import '../../../core/data/quiz_library_store_io.dart';
import '../../common/media_store_access.dart';

/// The pool lives in its own file next to the quiz library.
QuestionPoolRepository createQuestionPoolRepository() => QuestionPoolRepository(
  FileQuizLibraryStore(
    () async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'question-pool'),
    ),
  ),
  media: sharedMediaStore,
);
