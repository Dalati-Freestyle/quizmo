/// Cleaning and checking of names people type for themselves or their team
/// (#78). Used by the server and the engine alike, so a name that one of them
/// accepts is never rejected by the other.
library;

import 'package:characters/characters.dart';

/// Most visible characters (grapheme clusters) of a player or team name.
const maxDisplayNameLength = 40;

/// Combining marks kept on one character; more stack into "Zalgo" text that
/// covers the lines above and below.
const _maxCombiningMarks = 2;

/// Why a cleaned name is not accepted.
enum DisplayNameProblem {
  /// Nothing visible is left.
  empty,

  /// More than [maxDisplayNameLength] visible characters.
  tooLong,

  /// Contains characters that are drawn extremely wide (e.g. U+FDFD), which
  /// break the layout of TV and final page even in short names.
  tooWide;

  /// The message shown to whoever typed the name (German source text).
  String get message => switch (this) {
    empty => 'Der Name darf nicht leer sein.',
    tooLong => 'Der Name darf höchstens 40 Zeichen haben.',
    tooWide => 'Der Name enthält Zeichen, die zu breit dargestellt werden.',
  };
}

/// [raw] without control, direction and invisible formatting characters,
/// with runs of white space collapsed to one space, trimmed, and at most
/// [_maxCombiningMarks] combining marks per character.
String cleanDisplayName(String raw) {
  final buffer = StringBuffer();
  var space = false;
  for (final grapheme in raw.characters) {
    final kept = StringBuffer();
    var marks = 0;
    for (final rune in grapheme.runes) {
      if (_isInvisible(rune)) continue;
      if (_isCombining(rune) && ++marks > _maxCombiningMarks) continue;
      kept.writeCharCode(rune);
    }
    final text = kept.toString();
    if (text.isEmpty) continue;
    if (text.runes.every(_isSpace)) {
      space = true;
      continue;
    }
    if (space && buffer.isNotEmpty) buffer.write(' ');
    space = false;
    buffer.write(text);
  }
  return buffer.toString();
}

/// [cleanDisplayName] for the name a player types when joining. A "Chris",
/// however it is written, always joins as "Christoph" (#129). Only the whole
/// name counts, and the host may still rename the player afterwards.
String cleanPlayerName(String raw) {
  final name = cleanDisplayName(raw);
  return name.toLowerCase() == 'chris' ? 'Christoph' : name;
}

/// What is wrong with the already cleaned [name], or `null` when it is fine.
DisplayNameProblem? displayNameProblem(String name) {
  if (name.trim().isEmpty) return DisplayNameProblem.empty;
  if (name.characters.length > maxDisplayNameLength) {
    return DisplayNameProblem.tooLong;
  }
  if (name.runes.any(_isExtremelyWide)) return DisplayNameProblem.tooWide;
  return null;
}

bool _isSpace(int rune) =>
    rune == 0x20 ||
    (rune >= 0x09 && rune <= 0x0D) ||
    rune == 0x85 ||
    rune == 0xA0 ||
    rune == 0x1680 ||
    (rune >= 0x2000 && rune <= 0x200A) ||
    rune == 0x2028 ||
    rune == 0x2029 ||
    rune == 0x202F ||
    rune == 0x205F ||
    rune == 0x3000;

/// Controls, direction marks and characters that draw nothing at all. The
/// zero width joiner stays: emoji sequences need it.
bool _isInvisible(int rune) =>
    (rune < 0x20 && !_isSpace(rune)) ||
    (rune >= 0x7F && rune <= 0x9F && rune != 0x85) ||
    rune == 0xAD || // soft hyphen
    rune == 0x034F || // combining grapheme joiner
    rune == 0x061C || // Arabic letter mark
    rune == 0x115F ||
    rune == 0x1160 || // Hangul fillers
    rune == 0x180E || // Mongolian vowel separator
    rune == 0x200B || // zero width space
    rune == 0x200C ||
    rune == 0x200E ||
    rune == 0x200F ||
    (rune >= 0x202A && rune <= 0x202E) || // embeddings and overrides
    (rune >= 0x2060 && rune <= 0x206F) || // word joiner, isolates, ...
    rune == 0x3164 || // Hangul filler
    rune == 0xFEFF || // byte order mark
    rune == 0xFFA0 ||
    (rune >= 0xFFF9 && rune <= 0xFFFB) ||
    (rune >= 0xE0000 && rune <= 0xE007F && rune != 0xE0020) || // tags
    (rune >= 0x1D173 && rune <= 0x1D17A);

bool _isCombining(int rune) =>
    (rune >= 0x0300 && rune <= 0x036F) ||
    (rune >= 0x0483 && rune <= 0x0489) ||
    (rune >= 0x1AB0 && rune <= 0x1AFF) ||
    (rune >= 0x1DC0 && rune <= 0x1DFF) ||
    (rune >= 0x20D0 && rune <= 0x20FF) ||
    (rune >= 0xFE20 && rune <= 0xFE2F);

/// Single characters many times wider than a letter: Arabic ligatures of
/// whole phrases, cuneiform and Egyptian hieroglyph blocks.
bool _isExtremelyWide(int rune) =>
    (rune >= 0xFDF0 && rune <= 0xFDFF) ||
    (rune >= 0x12000 && rune <= 0x1254F) ||
    (rune >= 0x13000 && rune <= 0x1345F) ||
    rune == 0xA9C1 ||
    rune == 0xA9C2 ||
    rune == 0x2E3B || // three-em dash
    rune == 0x2E3A;
