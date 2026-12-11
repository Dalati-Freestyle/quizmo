/// Which version history (#108) belongs to a quiz library.
library;

import '../../../core/data/quiz_history.dart';
import '../../../core/data/quiz_repository.dart';
import 'quiz_history_store.dart';

final QuizHistoryRepository _memory = QuizHistoryRepository.memory();

/// The stored history for the persistent library, an in-memory one for a
/// library that only lives in memory (tests, demos).
QuizHistoryRepository historyFor(QuizRepository? repository) =>
    repository is InMemoryQuizRepository
    ? _memory
    : createQuizHistoryRepository();
