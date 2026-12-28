/// Hosting an internet game from an installed app (#229): the address of the
/// Quizmo server, the sign-in of a proxy in front of it, and the question
/// whether the server is ready for this app.
///
/// A browser needs none of this: its page comes from the server, and the
/// browser signs in by itself.
library;

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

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

/// A server an app hosts on, with the sign-in it needs.
final class RelayAccess {
  /// Creates the access.
  const RelayAccess({required this.origin, this.signIn});

  /// Origin of the server, without a path.
  final Uri origin;

  /// The sign-in, or `null` for an open server.
  final RelaySignIn? signIn;

  /// Headers for requests to [origin] and nowhere else.
  Map<String, String> get headers => signIn?.headers ?? const {};
}

/// Sign-ins of this app by server, so that its own player and TV views reach
/// a room behind the same sign-in. Memory only; always empty in a browser.
abstract final class RelaySignIns {
  static RelayAccess? _access;

  /// Uses [access] from now on (`null`: none).
  static void use(RelayAccess? access) => _access = access;

  /// Headers for a request to [uri]: empty for every other server.
  static Map<String, String> headersFor(Uri uri) {
    final access = _access;
    if (access == null) return const {};
    final web = uri.replace(
      scheme: switch (uri.scheme) {
        'wss' => 'https',
        'ws' => 'http',
        final scheme => scheme,
      },
    );
    return web.origin == access.origin.origin ? access.headers : const {};
  }
}

/// Reads the server address a host typed, or `null` when it cannot be one.
///
/// Without a scheme it is HTTPS. Plain HTTP is accepted for this device only:
/// everywhere else the sign-in and the game would travel readable.
Uri? parseRelayOrigin(String input) {
  final text = input.trim();
  if (text.isEmpty) return null;
  final uri = Uri.tryParse(text.contains('://') ? text : 'https://$text');
  if (uri == null || uri.host.isEmpty || uri.userInfo.isNotEmpty) return null;
  final local = uri.host == 'localhost' || uri.host == '127.0.0.1';
  if (uri.scheme != 'https' && !(uri.scheme == 'http' && local)) return null;
  return Uri.parse(uri.origin);
}

/// What a server answered to an app that wants to host on it.
enum RelayProbe {
  /// Hosting works.
  ready,

  /// A sign-in in the browser is missing or over.
  signInNeeded,

  /// User name and password are missing or wrong.
  passwordNeeded,

  /// A Quizmo server that does not know hosting apps yet.
  tooOld,

  /// Something else answers there.
  notQuizmo,

  /// Nothing answers.
  unreachable,
}

/// Asks the server behind [access] whether this app can host on it.
///
/// Never follows a redirect: a sign-in must not travel to another server.
Future<RelayProbe> probeRelay(
  RelayAccess access, {
  http.Client? client,
  Duration timeout = const Duration(seconds: 8),
}) async {
  final requests = client ?? http.Client();
  Future<http.Response> get(String path) async {
    final request = http.Request('GET', access.origin.resolve('/$path'))
      ..followRedirects = false
      ..headers.addAll(access.headers);
    return http.Response.fromStream(await requests.send(request));
  }

  bool asksForPassword(http.Response response) =>
      response.statusCode == 401 &&
      (response.headers['www-authenticate'] ?? '').toLowerCase().startsWith(
        'basic',
      );

  Map<String, dynamic>? relay(http.Response response) {
    if (response.statusCode != 200) return null;
    try {
      final json = jsonDecode(response.body);
      return json is Map<String, dynamic> && json['service'] == 'quizmo-relay'
          ? json
          : null;
    } on FormatException {
      return null;
    }
  }

  try {
    return await () async {
      final health = await get('api/health');
      if (asksForPassword(health)) return RelayProbe.passwordNeeded;
      final open = relay(health);
      // A proxy may ask for the sign-in before anything else.
      if (open == null) {
        if (health.statusCode >= 500) return RelayProbe.unreachable;
        return RelayProbe.notQuizmo;
      }
      if (open['apps'] is! int) return RelayProbe.tooOld;
      final check = await get(kAppCheckPath);
      if (relay(check) != null) return RelayProbe.ready;
      if (asksForPassword(check)) return RelayProbe.passwordNeeded;
      return check.statusCode >= 500
          ? RelayProbe.unreachable
          : RelayProbe.signInNeeded;
    }().timeout(timeout);
  } on Object {
    return RelayProbe.unreachable;
  } finally {
    if (client == null) requests.close();
  }
}
