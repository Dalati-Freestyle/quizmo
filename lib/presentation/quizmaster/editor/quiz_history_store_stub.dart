import '../../../core/data/quiz_history.dart';

/// Without storage the history lives as long as the app runs.
final QuizHistoryRepository _memory = QuizHistoryRepository.memory();

QuizHistoryRepository createQuizHistoryRepository() => _memory;
