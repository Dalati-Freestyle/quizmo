/// How the benchmark builds the repositories: the one place to change when
/// the storage changes (#125). With `QUIZMO_BENCH_LEGACY=1` it measures the
/// old single-document storage (media as Base64 inside), otherwise the
/// index documents with the shared media store.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:quizmo/core/data/media_store.dart';
import 'package:quizmo/core/data/media_store_io.dart';
import 'package:quizmo/core/data/meme_library_repository.dart';
import 'package:quizmo/core/data/quiz_library_store_io.dart';
import 'package:quizmo/core/data/quiz_repository.dart';
import 'package:quizmo/core/models/models.dart';

final bool legacy = Platform.environment['QUIZMO_BENCH_LEGACY'] == '1';

MediaStore? _mediaFor(Directory directory) => legacy
    ? null
    : FileMediaStore(() async => Directory(p.join(directory.path, 'media')));

final _media = <String, MediaStore?>{};

MediaStore? _shared(Directory directory) =>
    _media.putIfAbsent(directory.path, () => _mediaFor(directory));

MemeLibraryRepository memeRepositoryFor(Directory directory) =>
    MemeLibraryRepository(
      FileQuizLibraryStore(
        () async => Directory(p.join(directory.path, 'meme-library')),
      ),
      media: _shared(directory),
    );

QuizRepository quizRepositoryFor(Directory directory) =>
    PersistentQuizRepository(
      store: FileQuizLibraryStore(
        () async => Directory(p.join(directory.path, 'quiz-library')),
      ),
      media: _shared(directory),
    );

Future<void> repositoryAdd(QuizRepository repository, Quiz quiz) =>
    repository.save(quiz);

/// A repository for a fresh "app start": nothing cached from the save.
MemeLibraryRepository freshMemeRepositoryFor(Directory directory) =>
    MemeLibraryRepository(
      FileQuizLibraryStore(
        () async => Directory(p.join(directory.path, 'meme-library')),
      ),
      media: _mediaFor(directory),
    );

QuizRepository freshQuizRepositoryFor(Directory directory) =>
    PersistentQuizRepository(
      store: FileQuizLibraryStore(
        () async => Directory(p.join(directory.path, 'quiz-library')),
      ),
      media: _mediaFor(directory),
    );
