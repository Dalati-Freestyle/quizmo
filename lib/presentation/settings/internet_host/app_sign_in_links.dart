/// Hands `quizmo://signin?data=…` links (Android) to the sign-in under way.
library;

import 'dart:async';

/// The links that opened the app during a sign-in.
abstract final class AppSignInLinks {
  static final _links = StreamController<String>.broadcast();

  /// The data of every sign-in link.
  static Stream<String> get data => _links.stream;

  /// Whether [link] is a sign-in link; if so, whoever waits gets it.
  static bool take(String link) {
    final uri = Uri.tryParse(link);
    if (uri == null || uri.scheme != 'quizmo' || uri.host != 'signin') {
      return false;
    }
    if (uri.queryParameters['data'] case final data?) _links.add(data);
    return true;
  }
}
