/// Room URLs retain their path when connecting through an internet relay.
Uri sessionUri(Uri launch) {
  final segments = launch.pathSegments;
  final room = segments.length >= 2 && segments[0] == 'rooms'
      ? '/rooms/${segments[1]}'
      : '';
  return Uri(
    scheme: launch.scheme,
    host: launch.host,
    port: launch.hasPort ? launch.port : null,
    path: room,
    queryParameters: _kept(launch.queryParameters),
  );
}

/// The host address in [input] as a guest types it, or `null` when it is none.
///
/// A browser takes `192.168.1.42:8080` without `http://`, so the join form
/// does too, for addresses in the own network only; a missing port is the
/// one hosts normally use. Everything else needs the full URL.
Uri? parseHostAddress(String input) {
  final text = input.trim();
  final full = text.contains('://');
  final uri = Uri.tryParse(full ? text : 'http://$text');
  if (uri == null ||
      !const ['http', 'https'].contains(uri.scheme) ||
      uri.host.isEmpty ||
      uri.userInfo.isNotEmpty) {
    return null;
  }
  if (full) return uri;
  final local =
      RegExp(r'^\d{1,3}(\.\d{1,3}){3}$').hasMatch(uri.host) ||
      uri.host == 'localhost' ||
      uri.host.endsWith('.local');
  if (!local) return null;
  return uri.hasPort ? uri : uri.replace(port: 8080);
}

/// Query parameter carrying the access key of a password protected server.
///
/// The reverse proxy (see `deploy/README.md`) trades it for a session cookie,
/// so guests who scan an invitation never have to type the Basic Auth
/// password. It is kept on every session link so a TV can print it into its
/// own QR code and a player can reconnect after the cookie expired.
const String kAccessKeyParameter = 'quizmo_key';

/// Says on the invitation itself that the room is encrypted (#228): a device
/// without the room code asks for it before it tells the server a name, even
/// when the server hides that the room is encrypted. No secret.
const String kSealedParameter = 'sealed';

/// Whether the invitation [uri] says that its room is encrypted.
bool saysSealed(Uri uri) =>
    isInternetSession(uri) && uri.queryParameters[kSealedParameter] == '1';

Map<String, String>? _kept(Map<String, String> query) {
  final kept = {
    for (final name in const ['session', kAccessKeyParameter, kSealedParameter])
      name: ?query[name],
  };
  return kept.isEmpty ? null : kept;
}

bool isInternetSession(Uri uri) =>
    uri.pathSegments.length >= 2 && uri.pathSegments.first == 'rooms';

Uri sessionSocketUri(Uri uri) => sessionUri(uri).replace(
  scheme: uri.scheme == 'https' ? 'wss' : 'ws',
  path: '${sessionUri(uri).path}/ws',
);

bool samePlayerSession(Uri saved, Uri target) {
  final identity = saved.queryParameters['session'];
  final targetIdentity = target.queryParameters['session'];
  if (identity != null || targetIdentity != null) {
    return identity != null &&
        identity == targetIdentity &&
        (!(isInternetSession(saved) || isInternetSession(target)) ||
            saved.origin == target.origin);
  }
  return sessionUri(saved) == sessionUri(target);
}
