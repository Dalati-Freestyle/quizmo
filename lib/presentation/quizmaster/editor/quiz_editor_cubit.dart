/// State management for editing one quiz definition.
library;

import 'dart:async';

import 'package:bloc/bloc.dart';
import 'package:equatable/equatable.dart';

import '../../../core/data/quiz_history.dart';
import '../../../core/data/quiz_repository.dart';
import '../../../core/models/models.dart';
import 'editor_link.dart';

/// Snapshot of the quiz editor.
final class QuizEditorState extends Equatable {
  /// Creates an editor state for [draft].
  const QuizEditorState({
    required this.draft,
    this.isSaving = false,
    this.error,
    this.canUndo = false,
    this.canRedo = false,
    this.lockedBy = const {},
  });

  /// Questions somebody else edits right now (#93): id → name.
  final Map<String, String> lockedBy;

  /// Whether a change can be taken back or restored (#108).
  final bool canUndo;
  final bool canRedo;

  /// Mutable-by-replacement quiz definition shown in the editor.
  final Quiz draft;

  /// Whether the draft is currently being written to the repository.
  final bool isSaving;

  /// Most recent validation or persistence error.
  final String? error;

  /// Returns a copy with selected fields replaced.
  QuizEditorState copyWith({
    Quiz? draft,
    bool? isSaving,
    String? error,
    bool clearError = false,
    bool? canUndo,
    bool? canRedo,
    Map<String, String>? lockedBy,
  }) => QuizEditorState(
    lockedBy: lockedBy ?? this.lockedBy,
    draft: draft ?? this.draft,
    isSaving: isSaving ?? this.isSaving,
    error: clearError ? null : error ?? this.error,
    canUndo: canUndo ?? this.canUndo,
    canRedo: canRedo ?? this.canRedo,
  );

  @override
  List<Object?> get props => [
    draft,
    isSaving,
    error,
    canUndo,
    canRedo,
    lockedBy,
  ];
}

/// Edits and saves a quiz without exposing persistence to widgets.
final class QuizEditorCubit extends Cubit<QuizEditorState> {
  /// Creates an editor for [quiz] backed by [repository].
  QuizEditorCubit({
    required QuizRepository repository,
    required Quiz quiz,
    DateTime Function()? now,
    QuizHistoryRepository? history,
    EditorLink? link,
  }) : _repository = repository,
       history = history ?? QuizHistoryRepository.memory(),
       _now = now ?? DateTime.now,
       super(QuizEditorState(draft: quiz)) {
    if (link != null) attachLink(link);
  }

  /// Connects (or with `null` disconnects) a shared editing session (#93).
  void attachLink(EditorLink? link) {
    for (final subscription in _linkSubscriptions) {
      unawaited(subscription.cancel());
    }
    _linkSubscriptions.clear();
    this.link = link;
    if (link == null) {
      if (!isClosed) emit(state.copyWith(lockedBy: const {}));
      return;
    }
    _linkSubscriptions.add(
      link.remoteDrafts.listen((quiz) {
        if (isClosed || quiz == state.draft) return;
        // Undo would revert the others' work: start afresh.
        _undo.clear();
        _redo.clear();
        emit(state.copyWith(draft: quiz, canUndo: false, canRedo: false));
      }),
    );
    _linkSubscriptions.add(
      link.lockHolders.listen((locks) {
        if (!isClosed) emit(state.copyWith(lockedBy: locks));
      }),
    );
  }

  /// Shared editing session (#93), if any.
  EditorLink? link;
  final List<StreamSubscription<Object?>> _linkSubscriptions = [];

  /// Asks to edit question [id] in a shared session: `null` when granted,
  /// else who edits it now.
  Future<String?> beginQuestionEdit(String id) async =>
      link == null ? null : await link!.lockQuestion(id);

  void endQuestionEdit(String id) => link?.unlockQuestion(id);

  @override
  Future<void> close() async {
    for (final subscription in _linkSubscriptions) {
      await subscription.cancel();
    }
    return super.close();
  }

