import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/data/meme_library_repository.dart';
import '../../core/data/quiz_library_store_io.dart';
import '../common/media_store_access.dart';

/// The meme library lives in its own file next to the quiz library.
MemeLibraryRepository createMemeLibraryRepository() => MemeLibraryRepository(
  FileQuizLibraryStore(
    () async => Directory(
      p.join((await getApplicationSupportDirectory()).path, 'meme-library'),
    ),
  ),
  media: sharedMediaStore,
);
