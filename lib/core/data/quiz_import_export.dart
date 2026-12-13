/// JSON import and export for standalone quiz files.
library;

import 'dart:convert';
import 'dart:typed_data';

import '../models/models.dart';
import 'background.dart';
import 'import_progress.dart';
import 'quiz_repository.dart';

/// Describes a quiz file that cannot be imported safely.
class QuizImportException implements Exception {
  /// Creates an exception with an actionable [message].
  const QuizImportException(this.message);

  /// Human-readable explanation rendered in the editor.
  final String message;

  @override
  String toString() => 'QuizImportException: $message';
}

/// An import that can be retried after updating Quizmo.
final class QuizImportUpdateRequiredException extends QuizImportException {
  /// Creates an update request with the required file schema version.
  const QuizImportUpdateRequiredException({
    required this.requiredSchemaVersion,
    required String message,
  }) : super(message);

  /// Schema version the installed app cannot yet import.
  final int requiredSchemaVersion;
}

/// Encodes [quiz] as one human-readable `*.quizmo.json` document.
///
/// Includes the schema version, solutions, and uploaded media as Base64.
String exportQuizJson(Quiz quiz) {
  quiz.validate();
  return const JsonEncoder.withIndent('  ').convert(quiz.toJson());
}

/// Decodes a picked file before parsing its versioned quiz document.
String decodeQuizFile(Uint8List bytes) {
  try {
    return utf8.decode(bytes);
  } on FormatException {
    throw const QuizImportException(
      'The selected file is not valid UTF-8 text.',
    );
  }
}

/// Parses and validates one standalone quiz document.
Quiz parseQuizImport(String contents) {
  final Object? decoded;
  try {
    decoded = jsonDecode(contents);
  } on FormatException catch (error) {
    throw QuizImportException(
      'The selected file is not valid JSON: ${error.message}',
    );
  }
  try {
    if (decoded is! Map) {
      throw const QuizImportException(
        'The selected file must contain one quiz JSON object.',
      );
    }
    return Quiz.fromJson(Map<String, Object?>.from(decoded));
  } on QuizImportException {
    rethrow;
  } on FormatException catch (error) {
    throw QuizImportException(
      'The quiz file contains invalid encoded media: ${error.message}',
    );
  } on QuizSchemaUpdateRequiredException catch (error) {
    throw QuizImportUpdateRequiredException(
      requiredSchemaVersion: error.requiredVersion,
      message: error.message,
    );
  } on JsonContractException catch (error) {
    throw QuizImportException('The quiz file is invalid: ${error.message}');
  } on QuizValidationException catch (error) {
    throw QuizImportException(
      'The quiz file is invalid: ${error.messages.join(' ')}',
    );
  }
}

/// Validates [contents], resolves any ID collision, then persists the quiz.
Future<Quiz> importQuiz({
  required String contents,
  required QuizRepository repository,
  required String Function() createId,
  DateTime Function()? now,
}) async {
  Progress.report(const ProgressStep('Quiz wird geprüft'));
  // Decoding and checking every medium is slow: away from the UI.
  final parsed = await runInBackground(() => parseQuizImport(contents));
  Progress.report(const ProgressStep('Bibliothek wird gelesen'));
  final existingIds = repository is PersistentQuizRepository
      ? await repository.quizIds()
      : (await repository.loadAll()).map((quiz) => quiz.id).toSet();
  var imported = parsed;
  if (existingIds.contains(parsed.id)) {
    var id = createId();
    while (existingIds.contains(id)) {
      id = createId();
    }
    imported = parsed.copyWith(
      id: id,
      updatedAt: (now ?? DateTime.now)().toUtc(),
    );
  }
  await repository.save(imported);
  return imported;
}
