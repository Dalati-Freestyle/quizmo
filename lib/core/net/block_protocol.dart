/// How a host hands encrypted blocks to the server (#228), shared by both.
///
/// The host opens a WebSocket at [kBlockUploadPath] and names its room by the
/// secret only it has: `{"type":"room","key":…}`. The server answers `ready`
/// with the blocks it still holds. Then block by block: `block` (id, size),
/// `go`, binary pieces, `got` now and then, `stored` or `refused`. `delete`
/// takes blocks away again.
library;

/// Path of the upload connection.
const kBlockUploadPath = 'relay/blocks';

/// Largest binary frame.
const blockPieceBytes = 64 * 1024;

/// The server reports after this many bytes.
const blockReportBytes = 256 * 1024;

/// Why the server does not take a block.
enum BlockRefusal {
  /// Larger than one block may be.
  tooLarge,

  /// The room has used up its space.
  roomFull,

  /// The server has no space left.
  serverFull,

  /// The server keeps no blocks at all.
  unavailable;

  /// Reads the reason of a `refused` message.
  static BlockRefusal parse(Object? name) =>
      values.asNameMap()[name] ?? unavailable;
}
