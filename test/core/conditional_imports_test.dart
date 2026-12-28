/// Imports that compile but break something at run time.
///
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

  test('widgets come from material_ui, never from the copy in Flutter', () {
    // The old widgets do not see the theme and translations of the app.
    final wrong = [
      for (final folder in ['lib', 'test', 'tool'])
        for (final file in Directory(folder).listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            if (RegExp(
              r"^(import|export) 'package:(flutter/(material|cupertino)\.dart|flutter_localizations/)",
              multiLine: true,
            ).hasMatch(file.readAsStringSync()))
              file.path,
    ];
    expect(wrong, isEmpty);
  });

  test('core and backend know no widgets', () {
    final wrong = [
      for (final folder in ['lib/core', 'lib/backend'])
        for (final file in Directory(folder).listSync(recursive: true))
          if (file is File && file.path.endsWith('.dart'))
            if (RegExp(
              r"^(import|export) 'package:(material_ui|cupertino_ui|flutter/(material|cupertino|widgets))",
              multiLine: true,
            ).hasMatch(file.readAsStringSync()))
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

  test('the standalone server declares every package it compiles', () {
    // `server/` has a pubspec of its own and shares files of `lib/`: a new
    // import there breaks only the Docker build, long after the tests.
    final declared = RegExp(r'^  (\w+):', multiLine: true)
        .allMatches(
          File('server/pubspec.yaml')
              .readAsStringSync()
              .split(RegExp(r'^dependencies:', multiLine: true))
              .last,
        )
        .map((match) => match[1]!)
        .toSet();
    final seen = <String>{};
    final missing = <String>{};
    void follow(Uri file) {
      if (!seen.add('$file')) return;
      final source = File.fromUri(file).readAsStringSync();
      final directives = RegExp(
        r'^(?:import|export|part) [^;]*;',
        multiLine: true,
      ).allMatches(source);
      for (final directive in directives) {
        for (final match in RegExp(r"'([^']+)'").allMatches(directive[0]!)) {
          final target = match[1]!;
          if (target.startsWith('dart:')) continue;
          if (target.startsWith('package:')) {
            final package = target.substring(8).split('/').first;
            if (!declared.contains(package)) missing.add('$package in $file');
          } else if (!target.endsWith('_web.dart')) {
            // Browser variants of conditional imports are never compiled.
            follow(file.resolve(target));
          }
        }
      }
    }

    follow(Directory.current.uri.resolve('server/bin/server.dart'));
    expect(seen.length, greaterThan(20));
    expect(missing, isEmpty);
  });
}
