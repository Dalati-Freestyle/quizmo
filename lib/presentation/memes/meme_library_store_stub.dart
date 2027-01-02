import '../../core/data/meme_cleanup_progress.dart';
import '../../core/data/meme_library_repository.dart';
import '../../core/data/meme_set_sync.dart';
import '../../core/data/quiz_repository.dart';

/// Without storage the meme library lives as long as the app runs.
final MemeLibraryRepository _memory = MemeLibraryRepository.memory();

MemeLibraryRepository createMemeLibraryRepository() => _memory;

/// Without storage the clean up lives as long as the app runs.
MemeCleanupProgress createMemeCleanupProgress() =>
    MemeCleanupProgress(_MemoryStore());

final class _MemoryStore implements QuizLibraryStore {
  String? _contents;

  @override
  Future<String?> read() async => _contents;

  @override
  Future<void> write(String contents) async => _contents = contents;
}

/// Which sets are kept in step with the server, in a small store of its own.
MemeSyncRepository createMemeSyncRepository() =>
    MemeSyncRepository(_MemoryStore());
