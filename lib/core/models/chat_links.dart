/// Links in chat messages (#130): pure Dart, so server, tests and every view
/// agree on what counts as a link. Chat text stays plain text; only
/// `http(s)://` addresses and bare `www.` addresses become links, never
/// other schemes (`javascript:`, `file:`, `intent:` …).
library;

/// One piece of a chat message: plain [text], or a link whose target is
/// [uri] (always `http` or `https`).
final class ChatRun {
  const ChatRun.text(this.text) : uri = null;
  const ChatRun.link(this.text, Uri this.uri);

  /// The characters as they were written.
  final String text;

  /// Target of a link; `null` for plain text.
  final Uri? uri;

  bool get isLink => uri != null;

  @override
  bool operator ==(Object other) =>
      other is ChatRun && other.text == text && other.uri == uri;

  @override
  int get hashCode => Object.hash(text, uri);

  @override
  String toString() => isLink ? 'link($text → $uri)' : 'text($text)';
}

final _candidate = RegExp(
  r'(?:https?://|www\.)[^\s<>"]+',
  caseSensitive: false,
);

// Punctuation that usually ends a sentence rather than an address.
const _trailing = '.,;:!?\'"';

/// Splits [text] into plain runs and links.
List<ChatRun> chatRuns(String text) {
  final runs = <ChatRun>[];
  var position = 0;
  for (final match in _candidate.allMatches(text)) {
    var raw = match.group(0)!;
    // Drop trailing punctuation and unbalanced closing brackets.
    while (raw.isNotEmpty) {
      final last = raw[raw.length - 1];
      if (_trailing.contains(last)) {
        raw = raw.substring(0, raw.length - 1);
      } else if (last == ')' &&
          ')'.allMatches(raw).length > '('.allMatches(raw).length) {
        raw = raw.substring(0, raw.length - 1);
      } else {
        break;
      }
    }
    final uri = _linkUri(raw);
    if (uri == null) continue;
    if (match.start > position) {
      runs.add(ChatRun.text(text.substring(position, match.start)));
    }
    runs.add(ChatRun.link(raw, uri));
    position = match.start + raw.length;
  }
  if (position < text.length) runs.add(ChatRun.text(text.substring(position)));
  return runs;
}

Uri? _linkUri(String raw) {
  final withScheme = raw.toLowerCase().startsWith('www.')
      ? 'https://$raw'
      : raw;
  final uri = Uri.tryParse(withScheme);
  if (uri == null ||
      !(uri.scheme == 'http' || uri.scheme == 'https') ||
      uri.host.isEmpty ||
      !uri.host.contains('.') && uri.host != 'localhost') {
    return null;
  }
  return uri;
}

/// The address somebody typed for a download (#161), `null` unless it is
/// one whole `http(s)://` (or bare `www.`) address without a login in it.
Uri? downloadLinkOf(String text) {
  final trimmed = text.trim();
  if (trimmed.length > 2000 || trimmed.contains(RegExp(r'[\s<>"]'))) {
    return null;
  }
  final uri = _linkUri(trimmed);
  return uri == null || uri.userInfo.isNotEmpty ? null : uri;
}
