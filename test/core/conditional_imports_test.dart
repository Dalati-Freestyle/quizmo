/// Release bundles for browsers are WebAssembly, where `dart.library.html` is
/// false: a condition on it silently picks the stub that can do nothing.
library;

import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('browser code is chosen by js_interop, never by html', () {
    final wrong = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if (RegExp(r'dart\.library\.(html|js)\)')
              .hasMatch(file.readAsStringSync()))
            file.path,
    ];
    expect(wrong, isEmpty);
  });

  test('nothing tells undefined from null: WebAssembly throws there', () {
    // `isUndefined` in the recovery store made every saved game unreadable
    // in Chrome and Edge and barred the whole app behind the recovery page.
    final wrong = [
      for (final file in Directory('lib').listSync(recursive: true))
        if (file is File && file.path.endsWith('.dart'))
          if (RegExp(r'\.(isUndefined|isNull)\b')
              .hasMatch(file.readAsStringSync()))
            file.path,
    ];
    expect(wrong, isEmpty);
  });
}
