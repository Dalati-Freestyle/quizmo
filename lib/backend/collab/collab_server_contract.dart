/// What both transports of shared editing offer (#93).
library;

abstract interface class CollabTransport {
  /// Starts and returns the base addresses for invitations, best first
  /// (several in the LAN, see `sortLanAddresses`).
  Future<List<Uri>> start();

  Future<void> stop();
}

/// The invitation link for [base] and [token]: the web editor opens it.
Uri collabLinkFor(Uri base, String token) => base.replace(
  queryParameters: {...base.queryParameters, 'view': 'collab', 'collab': token},
);

/// The invitation token of [uri], or `null`.
String? collabTokenOf(Uri uri) => uri.queryParameters['view'] == 'collab'
    ? uri.queryParameters['collab']
    : null;
