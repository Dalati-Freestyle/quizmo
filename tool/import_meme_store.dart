/// Encrypts a meme archive into the folder a server hands out fixed meme sets
/// from (#228), offline on the operator's own machine.
///
/// The input is a `*.quizmo-memes.zip` exported by the app, a ZIP of plain
/// folders or an already extracted folder with the same layout. The archive
/// may be much larger than the memory: it is read entry by entry
/// (`lib/core/data/meme_store_writer_io.dart`).
///
/// ```console
/// $ dart run tool/import_meme_store.dart party.quizmo-memes.zip out/memes --key memes.quizmo-key
/// ```
///
/// The first import creates the key file and its QR code as a picture. Only
/// `out/memes` goes to the server; the key goes to the apps that host, and
/// nowhere else. Whoever loses it has to import the originals again with a new
/// one.
///
/// Running it again continues an interrupted import and merges into the
/// sets that are there: a set with a known id is replaced, others stay.
library;

import 'dart:io';

import 'package:quizmo/core/crypto/library_key.dart';
import 'package:quizmo/core/data/meme_store_writer.dart';
import 'package:quizmo/core/data/meme_store_writer_io.dart';

const _usage = '''
Usage: dart run tool/import_meme_store.dart <archive.zip|folder> <outDir> --key <file> [options]

  --key <file>    key of the sets, created by the first import; it must never
                  get onto the server
  --new-key       create another key although outDir has blocks already
  --replace-all   keep only the sets of this import, not those of earlier ones
  --prune         delete blocks the sets of this key do not need
  --dry-run       read and check everything, write nothing''';

Future<int> main(List<String> args) async {
  final paths = <String>[];
  final flags = <String>{};
  String? keyPath;
  for (var i = 0; i < args.length; i++) {
    if (args[i] == '--key' && i + 1 < args.length) {
      keyPath = args[++i];
    } else if (args[i].startsWith('--')) {
      flags.add(args[i]);
    } else {
      paths.add(args[i]);
    }
  }
  if (flags.contains('--help')) {
    stdout.writeln(_usage);
    return 0;
  }
  final dryRun = flags.contains('--dry-run');
  if (paths.length != 2 ||
      flags.difference({
        '--dry-run',
        '--new-key',
        '--replace-all',
        '--prune',
      }).isNotEmpty ||
      keyPath == null) {
    stderr.writeln(_usage);
    return exitCode = 64;
  }
  final watch = Stopwatch()..start();
  final MemeStoreImportSummary summary;
  var created = false;
  try {
    final LibraryKey key;
    if (dryRun && !File(keyPath).existsSync()) {
      key = LibraryKey.random();
    } else {
      (:key, :created) = openLibraryKey(
        keyPath,
        paths[1],
        newKey: flags.contains('--new-key'),
      );
    }
    summary = await importMemeStore(
      paths[0],
      paths[1],
      key: key,
      dryRun: dryRun,
      replaceAll: flags.contains('--replace-all'),
      prune: flags.contains('--prune'),
      log: stdout.writeln,
    );
  } on MemeStoreException catch (error) {
    stderr.writeln('Import failed: ${error.message}');
    stderr.writeln('The sets in the output directory were not changed.');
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
  if (summary.unused > 0) {
    stdout.writeln(
      summary.pruned
          ? '  deleted, no longer needed:   ${summary.unused}'
          : '  blocks no set needs:         ${summary.unused} '
                '(delete them with --prune)',
    );
  }
  if (summary.large.isNotEmpty) {
    stdout.writeln(
      '  above 20 MiB (imported; the model has no size limit): '
      '${summary.large.length}',
    );
    for (final file in summary.large) {
      stdout.writeln('    $file');
    }
  }
  if (created) {
    stdout
      ..writeln()
      ..writeln('New key: $keyPath')
      ..writeln('QR code: $keyPath.png')
      ..writeln(
        'Keep a copy in a safe place and choose it on your own device '
        '(Settings > Fixed meme sets on the server). Unlock other devices from '
        'there one by one, never pass the file on or copy it to the server.',
      );
  }
  return 0;
}
