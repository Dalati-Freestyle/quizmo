/// The code a new device shows to be given the key of the fixed meme sets
/// (#228). Somebody whose device has the key file reads it and sends the key
/// to this one device, so the key file never has to be passed on.
library;

import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';
import 'package:equatable/equatable.dart';

import 'session_code.dart' show SessionCode, UnsupportedCodeException;

/// What another device needs to seal something for the one that shows this
/// code. The private key is not in it: whoever sees or forwards the code can
/// open nothing with it.
final class DeviceCode extends Equatable {
  /// Creates the code.
  const DeviceCode({
    required this.server,
    required this.publicKey,
    required this.key,
    required this.device,
    this.inBrowser = false,
  });

  /// Reads [text]; `null` when it is no code of a device.
  ///
  /// Throws an [UnsupportedCodeException] for a code of a newer version.
  static DeviceCode? tryParse(String text) {
    final parts = text.replaceAll(RegExp(r'\s'), '').split('|');
    if (parts.length < 2 || parts[0] != _kind) return null;
    if (parts[1] != _version) {
      if (int.tryParse(parts[1]) case final int version when version > 1) {
        throw const UnsupportedCodeException();
      }
      return null;
    }
    if (parts.length != 7) return null;
    final server = SessionCode.serverOf(parts[2]);
    final publicKey = SessionCode.keyOf(parts[3]);
    final key = SessionCode.keyOf(parts[4]);
    if (server == null ||
        publicKey == null ||
        key == null ||
        !_device.hasMatch(parts[5]) ||
        parts[6] != _app && parts[6] != _browser) {
      return null;
    }
    return DeviceCode(
      server: server,
      publicKey: publicKey,
      key: key,
      device: parts[5],
      inBrowser: parts[6] == _browser,
    );
  }

  static const _kind = 'QUIZMO-DEVICE';
  static const _version = '1';
  static const _app = 'app';
  static const _browser = 'web';
  static final _device = RegExp(r'^[A-Za-z0-9_-]{22}$');

  /// How long a device shows the same code.
  static const validity = Duration(minutes: 10);

  /// The server (an origin).
  final Uri server;

  /// The X25519 key of the device, made for this code only.
  final Uint8List publicKey;

  /// 32 random bytes, used once. The server never sees them, so a recording
  /// of what it carried stays closed even if X25519 falls one day.
  final Uint8List key;

  /// Address of the waiting device at the relay; not secret.
  final String device;

  /// Whether the device is a browser: its Quizmo comes from the server every
  /// time, so the server must be trusted there. The person who unlocks it is
  /// told.
  final bool inBrowser;

  String get _place => inBrowser ? _browser : _app;

  /// Digits of [checkNumber].
  static const numberLength = 15;

  /// Makes every guess at a [checkNumber] this much more expensive. Part of
  /// the format: both devices need the same value.
  static const _numberRounds = 200000;

  /// The number the device shows and the other person types in. Whoever
  /// carried the code could have put one of their own in its place; then the
  /// numbers differ.
  ///
  /// A stranger chooses everything in a code of their own and can start to
  /// look for a fitting one long before anybody shows a code, so [validity]
  /// protects nothing here: the length of the number and [_numberRounds] do.
  /// Takes a moment, about a second on a phone.
  Future<String> checkNumber() async {
    final stretched =
        await (await Pbkdf2.hmacSha256(
              iterations: _numberRounds,
              bits: 128,
            ).deriveKey(
              secretKey: SecretKey([
                ...utf8.encode('$device|$_place|'),
                ...publicKey,
                ...key,
              ]),
              nonce: utf8.encode('quizmo/unlock/number/1|${server.origin}'),
            ))
            .extractBytes();
    var number = BigInt.zero;
    for (final byte in stretched) {
      number = (number << 8) | BigInt.from(byte);
    }
    return groupDigits(
      '${number % BigInt.from(10).pow(numberLength)}'.padLeft(
        numberLength,
        '0',
      ),
    );
  }

  /// Only the digits of [text].
  static String digitsOf(String text) => text.replaceAll(RegExp('[^0-9]'), '');

  /// [digits] in groups of three, easier to read out and to type.
  static String groupDigits(String digits) => [
    for (var i = 0; i < digits.length; i += 3)
      digits.substring(i, min(i + 3, digits.length)),
  ].join(' ');

  /// The text inside the QR code.
  String get text => [
    _kind,
    _version,
    server.origin,
    base64UrlEncode(publicKey).replaceAll('=', ''),
    base64UrlEncode(key).replaceAll('=', ''),
    device,
    _place,
  ].join('|');

  @override
  List<Object?> get props => [server, publicKey, key, device, inBrowser];

  // Never print the key.
  @override
  String toString() => 'DeviceCode(…)';

  @override
  bool? get stringify => false;
}
