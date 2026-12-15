/// How Quizmo looks and moves on the guests' devices (#149): the circus of
/// the quiz and the styles of the Meme-Party, every one for every mode.
///
/// The host picks the style of the session (`GameState.lookStyle` for a
/// quiz, `MemeState.style` for a party; host settings, not part of the
/// quiz); the TV follows it, every device may keep it or pick its own in the
/// settings. Unknown names fall back to a default, so a saved game of
/// another version still opens.
library;

enum LookStyle {
  /// The circus at night: marquee gold, big-top red, posters (the quiz).
  circus,

  /// Prints taped to a wall, votes as stickers, a stamp for the winner.
  stickers,

  /// A messenger: memes as chat bubbles, reactions floating up.
  chat,

  /// Neon and scanlines: an energy bar as clock, memes slam in.
  arcade,

  /// An old desktop: memes in windows, a loading bar as clock.
  desktop,

  /// Quiet greys and one accent, hardly any motion.
  gallery,

  /// A front page: ink on paper, memes spin in like a headline.
  newspaper,

  /// Comic panels: thick outlines, halftone dots, bursts.
  comic,

  /// Instant photos on a dark table that develop when they arrive.
  polaroid,

  /// A worn video tape: tracking lines, colour fringes, glitches.
  vhs;

  /// The style of a new party.
  static const LookStyle standard = LookStyle.stickers;

  /// The style of a quiz until the host picks another.
  static const LookStyle quizStandard = LookStyle.circus;

  /// The style called [name], [orElse] (the party default) when there is
  /// none.
  static LookStyle byName(Object? name, {LookStyle orElse = standard}) =>
      values.firstWhere((style) => style.name == name, orElse: () => orElse);
}