  final QuizRepository _repository;
  final DateTime Function() _now;

  /// Every save adds a version (#108).
  final QuizHistoryRepository history;

  /// Earlier drafts for undo, newest last, and undone ones for redo (#108).
  final List<Quiz> _undo = [];
  final List<Quiz> _redo = [];

  /// Most changes kept for undo.
  static const undoLimit = 100;

  /// Typing in the same field within this time is one step.
  static const _coalesce = Duration(milliseconds: 1200);
  String? _lastKind;
  DateTime? _lastChangeAt;

  /// Takes the last change back.
  void undo() {
    if (_undo.isEmpty) return;
    final before = state.draft;
    _redo.add(state.draft);
    _lastKind = null;
    emit(
      state.copyWith(
        draft: _undo.removeLast(),
        canUndo: _undo.isNotEmpty,
        canRedo: true,
        clearError: true,
      ),
    );
    link?.draftChanged(before, state.draft);
  }

  /// Restores the last change that was taken back.
  void redo() {
    if (_redo.isEmpty) return;
    final before = state.draft;
    _undo.add(state.draft);
    _lastKind = null;
    emit(
      state.copyWith(
        draft: _redo.removeLast(),
        canUndo: true,
        canRedo: _redo.isNotEmpty,
        clearError: true,
      ),
    );
    link?.draftChanged(before, state.draft);
  }

  /// Replaces the whole draft (e.g. with a restored version, #108); it can be
  /// taken back like every other change.
  void replaceDraft(Quiz draft) => _replaceDraft(draft);

  /// Replaces the general metadata while retaining questions and teams.
  void updateMetadata({
    required String name,
    required String description,
    required String category,
  }) => _replaceDraft(
    state.draft.copyWith(
      name: name,
      description: description,
      category: category,
    ),
    kind: 'metadata',
  );

  /// Adds [team] to the end of the team list.
  void addTeam(Team team) =>
      _replaceDraft(state.draft.copyWith(teams: [...state.draft.teams, team]));

  /// Replaces [team] by matching its ID.
  void updateTeam(Team team) => _replaceDraft(
    state.draft.copyWith(
      teams: [
        for (final existing in state.draft.teams)
          if (existing.id == team.id) team else existing,
      ],
    ),
  );

  /// Removes the team identified by [teamId].
  void removeTeam(String teamId) => _replaceDraft(
    state.draft.copyWith(
      teams: state.draft.teams
          .where((team) => team.id != teamId)
          .toList(growable: false),
    ),
  );

  /// Adds [question] to the end of the question bank.
  void addQuestion(Question question) => _replaceDraft(
    state.draft.copyWith(questions: [...state.draft.questions, question]),
  );

  /// Adds [questions] to the end of the question bank as one undo step (a
  /// table import, #105).
  void addQuestions(List<Question> questions) {
    if (questions.isEmpty) return;
    _replaceDraft(
      state.draft.copyWith(questions: [...state.draft.questions, ...questions]),
    );
  }

  /// Replaces [question] by matching its ID.
  void updateQuestion(Question question) => _replaceDraft(
    state.draft.copyWith(
      questions: [
        for (final existing in state.draft.questions)
          if (existing.id == question.id) question else existing,
      ],
    ),
  );

  /// Removes the question identified by [questionId].
  ///
  /// Slides placed before it move on to the question that followed it.
  void removeQuestion(String questionId) {
    final questions = state.draft.questions;
    final index = questions.indexWhere((question) => question.id == questionId);
    final next = index >= 0 && index + 1 < questions.length
        ? questions[index + 1].id
        : null;
    _replaceDraft(
      state.draft.copyWith(
        questions: questions
            .where((question) => question.id != questionId)
            .toList(growable: false),
        slides: [
          for (final slide in state.draft.slides)
            slide.beforeQuestionId == questionId
                ? slide.copyWith(beforeQuestionId: next)
                : slide,
        ],
      ),
    );
  }

