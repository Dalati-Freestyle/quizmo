/// What became of a meme that was handed to the share sheet.
enum MemeShareOutcome {
  /// The share sheet took it.
  shared,

  /// The person closed the share sheet.
  dismissed,

  /// The device did not open a share sheet.
  failed,
}
