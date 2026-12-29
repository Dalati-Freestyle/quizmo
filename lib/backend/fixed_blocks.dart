/// The fixed meme sets of this server (#228): a folder of encrypted blocks,
/// written by `tool/import_meme_store.dart` on the operator's machine. The
/// server neither has the key nor learns which sets there are.
library;

import 'dart:io';

import 'package:shelf/shelf.dart';

import '../core/crypto/media_vault.dart' show isBlockId;
import 'block_files.dart';

/// Hands out the blocks of one folder.
final class FixedBlocks {
  /// Serves [directory]; `null` or a missing folder is an empty store.
  const FixedBlocks(this.directory);

  /// The folder, read only.
  final Directory? directory;

  /// Whether the folder still holds the readable sets of an older version.
  bool get hasReadableSets {
    final directory = this.directory;
    return directory != null &&
        File('${directory.path}/catalog.json').existsSync();
  }

  /// Answers a request for the block [id], or `null` when it is not here.
  Future<Response?> handle(Request request, String id) async {
    final directory = this.directory;
    // The pattern of an id leaves no way out of the folder.
    if (directory == null || !isBlockId(id)) return null;
    final file = File('${directory.path}/$id');
    return await file.exists() ? sendBlock(request, file) : null;
  }
}
