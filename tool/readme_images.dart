/// Renders the pictures of the README (`docs/images/`) from the real app
/// (#237):
///
/// ```text
/// dart run tool/readme_images.dart
/// ```
///
/// Look at every picture before you commit it. The scenes are in
/// `test/support/readme_images.dart`.
library;

import 'dart:io';

Future<void> main() async {
  final process = await Process.start(
    'flutter',
    ['test', '--update-goldens', 'test/support/readme_images.dart'],
    // On Windows `flutter` is a batch file.
    runInShell: true,
    mode: ProcessStartMode.inheritStdio,
  );
  exitCode = await process.exitCode;
}
