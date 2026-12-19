/// Text boxes suggested by an AI assistant (#116): one file
/// `quizmo-meme-boxes.json` with the boxes of many templates, matched by file
/// name. Written by an AI with `docs/ai-meme-guide.md`, applied on the set
/// page or read along with a folder or ZIP import.
///
/// ```json
/// {
///   "kind": "quizmo-meme-boxes",
///   "version": 1,
///   "images": [
///     {"file": "drake.jpg", "boxes": [{"left": 0.5, "top": 0.02, ...}]}
///   ]
/// }
/// ```
library;

import 'dart:convert';

import '../models/models.dart';

/// Marks a box suggestion file.
const memeBoxFileKind = 'quizmo-meme-boxes';

/// Newest version of the box suggestion file this app reads.
const memeBoxFileVersion = 1;

/// File name the guide asks the AI to use.
const memeBoxFileName = 'quizmo-meme-boxes.json';

/// A box file that cannot be used.
final class MemeBoxFileException implements Exception {
  /// Creates the exception.
  const MemeBoxFileException(this.message);

  /// What is wrong, for the user.
  final String message;

  @override
  String toString() => 'MemeBoxFileException: $message';
}

/// The name a template is matched by: the file name without folders and
/// extension, in lower case ("Drake.JPG" → "drake").
String memeMatchName(String file) {
  final name = file.replaceAll(r'\', '/').split('/').last.trim();
  final dot = name.lastIndexOf('.');
  return (dot <= 0 ? name : name.substring(0, dot)).toLowerCase();
}

/// Reads a box file: match name → boxes. Every box is validated; a broken
/// file throws [MemeBoxFileException] and suggests nothing.
Map<String, List<MemeTextBox>> parseMemeBoxFile(String contents) {
  final Object? decoded;
  try {
    decoded = jsonDecode(contents);
  } on FormatException {
    throw const MemeBoxFileException('Die Datei ist kein gültiges JSON.');
  }
  if (decoded is! Map<String, Object?> || decoded['kind'] != memeBoxFileKind) {
    throw const MemeBoxFileException(
      'Die Datei enthält keine Quizmo-Textfelder (quizmo-meme-boxes).',
    );
  }
  final version = decoded['version'];
  if (version is! int) {
    throw const MemeBoxFileException('Die Datei braucht eine "version".');
  }
  if (version > memeBoxFileVersion) {
    throw const MemeBoxFileException(
      'Diese Datei braucht eine neuere Quizmo-Version.',
    );
  }
  try {
    final result = <String, List<MemeTextBox>>{};
    for (final entry in decoded.readList('images', (json) => json)) {
      final boxes = entry.readList('boxes', MemeTextBox.fromJson);
      if (boxes.length > 8) {
        throw const MemeBoxFileException('Höchstens acht Textfelder pro Bild.');
      }
      result[memeMatchName(entry.readString('file'))] = boxes;
    }
    return result;
  } on MemeBoxFileException {
    rethrow;
  } on JsonContractException catch (error) {
    throw MemeBoxFileException(error.message);
  }
}

/// What applying a box file to a set did.
typedef MemeBoxApplication = ({
  MemeLibrary library,
  int applied,
  List<String> unmatched,
});

/// Gives the templates of the set [setId] the suggested [boxes] (matched by
/// [MemeImage.name]); templates that already have boxes keep them unless
/// [overwrite]. Boxes belong to the picture, so the set's version stays.
MemeBoxApplication applyMemeBoxSuggestions(
  MemeLibrary library,
  String setId,
  Map<String, List<MemeTextBox>> boxes, {
  bool overwrite = false,
}) {
  final set = library.sets[setId];
  if (set == null) {
    return (library: library, applied: 0, unmatched: [...boxes.keys]);
  }
  var result = library;
  var applied = 0;
  final matched = <String>{};
  for (final image in library.imagesOf(set)) {
    final suggestion = boxes[image.name.toLowerCase()];
    if (suggestion == null) continue;
    matched.add(image.name.toLowerCase());
    if (image.isTagged && !overwrite) continue;
    // The AI saw the whole picture.
    result = result.withImage(
      image.copyWith(boxes: remapMemeBoxes(suggestion, to: image.crop)),
    );
    applied++;
  }
  return (
    library: result,
    applied: applied,
    unmatched: [
      for (final name in boxes.keys)
        if (!matched.contains(name)) name,
    ],
  );
}
