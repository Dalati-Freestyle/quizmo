import '../../../core/data/quiz_history.dart';
import 'indexed_db_quiz_library_store.dart';
import '../../common/media_store_access.dart';

/// Versions and trash live in their own IndexedDB database.
QuizHistoryRepository createQuizHistoryRepository() => QuizHistoryRepository(
  IndexedDbQuizLibraryStore(databaseName: 'quizmo-quiz-history'),
  media: sharedMediaStore,
);