  /// Applies [edit] to every question matching [where]; all other settings
  /// of those questions stay as they are.
  void bulkEditQuestions(
    QuestionBulkEdit edit,
    bool Function(Question question) where,
  ) => _replaceDraft(
    state.draft.copyWith(
      questions: [
        for (final question in state.draft.questions)
          where(question) ? edit.apply(question) : question,
      ],
    ),
  );

  /// Replaces the logo, colours and font of the quiz (#97).
  void setDesign(QuizDesign design) =>
      _replaceDraft(state.draft.copyWith(design: design));

  /// Adds [slide] or replaces the slide with the same id.
  void saveSlide(InfoSlide slide) {
    final slides = [...state.draft.slides];
    final index = slides.indexWhere((existing) => existing.id == slide.id);
    if (index < 0) {
      slides.add(slide);
    } else {
      slides[index] = slide;
    }
    _replaceDraft(state.draft.copyWith(slides: slides));
  }

  /// Removes the interstitial slide [slideId].
  void removeSlide(String slideId) => _replaceDraft(
    state.draft.copyWith(
      slides: [
        for (final slide in state.draft.slides)
          if (slide.id != slideId) slide,
      ],
    ),
  );

  /// Moves a question from [oldIndex] to [newIndex].
  void reorderQuestions(int oldIndex, int newIndex) {
    final questions = [...state.draft.questions];
    final question = questions.removeAt(oldIndex);
    questions.insert(newIndex, question);
    _replaceDraft(state.draft.copyWith(questions: questions));
  }

  // ---------------------------------------------------------------- format ---

  /// Plays the quiz as a plain list of questions.
  ///
  /// The questions stay; the board layout is remembered in case the host
  /// switches back to Jeopardy.
  void useStandardFormat({
    SolutionRevealMode revealMode = SolutionRevealMode.afterEachQuestion,
  }) {
    if (_board case final board?) _stashedBoard = board;
    _replaceDraft(
      state.draft.copyWith(
        format: StandardFormat(
          revealMode: revealMode,
          wrongPenalty: state.draft.format.wrongPenalty,
        ),
      ),
    );
  }

  /// Sets what a wrong answer costs in the whole quiz; `null` leaves it to
  /// the questions (on a board: to the points of the row).
  void setWrongPenalty(WrongPenalty? penalty) {
    switch (state.draft.format) {
      case StandardFormat(:final revealMode):
        _replaceDraft(
          state.draft.copyWith(
            format: StandardFormat(
              revealMode: revealMode,
              wrongPenalty: penalty,
            ),
          ),
        );
      case KnockoutFormat(:final lives):
        _replaceDraft(
          state.draft.copyWith(
            format: KnockoutFormat(lives: lives, wrongPenalty: penalty),
          ),
        );
      case JeopardyFormat():
        _updateBoard((board) => board.copyWith(wrongPenalty: penalty));
      case PokerFormat() || SnowflakeFormat() || MemeFormat():
        break;
    }
  }

  /// Plays the quiz as a Jeopardy board.
  ///
  /// Reuses the previous board of this editing session or starts a blank
  /// 5 × 5 one.
  void useJeopardyFormat() {
    if (_board != null) return;
    final board = _stashedBoard ?? JeopardyBoard.blank();
    _replaceDraft(state.draft.copyWith(format: JeopardyFormat(board)));
  }

  /// Plays the quiz as "Biggest Snowflake": the rarest answer wins.
  ///
  /// The format stores no solutions, so the questions lose theirs.
  void useSnowflakeFormat({
    SnowflakeScoring scoring = SnowflakeScoring.winnerOnly,
  }) {
    if (_board case final board?) _stashedBoard = board;
    _replaceDraft(
      state.draft.copyWith(
        format: SnowflakeFormat(scoring: scoring),
        questions: [
          for (final question in state.draft.questions)
            question.supportsUniqueness ? question.withoutSolution() : question,
        ],
      ),
    );
  }

