/// Turns a meme archive into the directory the server hands out meme sets
/// from (server-hosted meme sets), once and offline.
///
/// The input is a `*.quizmo-memes.zip` exported by the app, a ZIP of plain
/// folders or an already extracted folder with the same layout. The archive
/// may be much larger than the memory: it is read entry by entry and every
/// picture is streamed to its file (`lib/core/data/meme_store_writer_io.dart`).
///
/// ```console
/// $ dart run tool/import_meme_store.dart public-memes.quizmo-memes.zip out/memes
/// $ dart run tool/import_meme_store.dart extracted-folder out/memes
/// $ dart run tool/import_meme_store.dart archive.zip out/memes --dry-run
/// ```
///
/// Running it again continues an interrupted import (pictures the output
/// has already are skipped) and merges into an existing `catalog.json`: a
/// set with a known id is replaced, other sets stay.
library;

import 'dart:io';

import 'package:quizmo/core/data/meme_store_writer.dart';
import 'package:quizmo/core/data/meme_store_writer_io.dart';

const _usage = '''
Usage: dart run tool/import_meme_store.dart <archive.zip|folder> <outDir> [--dry-run]

  --dry-run   read and check everything, write nothing''';

int main(List<String> args) {
  final flags = args.where((arg) => arg.startsWith('--')).toSet();
  final paths = args.where((arg) => !arg.startsWith('--')).toList();
  if (flags.contains('--help')) {
    stdout.writeln(_usage);
    return 0;
  }
  if (paths.length != 2 || flags.difference({'--dry-run'}).isNotEmpty) {
    stderr.writeln(_usage);
    return exitCode = 64;
  }
  final watch = Stopwatch()..start();
  final MemeStoreImportSummary summary;
  try {
    summary = importMemeStore(
      paths[0],
      paths[1],
      dryRun: flags.contains('--dry-run'),
      log: stdout.writeln,
    );
  } on MemeStoreException catch (error) {
    stderr.writeln('Import failed: ${error.message}');
    stderr.writeln('catalog.json was not changed.');
    return exitCode = 1;
  }
  final would = summary.dryRun ? ' (dry run, nothing written)' : '';
  stdout
    ..writeln()
    ..writeln(
      'Imported ${summary.fromManifest ? 'meme archive' : 'plain folders'} '
      'in ${watch.elapsed.inSeconds} s$would',
    )
    ..writeln('  sets:                        ${summary.sets.length}');
  for (final set in summary.sets) {
    stdout.writeln('    ${set.name}: ${set.count} (${set.id})');
  }
  stdout
    ..writeln('  pictures:                    ${summary.pictures}')
    ..writeln('  different files:             ${summary.assets}')
    ..writeln('  files written:               ${summary.filesWritten}')
    ..writeln(
      '  bytes written:               ${summary.bytesWritten} '
      '(${(summary.bytesWritten / (1024 * 1024)).toStringAsFixed(1)} MiB)',
    )
    ..writeln('  skipped duplicates:          ${summary.duplicates}')
    ..writeln('  skipped, already in outDir:  ${summary.alreadyStored}')
    ..writeln('  pictures without text boxes: ${summary.untagged}')
    ..writeln('  files not imported:          ${summary.skipped.length}');
  for (final file in summary.skipped) {
    stdout.writeln('    $file');
  }
  stdout.writeln(
    '  peak memory of this run:     '
    '${(ProcessInfo.maxRss / (1024 * 1024)).toStringAsFixed(0)} MiB',
  );
  if (summary.large.isNotEmpty) {
    stdout.writeln(
      '  above 20 MiB (imported; the model has no size limit): '
      '${summary.large.length}',
    );
    for (final file in summary.large) {
      stdout.writeln('    $file');
    }
  }
  return 0;
}
