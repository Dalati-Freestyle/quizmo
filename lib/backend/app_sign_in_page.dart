/// The page of the relay that hands a browser's sign-in to the installed app
/// (#229). The relay authenticates nobody: the proxy in front of it does, and
/// only who is signed in there ever sees this page.
library;

import 'dart:convert';

import 'package:shelf/shelf.dart';

import '../core/net/app_sign_in.dart';

/// Cookies of the proxies this project documents (`deploy/`): oauth2-proxy,
/// which splits a long one into `_0`, `_1` …, and the access cookie of the
/// Basic Auth setup. Nothing else a browser sends ever leaves it.
final _sessionCookie = RegExp(
  r'^(__Secure-|__Host-)?(_oauth2_proxy(_\d+)?|quizmo_access)$',
);

/// The session cookies in the `Cookie` header [header].
String sessionCookiesOf(String? header) => [
  for (final cookie in (header ?? '').split(';'))
    if (cookie.indexOf('=') case final at
        when at > 0 && _sessionCookie.hasMatch(cookie.substring(0, at).trim()))
      cookie.trim(),
].join('; ');

/// Answers `GET /relay/app-login?key=<public key>[&port=<port>]`.
Future<Response> appSignInPage(Request request, Uri origin) async {
  final german = (request.headers['accept-language'] ?? '')
      .toLowerCase()
      .startsWith('de');
  final appKey = request.url.queryParameters['key'];
  final portText = request.url.queryParameters['port'];
  final port = portText == null ? null : int.tryParse(portText);
  if (!isAppKey(appKey) ||
      portText != null && (port == null || port < 1024 || port > 65535)) {
    return _page(
      400,
      german ? 'Ungültiger Link' : 'Invalid link',
      german
          ? 'Starte die Anmeldung noch einmal in der Quizmo-App.'
          : 'Start the sign-in again in the Quizmo app.',
      german: german,
    );
  }
  final session = sessionCookiesOf(request.headers['cookie']);
  if (session.isEmpty || session.length > kMaxSessionLength) {
    return _page(
      409,
      german ? 'Keine Anmeldung gefunden' : 'No sign-in found',
      german
          ? 'Dieser Server hat dem Browser keine Anmeldung gegeben, die Quizmo übernehmen kann.'
          : 'This server gave the browser no sign-in that Quizmo can take over.',
      german: german,
    );
  }
  final String data;
  try {
    data = await sealSession(session, appKey: appKey!, origin: origin);
  } on Object {
    return Response(400, body: 'Invalid key');
  }
  // A link the person clicks, no redirect: a page elsewhere cannot hand the
  // sign-in on without them.
  final back = port == null
      ? 'quizmo://signin?data=$data'
      : 'http://127.0.0.1:$port/signin?data=$data';
  final code = await signInCode(appKey);
  return _page(
    200,
    german ? 'Quizmo-App anmelden' : 'Sign in the Quizmo app',
    german
        ? 'Die App auf diesem Gerät darf danach auf diesem Server Spiele hosten, bis die Anmeldung abläuft. Vergleiche die Nummer mit der in der App. Hast du die Anmeldung nicht selbst gestartet, schließe diese Seite.'
        : 'The app on this device may then host games on this server until the sign-in ends. Compare the number with the one in the app. If you did not start this sign-in yourself, close this page.',
    german: german,
    code: code,
    link: back,
    linkText: german ? 'App anmelden' : 'Sign in the app',
  );
}

Response _page(
  int status,
  String title,
  String text, {
  required bool german,
  String? code,
  String? link,
  String? linkText,
}) {
  final escape = const HtmlEscape().convert;
  return Response(
    status,
    headers: const {
      'content-type': 'text/html; charset=utf-8',
      'cache-control': 'no-store',
    },
    body:
        '<!DOCTYPE html><html lang="${german ? 'de' : 'en'}"><head>'
        '<meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>${escape(title)}</title><style>'
        'body{margin:0;min-height:100vh;display:grid;place-items:center;'
        'background:#14101f;color:#f4efe6;font:18px/1.5 system-ui,sans-serif}'
        'main{max-width:30rem;padding:2rem}h1{font-size:1.6rem}'
        '.code{font-size:2rem;letter-spacing:.1em;font-weight:700}'
        'a{display:inline-block;padding:.9rem 1.6rem;border-radius:.8rem;'
        'background:#f6c445;color:#1b1430;font-weight:700;'
        'text-decoration:none}a:focus-visible{outline:3px solid #fff}'
        '</style></head><body><main><h1>${escape(title)}</h1>'
        '${code == null ? '' : '<p class="code">$code</p>'}'
        '<p>${escape(text)}</p>'
        '${link == null ? '' : '<p><a href="${escape(link)}">${escape(linkText!)}</a></p>'}'
        '</main></body></html>',
  );
}
