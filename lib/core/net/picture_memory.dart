import 'dart:typed_data';

/// Pictures kept in memory by id, up to a number of bytes: the least recently
/// used go first.
final class PictureMemory {
  /// Creates an empty memory for at most [maxBytes].
  PictureMemory(this.maxBytes);

  final int maxBytes;

  final _pictures = <String, Uint8List>{};
  int _bytes = 0;

  /// The picture [id], now the most recently used one.
  Uint8List? operator [](String id) {
    final bytes = _pictures.remove(id);
    if (bytes == null) return null;
    return _pictures[id] = bytes;
  }

  /// Keeps [bytes] under [id]. The newest picture stays even when it alone
  /// is larger than [maxBytes]: somebody is about to show it.
  void operator []=(String id, Uint8List bytes) {
    if (_pictures.remove(id) case final old?) _bytes -= old.length;
    _pictures[id] = bytes;
    _bytes += bytes.length;
    while (_bytes > maxBytes && _pictures.length > 1) {
      _bytes -= _pictures.remove(_pictures.keys.first)!.length;
    }
  }

  /// Forgets everything.
  void clear() {
    _pictures.clear();
    _bytes = 0;
  }
}
