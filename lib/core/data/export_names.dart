/// File names of exports (#146): a readable title plus the local time of the
/// export, so several downloads of the same party or set never overwrite each
/// other and sort by time.
library;

String _two(int value) => value.toString().padLeft(2, '0');

/// `2026-12-13_14-05` for [time] (local time, no characters that file
/// systems reject).
String exportTimestamp(DateTime time) =>
    '${time.year}-${_two(time.month)}-${_two(time.day)}'
    '_${_two(time.hour)}-${_two(time.minute)}';

/// Reduces [title] to letters, digits, `_` and `-` (German umlauts kept);
/// [fallback] when nothing is left.
String safeFileStem(String title, {String fallback = 'quizmo'}) {
  final safe = title
      .trim()
      .replaceAll(RegExp(r'[^a-zA-Z0-9äöüÄÖÜß_-]+'), '-')
      .replaceAll(RegExp('-{2,}'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  return safe.isEmpty ? fallback : safe;
}

/// `<title>_<timestamp><extension>`, e.g. `meme-party_2026-12-13_14-05.zip`.
String timestampedFileName(
  String title,
  String extension, {
  DateTime? at,
  String fallback = 'quizmo',
}) =>
    '${safeFileStem(title, fallback: fallback)}'
    '_${exportTimestamp(at ?? DateTime.now())}$extension';
