/// Gives one new device the key of the fixed meme sets (#228): the device
/// shows a [DeviceCode] and waits at the relay, a device with the key file
/// reads the code and sends the key, sealed for this one device
/// (`hpke_psk.dart`). The relay carries the sealed bytes and cannot read them;
/// the sign-in of the proxy in front of it applies to both sides.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:http/http.dart' as http;

import '../crypto/device_code.dart';
import '../crypto/hpke_psk.dart';
import '../crypto/library_key.dart';
import '../crypto/session_code.dart' show UnsupportedCodeException;
import '../crypto/streaming_aead.dart';
import 'origin_socket.dart';
import 'relay_access.dart';
import 'sealed_waiter.dart';

List<int> _info(DeviceCode code) =>
    utf8.encode('quizmo/unlock/1|${code.server.origin}');

Uri _addressOf(DeviceCode code) =>
    code.server.replace(path: '/relay/unlock/${code.device}');

/// [key], sealed for the device that shows [code].
Future<Uint8List> sealForDevice(DeviceCode code, LibraryKey key) => hpkeSeal(
  utf8.encode(key.text),
  recipient: code.publicKey,
  psk: code.key,
  pskId: utf8.encode(code.device),
  info: _info(code),
);

/// A new device that asks for the key. Its private key never leaves it.
final class DeviceUnlockRequest {
  DeviceUnlockRequest._(this.code, this._pair);

  /// A new request with a [code] of its own, waiting on [server].
  /// [inBrowser]: this device is a browser.
  static Future<DeviceUnlockRequest> create(
    Uri server, {
    bool inBrowser = false,
  }) async {
    final pair = await X25519().newKeyPair();
    return DeviceUnlockRequest._(
      DeviceCode(
        server: server,
        publicKey: Uint8List.fromList((await pair.extractPublicKey()).bytes),
        key: randomBytes(32),
        device: base64UrlEncode(randomBytes(16)).replaceAll('=', ''),
        inBrowser: inBrowser,
      ),
      pair,
    );
  }

  /// What this device shows.
  final DeviceCode code;

  final SimpleKeyPair _pair;

  /// Opens what [sealForDevice] made for [code]; throws a
  /// [DamagedDataException] for anything else.
  Future<LibraryKey> open(Uint8List sealed) async {
    final text = await hpkeOpen(
      sealed,
      recipient: _pair,
      psk: code.key,
      pskId: utf8.encode(code.device),
      info: _info(code),
    );
    try {
      final key = LibraryKey.tryParse(utf8.decode(text, allowMalformed: true));
      if (key != null) return key;
    } on UnsupportedCodeException {
      // Falls through: this app cannot use it.
    }
    throw const DamagedDataException();
  }

  /// Waits on the server of [access] until somebody sent the key. Whoever saw
  /// the code can send a key too: one that [accepts] turns down is ignored,
  /// and the device keeps waiting.
  SealedWaiter<LibraryKey> wait({
    required RelayAccess access,
    required void Function(LibraryKey key) onKey,
    Future<bool> Function(LibraryKey key)? accepts,
    void Function(bool waiting)? onWaiting,
  }) => SealedWaiter(
    _addressOf(code),
    open: (sealed) async {
      final key = await open(sealed);
      if (accepts != null && !await accepts(key)) {
        throw const DamagedDataException();
      }
      return key;
    },
    onOpened: onKey,
    onWaiting: onWaiting,
    connect: (uri) =>
        connectWithOrigin(uri, access.origin, headers: access.headers),
  );
}

/// How sending the key to a device ended.
enum DeviceUnlockResult {
  /// The server handed the key to the waiting device.
  sent,

  /// No device waits under this code (any more).
  gone,

  /// The server wants a sign-in first.
  signInNeeded,

  /// The server cannot be reached.
  failed,
}

/// Sends [key] to the device that shows [code], over the server of [access].
Future<DeviceUnlockResult> sendLibraryKey(
  DeviceCode code,
  LibraryKey key, {
  required RelayAccess access,
  http.Client? client,
}) async {
  if (code.server.origin != access.origin.origin) {
    throw ArgumentError('The code belongs to another server.');
  }
  final used = client ?? http.Client();
  try {
    // A sign-in must not travel to another server.
    final request = http.Request('POST', _addressOf(code))
      ..followRedirects = false
      ..headers.addAll(access.headers)
      ..body = base64Encode(await sealForDevice(code, key));
    final response = await used
        .send(request)
        .then(http.Response.fromStream)
        .timeout(const Duration(seconds: 10));
    return switch (response.statusCode) {
      // The page of a sign-in may answer 200 as well.
      200 when response.body == '{}' => DeviceUnlockResult.sent,
      404 || 410 => DeviceUnlockResult.gone,
      200 || 401 || 403 || >= 300 && < 400 => DeviceUnlockResult.signInNeeded,
      _ => DeviceUnlockResult.failed,
    };
  } on Object {
    return DeviceUnlockResult.failed;
  } finally {
    if (client == null) used.close();
  }
}