  /// Switches to the Meme-Party (#116) or changes its settings. A meme quiz
  /// has no questions, teams, jokers or slides; switching drops them (the
  /// editor's undo brings them back).
  void useMemeFormat([MemeFormat? format]) {
    if (_board case final board?) _stashedBoard = board;
    final current = switch (state.draft.format) {
      final MemeFormat meme => meme,
      _ => const MemeFormat(),
    };
    _replaceDraft(
      state.draft.copyWith(
        format: format ?? current,
        questions: const [],
        teams: const [],
        jokers: const [],
        slides: const [],
      ),
    );
  }

  /// Switches to the knock-out format (#102) or changes its lives.
  void useKnockoutFormat({int? lives}) {
    if (_board case final board?) _stashedBoard = board;
    final current = switch (state.draft.format) {
      KnockoutFormat(:final lives) => lives,
      _ => 3,
    };
    _replaceDraft(
      state.draft.copyWith(
        format: KnockoutFormat(
          lives: lives ?? current,
          wrongPenalty: state.draft.format.wrongPenalty,
        ),
      ),
    );
  }

  /// Switches to the poker format or changes its settings.
  ///
  /// Settings left out keep their current value; [clearMaxStake] removes the
  /// upper stake limit.
  void usePokerFormat({
    int? startingChips,
    int? minStake,
    int? maxStake,
    bool clearMaxStake = false,
  }) {
    if (_board case final board?) _stashedBoard = board;
    final current = switch (state.draft.format) {
      final PokerFormat poker => poker,
      StandardFormat() ||
      JeopardyFormat() ||
      SnowflakeFormat() ||
      KnockoutFormat() ||
      MemeFormat() => const PokerFormat(),
    };
    _replaceDraft(
      state.draft.copyWith(
        format: PokerFormat(
          startingChips: startingChips ?? current.startingChips,
          minStake: minStake ?? current.minStake,
          maxStake: clearMaxStake ? null : maxStake ?? current.maxStake,
        ),
      ),
    );
  }

  /// Switches the board rules.
  void updateBoardRules({
    bool? penalizeWrongAnswers,
    bool? allowSteal,
    BoardAnswerers? answerers,
  }) => _updateBoard(
    (board) => board.copyWith(
      penalizeWrongAnswers: penalizeWrongAnswers,
      allowSteal: allowSteal,
      answerers: answerers,
    ),
  );

  /// Appends an empty category.
  void addCategory() => _updateBoard(
    (board) => board.copyWith(
      categories: [
        ...board.categories,
        JeopardyCategory(
          name: 'Category ${board.categories.length + 1}',
          cells: _emptyCells(board.rowCount),
        ),
      ],
    ),
  );

  /// Renames the category in column [index].
  void renameCategory(int index, String name) => _updateBoard(
    (board) => board.copyWith(
      categories: [
        for (var i = 0; i < board.categories.length; i++)
          if (i == index)
            board.categories[i].copyWith(name: name)
          else
            board.categories[i],
      ],
    ),
  );

  /// Removes the category in column [index] together with its questions.
  void removeCategory(int index) => _updateBoard((board) {
    if (board.categories.length <= 1) return board;
    return board.copyWith(categories: [...board.categories]..removeAt(index));
  }, dropQuestionsOf: (board) => [...board.categories[index].cells]);

  /// Appends a row worth one more step than the current last row.
  void addRow() => _updateBoard((board) {
    final points = board.rowPoints;
    final last = points.isEmpty ? 0 : points.last;
    final step = points.length >= 2 ? last - points[points.length - 2] : 100;
    final nextPoints = last + (step > 0 ? step : 100);
    return board.copyWith(
      rowPoints: [...points, nextPoints],
      categories: [
        for (final category in board.categories)
          category.copyWith(
            cells: [
              ..._padded(category.cells, board.rowCount),
              JeopardyCell.empty,
            ],
          ),
      ],
    );
  });

  /// Sets the points of the row at [row].
  void setRowPoints(int row, int points) => _updateBoard(
    (board) => board.copyWith(
      rowPoints: [
        for (var i = 0; i < board.rowPoints.length; i++)
          if (i == row) points else board.rowPoints[i],
      ],
    ),
  );

