/// Time and peak memory of decoding a meme archive the way the app imports it
/// (`decodeMemeArchive` in a background isolate, like `importMemeFiles`).
/// The apps read the file entry by entry inside the isolate; `--bytes` reads it first and
/// hands the bytes over, as browsers (and builds before 1.8.1+143) do:
///
/// ```text
/// dart run tool/bench/meme_import_bench.dart <archive.quizmo-memes.zip> [--bytes]
/// ```
library;

import 'dart:io';
import 'dart:isolate';

import 'package:quizmo/core/data/meme_archive_file.dart';
import 'package:quizmo/core/data/meme_archive.dart';

Future<void> main(List<String> args) async {
  final path = args.first;
  final watch = Stopwatch()..start();
  final bytes = args.contains('--bytes') ? File(path).readAsBytesSync() : null;
  final archive = await Isolate.run(
    () => bytes != null
        ? decodeMemeArchive(bytes, fallbackName: 'x')
        : decodeMemeArchiveFile(path, fallbackName: 'x'),
  );
  final images = archive.sets.fold<int>(0, (n, s) => n + s.images.length);
  stdout.writeln(
    '${(File(path).lengthSync() / 1e6).round()} MB, $images pictures'
    '${bytes == null ? ', read in the isolate' : ', bytes handed over'}: '
    '${watch.elapsedMilliseconds} ms, peak RSS '
    '${(ProcessInfo.maxRss / 1e6).round()} MB',
  );
}
