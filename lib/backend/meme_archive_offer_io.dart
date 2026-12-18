/// The host's archive of the party's meme sets for players in the LAN (#209),
/// written picture after picture into a temporary file in the background (the
/// archive is never in memory as a whole) and kept until the sets change or
/// the server stops.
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

  String? _key;
  Future<MemeArchiveFile?>? _archive;
  final _folders = <Directory>[];

  @override
  Future<MemeArchiveFile?> archive() {
    final meme = game().meme;
    final sets = meme?.localSets ?? const <MemeSetRef>[];
    if (sets.isEmpty) return Future.value();
    final key = [for (final ref in sets) '${ref.id}@${ref.versionId}']
        .join(',');
    if (key != _key || _archive == null) {
      _key = key;
      _archive = _write(sets).then<MemeArchiveFile?>(
        (archive) => archive,
        onError: (Object error) {
          // The next request tries again.
          if (_key == key) _archive = null;
          throw error;
        },
      );
    }
    return _archive!;
  }

  Future<MemeArchiveFile?> _write(List<MemeSetRef> refs) async {
    final library = await this.library();
    // Only sets in the party's version: an older or newer set would not let
    // the player in after the import either.
    final sets = [
      for (final ref in refs)
        if (library.sets[ref.id] case final set?
            when set.versionId == ref.versionId)
          set,
    ];
    if (sets.isEmpty) return null;
    final folder = await Directory.systemTemp.createTemp('quizmo-meme-offer-');
    _folders.add(folder);
    final path = p.join(folder.path, 'memes.quizmo-memes.zip');
    final hash = await computeInBackground(_writeArchive, (
      path: path,
      library: MemeLibrary(
        images: {
          for (final set in sets)
            for (final image in library.imagesOf(set)) image.id: image,
        },
      ),
      sets: sets,
    ));
    final file = File(path);
    return MemeArchiveFile(
      name: sets.map((set) => set.name).join(', '),
      bytes: await file.length(),
      sha256: hash,
      read: (start, end) => file.openRead(start, end),
    );
  }

  /// Removes every written archive.
  Future<void> dispose() async {
    _archive = null;
    _key = null;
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
