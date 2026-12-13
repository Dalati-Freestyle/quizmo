/// Quiz design (#97, schema 26): logo, colours and font of TV and players.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/engine/media_preload_registry.dart';
import 'package:quizmo/core/models/models.dart';

MediaAsset _logo() => MediaAsset.upload(
  Uint8List.fromList(
    utf8.encode(
      '<svg xmlns="http://www.w3.org/2000/svg" width="20" height="10">'
      '<rect width="20" height="10" fill="#f00"/></svg>',
    ),
  ),
  'svg',
);

Quiz _quiz(QuizDesign design) {
  final contents = File('test/fixtures/quiz_v25_with_media.quizmo.json')
      .readAsStringSync();
  return parseQuizImport(contents).copyWith(design: design);
}

void main() {
  test('contrast ratios follow WCAG', () {
    // Black or white text keeps 4.5:1 even on mid grey.
    expect(
      contrastRatio(0x777777, prefersLightText(0x777777) ? 0xFFFFFF : 0),
      greaterThanOrEqualTo(4.5),
    );
    expect(contrastRatio(0xFFFFFF, 0x000000), closeTo(21, 0.01));
    expect(contrastRatio(0x777777, 0x777777), 1);
    expect(prefersLightText(0x101010), isTrue);
    expect(prefersLightText(0xF5F5F5), isFalse);
  });

  test('hex colours round-trip and reject garbage', () {
    expect(colorFromHex('#1a2B3c'), 0x1A2B3C);
    expect(colorFromHex('1A2B3C'), 0x1A2B3C);
    expect(colorFromHex('#12345'), isNull);
    expect(colorToHex(0x0A0B0C), '#0A0B0C');
  });

  test('an empty design is the default and is not written', () {
    final quiz = _quiz(QuizDesign.none);
    expect(quiz.design.isDefault, isTrue);
    expect(quiz.toJson().containsKey('design'), isFalse);
  });

  test('a design round-trips through the current schema', () {
    final design = QuizDesign(
      logo: _logo(),
      accentColor: 0xFFB300,
      backgroundColor: 0x102030,
      font: QuizFont.serif,
    );
    final quiz = _quiz(design);
    final exported = exportQuizJson(quiz);
    expect(jsonDecode(exported)['schemaVersion'], Quiz.currentSchemaVersion);
    expect(jsonDecode(exported)['design']['accentColor'], '#FFB300');
    final restored = parseQuizImport(exported);
    expect(restored.design, design);
    expect(restored, quiz);
  });

  test('schema 25 files import without a design', () {
    final quiz = _quiz(QuizDesign.none);
    expect(quiz.schemaVersion, Quiz.currentSchemaVersion);
    expect(quiz.design, QuizDesign.none);
  });

  test('a design in a schema 25 file is refused', () {
    final json = _quiz(const QuizDesign(accentColor: 0x00FF00)).toJson()
      ..['schemaVersion'] = 25;
    expect(() => parseQuizImport(jsonEncode(json)), throwsA(anything));
  });

  test('invalid colours, fonts and logos are rejected', () {
    expect(
      () => QuizDesign.fromJson({'accentColor': 'red'}),
      throwsA(isA<JsonContractException>()),
    );
    expect(
      () => QuizDesign.fromJson({'font': 'comicSans'}),
      throwsA(isA<JsonContractException>()),
    );
    final audio = MediaAsset.upload(
      Uint8List.fromList([...utf8.encode('ID3'), 0, 0, 0]),
      'mp3',
    );
    expect(QuizDesign(logo: audio).validationErrors, isNotEmpty);
    final withoutBytes = _quiz(
      QuizDesign(
        logo: MediaAsset(id: _logo().id, mimeType: 'image/svg+xml'),
      ),
    );
    expect(withoutBytes.validationErrors(), contains(contains('Logo')));
  });

  test('warnings name poor contrast but keep the design valid', () {
    const unreadable = QuizDesign(
      backgroundColor: 0x777777,
      accentColor: 0x787878,
    );
    expect(unreadable.validationErrors, isEmpty);
    expect(unreadable.warnings.whereType<LowAccentContrast>(), isNotEmpty);
    expect(unreadable.warnings.whereType<LowTeamContrast>(), isNotEmpty);
    const fine = QuizDesign(backgroundColor: 0x101418, accentColor: 0xFFC107);
    expect(fine.warnings.whereType<LowAccentContrast>(), isEmpty);
    expect(QuizDesign.none.warnings, isEmpty);
  });

  test('guests get the design with the logo as a reference only', () {
    final logo = _logo();
    final game = GameState(
      design: QuizDesign(logo: logo, accentColor: 0x00AA88),
    );
    final guest = GameState.fromJson(game.redactedForPlayers().toJson());
    expect(guest.design.accentColor, 0x00AA88);
    expect(guest.design.logo!.id, logo.id);
    expect(guest.design.logo!.data, isNull);
    expect(guest.design.logo!.aspectRatio, closeTo(2, 0.01));
    expect(
      visibleGuestMedia(game).map((media) => media.asset?.id),
      contains(logo.id),
    );
  });
}
