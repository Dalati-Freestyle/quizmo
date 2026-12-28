/// Hands the sign-in of the system browser over to the installed app (#229).
///
/// The app opens `https://<server>/relay/app-login?key=…` in the browser. The
/// proxy in front of the server signs the person in there, and the page
/// offers a link back into the app. That link carries the session encrypted
/// for a key only this app has: neither the browser history nor another app
/// that catches the link can read it.
///
/// X25519, HKDF-SHA256 and AES-256-GCM, all from `package:cryptography`.
library;

import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import 'relay_sign_in.dart';

const _version = 'quizmo-app-sign-in-v1';
const _keyLength = 32;
const _nonceLength = 12;
const _macLength = 16;

/// Largest session the page hands over: it travels in a link.
const int kMaxSessionLength = 16 * 1024;

final _exchange = X25519();
final _cipher = AesGcm.with256bits();

String _encode(List<int> bytes) => base64UrlEncode(bytes).replaceAll('=', '');
List<int> _decode(String text) => base64Url.decode(base64Url.normalize(text));

Future<SecretKey> _keyOf(
  SecretKey shared,
  List<int> sender,
  List<int> app,
  Uri origin,
) => Hkdf(hmac: Hmac.sha256(), outputLength: 32).deriveKey(
  secretKey: shared,
  // Bound to both public keys and to the server.
  nonce: [...sender, ...app],
  info: utf8.encode('$_version|${origin.origin}'),
);

/// The number both sides show, so that a person notices a page that was not
/// opened by their own app.
Future<String> signInCode(String appKey) async {
  final hash = await Sha256().hash(utf8.encode('$_version|$appKey'));
  final number =
      (hash.bytes[0] << 16 | hash.bytes[1] << 8 | hash.bytes[2]) % 1000000;
  final text = '$number'.padLeft(6, '0');
  return '${text.substring(0, 3)} ${text.substring(3)}';
}

/// Whether [appKey] can be a public key of an app.
bool isAppKey(String? appKey) =>
    appKey != null && RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(appKey);

/// Encrypts [cookie] for the app with the public key [appKey] (server side).
Future<String> sealSession(
  String cookie, {
  required String appKey,
  required Uri origin,
}) async {
  final app = _decode(appKey);
  final own = await _exchange.newKeyPair();
  final ownPublic = (await own.extractPublicKey()).bytes;
  final shared = await _exchange.sharedSecretKey(
    keyPair: own,
    remotePublicKey: SimplePublicKey(app, type: KeyPairType.x25519),
  );
  final box = await _cipher.encrypt(
    utf8.encode(cookie),
    secretKey: await _keyOf(shared, ownPublic, app, origin),
  );
  return _encode([...ownPublic, ...box.concatenation()]);
}

/// One sign-in under way in the app; its private key never leaves it.
final class AppSignInRequest {
  AppSignInRequest._(this.origin, this._keyPair, this.appKey, this.code);

  /// Starts a sign-in at [origin].
  static Future<AppSignInRequest> create(Uri origin) async {
    final pair = await _exchange.newKeyPair();
    final key = _encode((await pair.extractPublicKey()).bytes);
    return AppSignInRequest._(origin, pair, key, await signInCode(key));
  }

  /// The server.
  final Uri origin;
  final SimpleKeyPair _keyPair;

  /// Public key of this request.
  final String appKey;

  /// Shown in the app and on the page.
  final String code;

  /// The page to open in the system browser. With [port] it links to that
  /// port of this device, without one to `quizmo://signin`.
  Uri page({int? port}) => origin.replace(
    path: '/$kAppSignInPath',
    queryParameters: {'key': appKey, if (port != null) 'port': '$port'},
  );

  /// Reads the session out of the link [data] the page led to.
  ///
  /// Throws a [FormatException] when it was not made for this request.
  Future<SessionSignIn> open(String data) async {
    try {
      final bytes = _decode(data);
      if (bytes.length < _keyLength + _nonceLength + _macLength) {
        throw const FormatException('Too short');
      }
      final sender = bytes.sublist(0, _keyLength);
      final shared = await _exchange.sharedSecretKey(
        keyPair: _keyPair,
        remotePublicKey: SimplePublicKey(sender, type: KeyPairType.x25519),
      );
      final clear = await _cipher.decrypt(
        SecretBox.fromConcatenation(
          bytes.sublist(_keyLength),
          nonceLength: _nonceLength,
          macLength: _macLength,
        ),
        secretKey: await _keyOf(shared, sender, _decode(appKey), origin),
      );
      final cookie = utf8.decode(clear);
      if (cookie.isEmpty || cookie.contains(RegExp(r'[\r\n]'))) {
        throw const FormatException('No session');
      }
      return SessionSignIn(cookie);
    } on Object {
      throw const FormatException('This sign-in does not belong to this app.');
    }
  }
}
