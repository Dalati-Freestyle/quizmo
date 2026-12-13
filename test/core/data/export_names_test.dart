import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/export_names.dart';

void main() {
  final at = DateTime(2026, 3, 4, 5, 6, 7);

  test('the timestamp is sortable and free of reserved characters', () {
    expect(exportTimestamp(at), '2026-03-04_05-06');
  });

  test('titles become safe stems with a fallback', () {
    expect(safeFileStem('  Party: Runde #2 / Ende '), 'Party-Runde-2-Ende');
    expect(safeFileStem('Äpfel & Öl'), 'Äpfel-Öl');
    expect(safeFileStem(' ?? ', fallback: 'memes'), 'memes');
  });

  test('zip exports carry title and timestamp', () {
    expect(
      timestampedFileName('meme-party', '.zip', at: at),
      'meme-party_2026-03-04_05-06.zip',
    );
    expect(
      timestampedFileName('', '.quizmo-memes.zip', at: at, fallback: 'memes'),
      'memes_2026-03-04_05-06.quizmo-memes.zip',
    );
  });
}
