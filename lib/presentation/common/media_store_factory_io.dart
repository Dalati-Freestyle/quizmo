import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../core/data/media_store.dart';
import '../../core/data/media_store_io.dart';

/// The apps keep the media in `media/` next to the libraries.
MediaStore createMediaStore() => FileMediaStore(
  () async => Directory(
    p.join((await getApplicationSupportDirectory()).path, 'media'),
  ),
);
