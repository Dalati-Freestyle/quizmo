/// Recognises a co-host link (#98): `http://host:8080/?view=cohost&cohost=…`.
library;

const String kCoHostView = 'cohost';

/// The co-host token of [uri], or `null` when it is no co-host link.
String? coHostTokenOf(Uri uri) {
  final query = uri.queryParameters;
  if (query['view'] != kCoHostView) return null;
  final token = query['cohost'];
  return token == null || token.isEmpty ? null : token;
}

/// The co-host link for [joinUri] (the address players open) and [token].
Uri coHostLinkFor(Uri joinUri, String token) => joinUri.replace(
  path: joinUri.path.endsWith('/tv')
      ? joinUri.path.substring(0, joinUri.path.length - 3)
      : joinUri.path,
  queryParameters: {
    ...joinUri.queryParameters,
    'view': kCoHostView,
    'cohost': token,
  },
);
