import '../../../core/data/question_pool_repository.dart';
import '../editor/indexed_db_quiz_library_store.dart';
import '../../common/media_store_access.dart';

/// The pool lives in its own IndexedDB database, media included.
QuestionPoolRepository createQuestionPoolRepository() => QuestionPoolRepository(
  IndexedDbQuizLibraryStore(databaseName: 'quizmo-question-pool'),
  media: sharedMediaStore,
);