  /// Removes the row at [row] together with its questions.
  void removeRow(int row) => _updateBoard(
    (board) {
      if (board.rowCount <= 1) return board;
      return board.copyWith(
        rowPoints: [...board.rowPoints]..removeAt(row),
        categories: [
          for (final category in board.categories)
            category.copyWith(
              cells: [
                for (var i = 0; i < category.cells.length; i++)
                  if (i != row) category.cells[i],
              ],
            ),
        ],
      );
    },
    dropQuestionsOf: (board) => [
      for (final category in board.categories) category.cellAt(row),
    ],
  );

  /// Stores [question] in the cell at [category]/[row].
  ///
  /// A new question is appended to the quiz; an existing one is replaced.
  void saveCellQuestion({
    required int category,
    required int row,
    required Question question,
  }) {
    final board = _board;
    if (board == null) return;
    final known = state.draft.questions.any((q) => q.id == question.id);
    final questions = known
        ? [
            for (final existing in state.draft.questions)
              if (existing.id == question.id) question else existing,
          ]
        : [...state.draft.questions, question];
    final updated = board.copyWith(
      categories: [
        for (var c = 0; c < board.categories.length; c++)
          if (c == category)
            board.categories[c].copyWith(
              cells: [
                for (final (index, cell) in _padded(
                  board.categories[c].cells,
                  board.rowCount,
                ).indexed)
                  if (index == row)
                    cell.copyWith(questionId: question.id)
                  else
                    cell,
              ],
            )
          else
            board.categories[c],
      ],
    );
    _replaceDraft(
      state.draft.copyWith(
        questions: questions,
        format: JeopardyFormat(updated),
      ),
    );
  }

  /// Flips the Daily Double flag of the cell at [category]/[row].
  void toggleDailyDouble(int category, int row) => _updateBoard(
    (board) => _replaceCell(
      board,
      category,
      row,
      (cell) => cell.isEmpty
          ? cell
          : cell.copyWith(isDailyDouble: !cell.isDailyDouble),
    ),
  );

  /// Empties the cell at [category]/[row] and deletes its question.
  void clearCell(int category, int row) => _updateBoard(
    (board) => _replaceCell(board, category, row, (_) => JeopardyCell.empty),
    dropQuestionsOf: (board) => [board.cellAt(category, row)],
  );

  /// Moves the question of [fromCategory]/[fromRow] to
  /// [toCategory]/[toRow] by dragging it on the board.
  ///
  /// An occupied target swaps the two questions, an empty one receives the
  /// question and leaves the source empty. The Daily Double flag travels with
  /// its question; the points always come from the row. No question is added
  /// to or removed from the quiz. Dragging an empty cell does nothing.
  void moveCell({
    required int fromCategory,
    required int fromRow,
    required int toCategory,
    required int toRow,
  }) => _updateBoard((board) {
    if (board.cellAt(fromCategory, fromRow).isEmpty) return board;
    return board.swapCells(
      (category: fromCategory, row: fromRow),
      (category: toCategory, row: toRow),
    );
  });

  JeopardyBoard? get _board => switch (state.draft.format) {
    JeopardyFormat(:final board) => board,
    StandardFormat() ||
    PokerFormat() ||
    SnowflakeFormat() ||
    KnockoutFormat() ||
    MemeFormat() => null,
  };

  JeopardyBoard? _stashedBoard;

  /// Applies [update] to the board; questions of the cells returned by
  /// [dropQuestionsOf] (evaluated on the old board) leave the quiz.
  void _updateBoard(
    JeopardyBoard Function(JeopardyBoard board) update, {
    List<JeopardyCell> Function(JeopardyBoard board)? dropQuestionsOf,
  }) {
    final board = _board;
    if (board == null) return;
    final updated = update(board);
    if (identical(updated, board)) return;
    final dropped = {
      for (final cell in dropQuestionsOf?.call(board) ?? const <JeopardyCell>[])
        ?cell.questionId,
    };
    _replaceDraft(
      state.draft.copyWith(
        questions: [
          for (final question in state.draft.questions)
            if (!dropped.contains(question.id)) question,
        ],
        format: JeopardyFormat(updated),
      ),
    );
  }

