import '../../core/data/meme_library_repository.dart';

/// Without storage the meme library lives as long as the app runs.
final MemeLibraryRepository _memory = MemeLibraryRepository.memory();

MemeLibraryRepository createMemeLibraryRepository() => _memory;
