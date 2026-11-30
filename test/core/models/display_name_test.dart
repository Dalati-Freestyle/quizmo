import 'package:quizmo/core/models/display_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('removes controls, direction marks and invisible characters', () {
    expect(cleanDisplayName('  Die‮ Füchse​ '), 'Die Füchse');
    expect(cleanDisplayName('A\tB\n\nC'), 'A B C');
    expect(cleanDisplayName('Team 　 Rot'), 'Team Rot');
    expect(cleanDisplayName('ㅤ​⁦'), '');
    expect(cleanDisplayName('soft­hyphen'), 'softhyphen');
  });

  test('keeps emoji sequences and accents, trims stacked marks', () {
    expect(cleanDisplayName('👩‍👩‍👧 Familie'), '👩‍👩‍👧 Familie');
    expect(cleanDisplayName('Café Ünal'), 'Café Ünal');
    final zalgo = 'Z${'́̀̂̃̄' * 4}';
    expect(cleanDisplayName(zalgo).runes.length, 3);
  });

  test('counts what people see, not UTF-16 units', () {
    expect(displayNameProblem('🎉' * 40), isNull);
    expect(displayNameProblem('🎉' * 41), DisplayNameProblem.tooLong);
    expect(displayNameProblem('x' * 41), DisplayNameProblem.tooLong);
    expect(displayNameProblem(''), DisplayNameProblem.empty);
    expect(displayNameProblem('   '), DisplayNameProblem.empty);
  });

  test('rejects extremely wide characters', () {
    expect(displayNameProblem('﷽'), DisplayNameProblem.tooWide);
    expect(
      displayNameProblem('\u{12031}\u{12031}'),
      DisplayNameProblem.tooWide,
    );
    expect(displayNameProblem('Die Wilden 13'), isNull);
    expect(displayNameProblem('東京チーム'), isNull);
    expect(displayNameProblem('فريق'), isNull);
  });
}
