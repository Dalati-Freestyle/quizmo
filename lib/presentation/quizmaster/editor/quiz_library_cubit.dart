/// State management for the local quiz library.
library;

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../core/data/quiz_import_export.dart';
import '../../../core/data/quiz_history.dart';
import '../../../core/data/quiz_repository.dart';
import '../../../core/models/models.dart';

/// Snapshot of the quiz library screen.
final class QuizLibraryState extends Equatable {
  /// Creates a library state.
  const QuizLibraryState({
    this.quizzes = const [],
    this.isLoading = true,
    this.isBusy = false,
    this.error,
    this.requiredSchemaVersion,
  });

  /// Current quizzes available for editing or hosting.
  final List<Quiz> quizzes;

  /// Whether the initial library read is still in progress.
  final bool isLoading;

  /// Whether an import or delete operation is in progress.
  final bool isBusy;

  /// Most recent recoverable operation error.
  final String? error;

  /// Newer file schema that requires the user to update Quizmo.
  final int? requiredSchemaVersion;

  /// Returns a copy with selected fields replaced.
  QuizLibraryState copyWith({
    List<Quiz>? quizzes,
    bool? isLoading,
    bool? isBusy,
    String? error,
    int? requiredSchemaVersion,
    bool clearError = false,
  }) => QuizLibraryState(
    quizzes: quizzes ?? this.quizzes,
    isLoading: isLoading ?? this.isLoading,
    isBusy: isBusy ?? this.isBusy,
    error: clearError ? null : error ?? this.error,
    requiredSchemaVersion: clearError
        ? null
        : requiredSchemaVersion ?? this.requiredSchemaVersion,
  );

  @override
  List<Object?> get props => [
    quizzes,
    isLoading,
    isBusy,
    error,
    requiredSchemaVersion,
  ];
}

/// Loads, seeds, imports, and deletes local quizzes.
final class QuizLibraryCubit extends Cubit<QuizLibraryState> {
  /// Creates a controller backed by [repository].
  QuizLibraryCubit({
    required QuizRepository repository,
    String Function()? createId,
    DateTime Function()? now,
    QuizHistoryRepository? history,
  }) : _repository = repository,
       history = history ?? QuizHistoryRepository.memory(),
       _createId = createId ?? _newId,
       _now = now ?? DateTime.now,
       super(const QuizLibraryState());

  final QuizRepository _repository;

  /// Versions and trash of the library (#108).
  final QuizHistoryRepository history;
  final String Function() _createId;
  final DateTime Function() _now;

  /// Repository shared with child editor routes.
  QuizRepository get repository => _repository;

  /// Loads the library and persists all format examples if it is empty.
  Future<void> load() async {
    emit(state.copyWith(isLoading: true, clearError: true));
    try {
      var (:quizzes, :newerVersion) = switch (_repository) {
        final QuizLibrarySource source => await source.loadLibrary(),
        final repository => (
          quizzes: await repository.loadAll(),
          newerVersion: await repository.newerSchemaVersion(),
        ),
      };
      // Hidden quizzes of a newer Quizmo still count: no examples over them.
      if (quizzes.isEmpty && newerVersion == null) {
        quizzes = await _saveExamples();
      }
      emit(
        QuizLibraryState(
          quizzes: quizzes,
          isLoading: false,
          error: newerVersion == null
              ? null
              : 'Some quizzes were saved by a newer version of Quizmo '
                    '(quiz schemaVersion $newerVersion) and are hidden. '
                    'Update Quizmo to see them; they are kept unchanged.',
        ),
      );
    } on Object catch (error) {
      emit(
        QuizLibraryState(
          quizzes: state.quizzes,
          isLoading: false,
          error: _errorMessage(error),
        ),
      );
    }
  }

  /// Imports [contents] only after decoding and validating the complete file.
  Future<Quiz?> importContents(String contents) async {
    emit(state.copyWith(isBusy: true, clearError: true));
    try {
      final imported = await importQuiz(
        contents: contents,
        repository: _repository,
        createId: _createId,
        now: _now,
      );
      // `isLoading` defaults to true: a finished import must clear it, or the
      // library keeps showing its loading screen.
      emit(
        QuizLibraryState(
          quizzes: await _repository.loadAll(),
          isLoading: false,
        ),
      );
      return imported;
    } on Object catch (error) {
      emit(
        state.copyWith(
          isBusy: false,
          error: _errorMessage(error),
          requiredSchemaVersion: error is QuizImportUpdateRequiredException
              ? error.requiredSchemaVersion
              : null,
        ),
      );
      return null;
    }
  }

  /// Saves [quizzes] (an imported Meme-Party, or quizzes following their
  /// meme sets, #116); a quiz with a known id becomes a new version of it.
  Future<void> saveVersions(List<Quiz> quizzes) async {
    if (quizzes.isEmpty) return;
    emit(state.copyWith(isBusy: true, clearError: true));
    try {
      for (final quiz in quizzes) {
        final saved = quiz.copyWith(updatedAt: _now().toUtc());
        saved.validate();
        await _repository.save(saved);
        await history.update((h) => h.withVersion(saved, _now().toUtc()));
      }
      emit(
        QuizLibraryState(
          quizzes: await _repository.loadAll(),
          isLoading: false,
        ),
      );
    } on Object catch (error) {
      emit(state.copyWith(isBusy: false, error: _errorMessage(error)));
    }
  }

  /// Deletes [quiz] from the library.
  Future<void> delete(Quiz quiz) async {
    emit(state.copyWith(isBusy: true, clearError: true));
    try {
      // Deleted quizzes go to the trash first (#108).
      await history.update((h) => h.withTrashed(quiz, _now().toUtc()));
      await _repository.delete(quiz.id);
      var quizzes = await _repository.loadAll();
      if (quizzes.isEmpty) {
        quizzes = await _saveExamples();
      }
      emit(QuizLibraryState(quizzes: quizzes, isLoading: false));
    } on Object catch (error) {
      emit(state.copyWith(isBusy: false, error: _errorMessage(error)));
    }
  }

  /// Brings [entry] back from the trash; a quiz with the same id that was
  /// created meanwhile is kept, the restored one gets a new id.
  Future<void> restoreTrashed(TrashedQuiz entry) async {
    emit(state.copyWith(isBusy: true, clearError: true));
    try {
      final current = await history.load();
      var quiz = await history.restoreTrashed(current, entry);
      final existing = await _repository.loadAll();
      if (existing.any((other) => other.id == quiz.id)) {
        quiz = quiz.copyWith(id: _createId());
      }
      await _repository.save(quiz);
      await history.save(current.withoutTrashed(entry.id));
      emit(
        QuizLibraryState(
          quizzes: await _repository.loadAll(),
          isLoading: false,
        ),
      );
    } on Object catch (error) {
      emit(state.copyWith(isBusy: false, error: _errorMessage(error)));
    }
  }

  /// Deletes [entry] (or with `null` the whole trash) for good.
  Future<void> purgeTrash([TrashedQuiz? entry]) => history.update(
    (h) => entry == null
        ? h.emptiedTrash()
        : h.withoutTrashed(entry.id, forget: true),
  );

  Future<List<Quiz>> _saveExamples() async {
    await _repository.recreateExamples(_now());
    return _repository.loadAll();
  }

  static String _newId() =>
      DateTime.now().microsecondsSinceEpoch.toRadixString(36);

  static String _errorMessage(Object error) => switch (error) {
    QuizImportException(:final message) => message,
    QuizRepositoryException(:final message) => message,
    QuizValidationException(:final messages) => messages.join('\n'),
    _ => 'Could not update the quiz library: $error',
  };
}
