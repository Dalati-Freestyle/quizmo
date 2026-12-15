import '../../core/data/meme_library_repository.dart';
import '../quizmaster/editor/indexed_db_quiz_library_store.dart';
import '../common/media_store_access.dart';

/// The meme library lives in its own IndexedDB database.
MemeLibraryRepository createMemeLibraryRepository() => MemeLibraryRepository(
  IndexedDbQuizLibraryStore(databaseName: 'quizmo-meme-library'),
  media: sharedMediaStore,
);
