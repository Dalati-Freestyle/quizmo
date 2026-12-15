import '../../core/data/meme_cleanup_progress.dart';
import '../../core/data/meme_library_repository.dart';
import '../quizmaster/editor/indexed_db_quiz_library_store.dart';
import '../common/media_store_access.dart';

/// The meme library lives in its own IndexedDB database.
MemeLibraryRepository createMemeLibraryRepository() => MemeLibraryRepository(
  IndexedDbQuizLibraryStore(databaseName: 'quizmo-meme-library'),
  media: sharedMediaStore,
);

/// The running clean up (#200) has a small database of its own.
MemeCleanupProgress createMemeCleanupProgress() => MemeCleanupProgress(
  IndexedDbQuizLibraryStore(databaseName: 'quizmo-meme-cleanup'),
);
