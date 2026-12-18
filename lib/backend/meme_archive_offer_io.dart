/// The host's archives of the party's meme sets for players in the LAN (#209):
/// one per set (a browser holds a download in memory, and all sets together
/// may be several gigabytes), written picture after picture into a temporary
/// file in the background and kept until the server stops.
library;

import 'dart:async';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../core/data/background.dart';
import '../core/data/meme_archive_file.dart';
import '../core/models/models.dart';
import 'handlers/meme_archive_handler.dart';

/// Loads the host's meme library.
typedef MemeLibraryLoader = Future<MemeLibrary> Function();

/// Offers the sets of the Meme-Party that [game] reports.
final class FileMemeArchiveOffer implements MemeArchiveOffer {
  /// Creates the offer; [game] is asked on every request, so the next quiz of
  /// a lobby offers its own sets.
  FileMemeArchiveOffer({required this.game, required this.library});

  /// The game on stage.
  final GameState Function() game;

  /// The host's library, read when an archive is written.
  final MemeLibraryLoader library;

  /// The archive of every set in the version it was written for.
  final _archives = <String, Future<MemeArchiveFile?>>{};

  /// One archive is written at a time, however many players ask.
  Future<void> _queue = Future.value();
  final _folders = <Directory>[];

  @override
  bool offers(String setId) =>
      game().meme?.localSets.any((ref) => ref.id == setId) ?? false;

  @override
  Future<MemeArchiveFile?> archive(String setId) {
    final ref = game().meme?.localSets
        .where((ref) => ref.id == setId)
        .firstOrNull;
    if (ref == null) return Future.value();
    final key = '${ref.id}@${ref.versionId}';
    return _archives[key] ??= () {
      final written = _queue.then((_) => _write(ref));
      _queue = written.then<void>((_) {}, onError: (_) {});
      return written.then<MemeArchiveFile?>(
        (archive) => archive,
        onError: (Object error) {
          // The next request tries again.
          _archives.remove(key);
          throw error;
        },
      );
    }();
  }

  Future<MemeArchiveFile?> _write(MemeSetRef ref) async {
    final library = await this.library();
    // Only the set in the party's version: an older or newer set would not
    // let the player in after the import either.
    final set = library.sets[ref.id];
    if (set == null || set.versionId != ref.versionId) return null;
    final folder = await Directory.systemTemp.createTemp('quizmo-meme-offer-');
    _folders.add(folder);
    final path = p.join(folder.path, 'memes.quizmo-memes.zip');
    final hash = await computeInBackground(_writeArchive, (
      path: path,
      library: MemeLibrary(
        images: {for (final image in library.imagesOf(set)) image.id: image},
      ),
      sets: [set],
    ));
    final file = File(path);
    return MemeArchiveFile(
      name: set.name,
      bytes: await file.length(),
      sha256: hash,
      read: (start, end) => file.openRead(start, end),
    );
  }

  /// Removes every written archive.
  Future<void> dispose() async {
    _archives.clear();
    for (final folder in _folders) {
      try {
        await folder.delete(recursive: true);
      } on FileSystemException {
        // A leftover in the temporary folder is cleaned up by the system.
      }
    }
    _folders.clear();
  }
}

// Top level: takes nothing along but its arguments (#159). Writes the archive
// and returns its SHA-256, read back from the disk piece by piece.
String _writeArchive(
  ({String path, MemeLibrary library, List<MemeSet> sets}) job,
) {
  encodeMemeArchiveFile(job.path, job.library, job.sets);
  final digest = _Digest();
  final hasher = sha256.startChunkedConversion(digest);
  final file = File(job.path).openSync();
  try {
    while (true) {
      final piece = file.readSync(1 << 20);
      if (piece.isEmpty) break;
      hasher.add(piece);
    }
  } finally {
    file.closeSync();
  }
  hasher.close();
  return digest.value.toString();
}

final class _Digest implements Sink<Digest> {
  late Digest value;

  @override
  void add(Digest data) => value = data;

  @override
  void close() {}
}
