import 'package:quizmo/core/models/display_name.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('removes controls, direction marks and invisible characters', () {
    expect(cleanDisplayName('  Die\u202E Füchse\u200B '), 'Die Füchse');
    expect(cleanDisplayName('A\tB\n\nC'), 'A B C');
    expect(cleanDisplayName('Team\u00A0\u3000 Rot'), 'Team Rot');
    expect(cleanDisplayName('\u3164\u200B\u2066'), '');
    expect(cleanDisplayName('soft\u00ADhyphen'), 'softhyphen');
  });

  test('keeps emoji sequences and accents, trims stacked marks', () {
    expect(
      cleanDisplayName('👩\u200D👩\u200D👧 Familie'),
      '👩\u200D👩\u200D👧 Familie',
    );
    expect(cleanDisplayName('Café Ünal'), 'Café Ünal');
    final zalgo = 'Z${'\u0301\u0300\u0302\u0303\u0304' * 4}';
    expect(cleanDisplayName(zalgo).runes.length, 3);
  });

  test('a Chris plays as Christoph (#129)', () {
    for (final typed in ['Chris', 'chris', 'CHRIS', '  Chris\u200B ']) {
      expect(cleanPlayerName(typed), 'Christoph', reason: typed);
    }
    for (final other in ['Christoph', 'Christina', 'Chris M.', 'AntiChris']) {
      expect(cleanPlayerName(other), other);
    }
    expect(cleanPlayerName(' Die\u202E Anna '), 'Die Anna');
    // Teams keep the name they were given.
    expect(cleanDisplayName('Chris'), 'Chris');
  });

  test('counts what people see, not UTF-16 units', () {
    expect(displayNameProblem('🎉' * 40), isNull);
    expect(displayNameProblem('🎉' * 41), DisplayNameProblem.tooLong);
    expect(displayNameProblem('x' * 41), DisplayNameProblem.tooLong);
    expect(displayNameProblem(''), DisplayNameProblem.empty);
    expect(displayNameProblem('   '), DisplayNameProblem.empty);
  });

  test('rejects extremely wide characters', () {
    expect(displayNameProblem('\uFDFD'), DisplayNameProblem.tooWide);
    expect(
      displayNameProblem('\u{12031}\u{12031}'),
      DisplayNameProblem.tooWide,
    );
    expect(displayNameProblem('Die Wilden 13'), isNull);
    expect(displayNameProblem('東京チーム'), isNull);
    expect(displayNameProblem('فريق'), isNull);
  });
}
