/// Every export goes through `saveFile` (`common/save_file.dart`): a direct
/// call of the file picker looks cancelled in browsers, and nobody learns that
/// the file was downloaded.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only saveFile asks the file picker to save', () {
    final direct = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File &&
            file.path.endsWith('.dart') &&
            file.readAsStringSync().contains('FilePicker.saveFile('))
          file.uri.pathSegments.last,
    ];
    expect(direct, ['save_file.dart']);
  });
}
