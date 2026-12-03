import '../../../core/data/question_pool_repository.dart';

/// Without storage the pool lives as long as the app runs.
QuestionPoolRepository createQuestionPoolRepository() =>
    QuestionPoolRepository(MemoryQuizLibraryStore());