  static JeopardyBoard _replaceCell(
    JeopardyBoard board,
    int category,
    int row,
    JeopardyCell Function(JeopardyCell cell) transform,
  ) => board.copyWith(
    categories: [
      for (var c = 0; c < board.categories.length; c++)
        if (c == category)
          board.categories[c].copyWith(
            cells: [
              for (final (index, cell) in _padded(
                board.categories[c].cells,
                board.rowCount,
              ).indexed)
                if (index == row) transform(cell) else cell,
            ],
          )
        else
          board.categories[c],
    ],
  );

  static List<JeopardyCell> _emptyCells(int count) =>
      List.filled(count, JeopardyCell.empty);

  static List<JeopardyCell> _padded(List<JeopardyCell> cells, int length) => [
    ...cells,
    for (var i = cells.length; i < length; i++) JeopardyCell.empty,
  ];

  /// Validates and stores the current draft, returning the saved quiz on success.
  Future<Quiz?> save() async {
    // A collaborator's changes are saved by the owner's app (#93).
    if (link?.isRemote ?? false) return state.draft;
    emit(state.copyWith(isSaving: true, clearError: true));
    final savedQuiz = state.draft.copyWith(updatedAt: _now().toUtc());
    try {
      savedQuiz.validate();
      await _repository.save(savedQuiz);
      try {
        await history.update((h) => h.withVersion(savedQuiz, _now().toUtc()));
      } on Object {
        // The quiz is saved; only this version is missing in the history.
      }
      emit(
        QuizEditorState(
          draft: savedQuiz,
          canUndo: _undo.isNotEmpty,
          canRedo: _redo.isNotEmpty,
        ),
      );
      return savedQuiz;
    } on Object catch (error) {
      emit(state.copyWith(isSaving: false, error: _errorMessage(error)));
      return null;
    }
  }

  /// Switches a joker on or replaces the configured joker of its kind.
  void setJoker(Joker joker) {
    final jokers = [...state.draft.jokers];
    final index = jokers.indexWhere((existing) => existing.id == joker.id);
    if (index < 0) {
      jokers.add(joker);
    } else {
      jokers[index] = joker;
    }
    _replaceDraft(state.draft.copyWith(jokers: jokers));
  }

  /// Switches the joker [jokerId] off.
  void removeJoker(String jokerId) => _replaceDraft(
    state.draft.copyWith(
      jokers: [
        for (final joker in state.draft.jokers)
          if (joker.id != jokerId) joker,
      ],
    ),
  );

  // Jokers the new format cannot play are dropped, e.g. when switching from
  // poker to a standard quiz.
  void _replaceDraft(Quiz draft, {String? kind}) {
    if (draft == state.draft) return;
    final now = _now();
    // Typing in one field is one step, not one per key.
    final merges =
        kind != null &&
        kind == _lastKind &&
        _lastChangeAt != null &&
        now.difference(_lastChangeAt!) < _coalesce &&
        _undo.isNotEmpty;
    if (!merges) {
      _undo.add(state.draft);
      if (_undo.length > undoLimit) _undo.removeAt(0);
    }
    _redo.clear();
    _lastKind = kind;
    _lastChangeAt = now;
    final before = state.draft;
    _emitDraft(draft);
    link?.draftChanged(before, state.draft);
  }

  void _emitDraft(Quiz draft) => emit(
    state.copyWith(
      canUndo: _undo.isNotEmpty,
      canRedo: false,
      draft: draft.jokers.every((joker) => joker.isSupportedBy(draft.format))
          ? draft
          : draft.copyWith(
              jokers: [
                for (final joker in draft.jokers)
                  if (joker.isSupportedBy(draft.format)) joker,
              ],
            ),
      clearError: true,
    ),
  );

  static String _errorMessage(Object error) => switch (error) {
    QuizValidationException(:final messages) => messages.join('\n'),
    QuizRepositoryException(:final message) => message,
    _ => 'Could not save this quiz: $error',
  };
}
