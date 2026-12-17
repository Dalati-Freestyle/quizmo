// Large exports go through a temporary file in the apps (#210).
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/presentation/common/save_file_path.dart';

void main() {
  test('apps write exports to a file of their own and remove it', () async {
    expect(savesFromFiles, isTrue);
    final path = await newExportFilePath('memes.quizmo-memes.zip');
    expect(path, endsWith('memes.quizmo-memes.zip'));
    await File(path).writeAsBytes([1, 2, 3]);
    await deleteExportFile(path);
    expect(File(path).existsSync(), isFalse);
    expect(File(path).parent.existsSync(), isFalse);
  });

  test('the meme export never encodes the archive in memory in the apps', () {
    final source = File(
      'lib/presentation/memes/meme_library_ui.dart',
    ).readAsStringSync();
    final export = source.substring(
      source.indexOf('Future<void> exportMemeSets('),
      source.indexOf('// Top level jobs for the background'),
    );
    // The in-memory archive is only the browsers' branch.
    expect(export, contains('if (savesFromFiles)'));
    expect(
      export.indexOf('encodeMemeArchive('),
      greaterThan(export.indexOf('} else {')),
    );
  });
}
