import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';

void main() {
  test('plain text stays one run', () {
    expect(chatRuns('Hallo zusammen'), [const ChatRun.text('Hallo zusammen')]);
  });

  test('http, https and www become links without trailing punctuation', () {
    final runs = chatRuns('Siehe https://a.de/x?y=1. und www.b.org!');
    expect(runs.map((r) => r.text), [
      'Siehe ',
      'https://a.de/x?y=1',
      '. und ',
      'www.b.org',
      '!',
    ]);
    expect(runs[1].uri, Uri.parse('https://a.de/x?y=1'));
    expect(runs[3].uri, Uri.parse('https://www.b.org'));
  });

  test('brackets around a link are not part of it', () {
    final runs = chatRuns('(https://de.wikipedia.org/wiki/A_(B))');
    expect(runs[1].text, 'https://de.wikipedia.org/wiki/A_(B)');
    expect(runs.last.text, ')');
  });

  test('other schemes and hosts without a dot are never links', () {
    for (final text in [
      'javascript:alert(1)',
      'file:///c/x',
      'intent://x',
      'http://intranet',
    ]) {
      expect(chatRuns(text).any((r) => r.isLink), isFalse, reason: text);
    }
  });
}
