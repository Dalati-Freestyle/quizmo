/// How an installed app signs in at an own server (#229), and the paths of
/// the relay it uses for that.
///
/// Apart from `relay_access.dart` because the standalone server compiles this
/// file with the few packages of `server/pubspec.yaml`.
library;

import 'dart:convert';

/// Path that tells an app whether it may host here. Unlike `/api/health` it
/// lies behind the sign-in of the proxy.
const String kAppCheckPath = 'relay/app';

/// Path of the page that hands a browser's sign-in over to the app.
const String kAppSignInPath = 'relay/app-login';

/// How an app proves to the proxy in front of a server who it is. Secret:
/// kept in the secure storage only, never logged, shown or put into a link.
sealed class RelaySignIn {
  const RelaySignIn();

  /// Reads the stored form; `null` when it is none.
  static RelaySignIn? fromJson(Object? json) => switch (json) {
    {'cookie': final String cookie} when cookie.isNotEmpty => SessionSignIn(
      cookie,
    ),
    {'user': final String user, 'password': final String password} =>
      PasswordSignIn(user: user, password: password),
    _ => null,
  };

  /// The form for the secure storage.
  Map<String, String> toJson();

  /// What every request to the server carries.
  Map<String, String> get headers;
}

/// The session of a sign-in in the browser (e.g. Google through
/// oauth2-proxy), handed over by the server's page.
final class SessionSignIn extends RelaySignIn {
  /// Creates the sign-in from a `Cookie` header.
  const SessionSignIn(this.cookie);

  /// The `Cookie` header.
  final String cookie;

  @override
  Map<String, String> toJson() => {'cookie': cookie};

  @override
  Map<String, String> get headers => {'Cookie': cookie};

  @override
  String toString() => 'SessionSignIn(…)';
}

/// User name and password of a server with Basic Auth.
final class PasswordSignIn extends RelaySignIn {
  /// Creates the sign-in.
  const PasswordSignIn({required this.user, required this.password});

  /// User name.
  final String user;

  /// Password.
  final String password;

  @override
  Map<String, String> toJson() => {'user': user, 'password': password};

  @override
  Map<String, String> get headers => {
    'Authorization': 'Basic ${base64Encode(utf8.encode('$user:$password'))}',
  };

  @override
  String toString() => 'PasswordSignIn(…)';
}
