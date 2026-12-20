/// Launch URL detection of the TV screen.
library;

import 'package:material_ui/material_ui.dart' show Brightness;
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/presentation/spectator/tv_launch.dart';

void main() {
  group('isTvLaunchUri', () {
    test('accepts the path, hash route and query spellings', () {
      for (final url in [
        'http://192.168.1.42:8080/tv',
        'http://192.168.1.42:8080/tv/',
        'http://192.168.1.42:8080/#/tv',
        'http://192.168.1.42:8080/?view=tv',
        'http://192.168.1.42:8080/tv?theme=light',
      ]) {
        expect(isTvLaunchUri(Uri.parse(url)), isTrue, reason: url);
      }
    });

    test('keeps the normal player and host entry points untouched', () {
      for (final url in [
        'http://192.168.1.42:8080/',
        'http://192.168.1.42:8080/join',
        'http://192.168.1.42:8080/#/',
        'http://192.168.1.42:8080/?host=tv',
        'http://192.168.1.42:8080/tvs',
      ]) {
        expect(isTvLaunchUri(Uri.parse(url)), isFalse, reason: url);
      }
    });
  });

  test('tvBrightnessFor honours ?theme and else leaves it to the host', () {
    expect(tvBrightnessFor(Uri.parse('http://h/tv')), isNull);
    expect(
      tvBrightnessFor(Uri.parse('http://h/tv?theme=dark')),
      Brightness.dark,
    );
    expect(
      tvBrightnessFor(Uri.parse('http://h/tv?theme=light')),
      Brightness.light,
    );
  });
}
