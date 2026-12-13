import '../../core/data/media_store.dart';

/// Without storage the media live in memory.
MediaStore createMediaStore() => MemoryMediaStore();
