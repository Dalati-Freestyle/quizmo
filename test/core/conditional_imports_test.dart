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
}
