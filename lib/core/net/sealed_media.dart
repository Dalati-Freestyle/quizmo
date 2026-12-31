/// Media of an encrypted room (#228) over the ordinary media address: the
/// relay forwards a request it cannot read and an answer it cannot read.
///
/// The address names a random number instead of the medium. The request
/// (which medium, which range, who asks) is encrypted with the room key. The
/// answer has a head for this one device, encrypted with a key that follows
/// from the room key and the device's own read credential, and the bytes
/// under a random key that stands in the head: the same piece is encrypted
/// once for the whole room. The head names the SHA-256 of the encrypted
/// bytes, so nobody can swap them.
library;

import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as hashes;
import 'package:cryptography/cryptography.dart';

import '../crypto/streaming_aead.dart';
import '../data/background.dart';
import '../models/json.dart';

const _version = 'quizmo/media/1';
const _cipher = StreamingAead();

/// Bytes of the medium per answer.
const sealedMediaChunkBytes = 2 * 1024 * 1024;

final _hex64 = RegExp(r'^[a-f0-9]{64}$');

String _hex(List<int> bytes) =>
    bytes.map((byte) => byte.toRadixString(16).padLeft(2, '0')).join();

List<int> _context(String part, String nonce) =>
    utf8.encode('$_version/$part/$nonce');

Future<List<int>> _derive(List<int> secret, String purpose) async =>
    (await Hkdf(
          hmac: Hmac.sha256(),
          outputLength: StreamingAead.keyBytes,
        ).deriveKey(
          secretKey: SecretKey(secret),
          info: utf8.encode('$_version/$purpose'),
        ))
        .extractBytes();

/// The key of the answers for the device whose read credential has the
/// digest [credential]; without one every device of the room can read it.
Future<List<int>> _answerKey(Uint8List roomKey, String? credential) =>
    _derive([...roomKey, ...utf8.encode(credential ?? '')], 'response');

/// Names a read credential by its [digest] without revealing it.
String mediaCredentialName(String digest) =>
    hashes.sha256.convert(utf8.encode('$_version/who/$digest')).toString();

/// What a device asks for.
typedef MediaQuery = ({String asset, String? who, int start, int end});

/// A request of a device in an encrypted room.
final class SealedMediaRequest {
  SealedMediaRequest._(this.nonce, this.sealed, this._roomKey, this._digest);

  /// Asks for the bytes [start] to [end] of [asset] with the read credential
  /// [token].
  static Future<SealedMediaRequest> create(
    Uint8List roomKey, {
    required String asset,
    required String? token,
    required int start,
    required int end,
  }) async {
    final nonce = _hex(randomBytes(32));
    final digest = token == null
        ? null
        : hashes.sha256.convert(utf8.encode(token)).toString();
    final sealed = await _cipher.seal(
      utf8.encode(
        jsonEncode({
          'asset': asset,
          if (digest != null) 'who': mediaCredentialName(digest),
          'start': start,
          'end': end,
        }).padRight(256),
      ),
      key: await _derive(roomKey, 'request'),
      context: _context('request', nonce),
    );
    return SealedMediaRequest._(
      nonce,
      base64UrlEncode(sealed).replaceAll('=', ''),
      roomKey,
      digest,
    );
  }

  /// Stands in the address where the id of a medium would.
  final String nonce;

  /// The encrypted request, sent where a read credential would.
  final String sealed;
  final Uint8List _roomKey;
  final String? _digest;

  /// Opens the [answer] of the host. Throws a [DamagedDataException] when it
  /// is not one for this request.
  Future<SealedMediaAnswer> open(Uint8List answer) async {
    if (answer.length < 5) throw const DamagedDataException();
    final headEnd = 5 + ByteData.sublistView(answer).getUint32(1);
    if (answer[0] > 1 || headEnd > answer.length) {
      throw const DamagedDataException();
    }
    final head = jsonDecode(
      utf8.decode(
        await _cipher.open(
          Uint8List.sublistView(answer, 5, headEnd),
          key: await _answerKey(_roomKey, answer[0] == 1 ? _digest : null),
          context: _context('head', nonce),
        ),
      ),
    ) as JsonMap;
    final status = head.readInt('status');
    final key = head.readStringOrNull('key');
    var bytes = Uint8List(0);
    if (key != null) {
      final cipher = Uint8List.sublistView(answer, headEnd);
      if (hashes.sha256.convert(cipher).toString() !=
          head.readString('digest')) {
        throw const DamagedDataException();
      }
      bytes = await _openPiece(cipher, base64Decode(key));
    }
    return SealedMediaAnswer(
      status: status,
      contentRange: head.readStringOrNull('range'),
      bytes: bytes,
    );
  }
}

/// The readable answer.
final class SealedMediaAnswer {
  /// Creates the answer.
  const SealedMediaAnswer({
    required this.status,
    required this.contentRange,
    required this.bytes,
  });

  /// HTTP status the host gave.
  final int status;

  /// Its `content-range`.
  final String? contentRange;

  /// The bytes of the medium.
  final Uint8List bytes;
}

/// Reads the request [sealed] for the address [nonce]; `null` when it was not
/// made with the key of the room.
Future<MediaQuery?> openMediaRequest(
  Uint8List roomKey,
  String nonce,
  String? sealed,
) async {
  if (sealed == null || sealed.length > 2048) return null;
  try {
    final json = jsonDecode(
      utf8.decode(
        await _cipher.open(
          base64Url.decode(base64Url.normalize(sealed)),
          key: await _derive(roomKey, 'request'),
          context: _context('request', nonce),
        ),
      ),
    ) as JsonMap;
    final asset = json.readString('asset');
    final (start, end) = (json.readInt('start'), json.readInt('end'));
    if (!_hex64.hasMatch(asset) || start < 0 || end < start) return null;
    return (
      asset: asset,
      who: json.readStringOrNull('who'),
      start: start,
      end: end,
    );
  } on Object {
    return null;
  }
}

typedef _Piece = ({Uint8List cipher, String key, String digest});

/// The host's side: encrypts every piece once and keeps the last ones.
final class SealedMediaAnswers {
  /// Answers for the room with [roomKey].
  SealedMediaAnswers(this._roomKey, {this.maxCachedBytes = 24 * 1024 * 1024});

  final Uint8List _roomKey;

  /// Encrypted pieces kept for the other devices.
  final int maxCachedBytes;

  final _pieces = <String, Future<_Piece>>{};
  final _sizes = <String, int>{};

  /// The answer to the request [nonce] of the device with the credential
  /// digest [credential] (`null`: unknown to the host). [bytes] are those of
  /// [asset] in [contentRange].
  Future<Uint8List> seal({
    required String nonce,
    required String? credential,
    required String asset,
    required int status,
    String? contentRange,
    Uint8List? bytes,
  }) async {
    final piece = bytes == null || bytes.isEmpty
        ? null
        : await _piece('$asset ${contentRange ?? ''}', bytes);
    final head = await _cipher.seal(
      utf8.encode(
        jsonEncode({
          'status': status,
          'range': ?contentRange,
          'key': ?piece?.key,
          'digest': ?piece?.digest,
        }).padRight(384),
      ),
      key: await _answerKey(_roomKey, credential),
      context: _context('head', nonce),
    );
    final cipher = piece?.cipher ?? Uint8List(0);
    final answer = Uint8List(5 + head.length + cipher.length);
    ByteData.sublistView(answer).setUint32(1, head.length);
    answer[0] = credential == null ? 0 : 1;
    return answer
      ..setAll(5, head)
      ..setAll(5 + head.length, cipher);
  }

  Future<_Piece> _piece(String name, Uint8List bytes) {
    final known = _pieces.remove(name);
    if (known != null) return _pieces[name] = known;
    _sizes[name] = bytes.length;
    final piece = _pieces[name] = _sealPiece(bytes);
    var total = _sizes.values.fold(0, (sum, size) => sum + size);
    while (total > maxCachedBytes && _pieces.length > 1) {
      final oldest = _pieces.keys.first;
      _forget(oldest);
      total -= _sizes.remove(oldest)!;
    }
    return piece;
  }

  /// Whoever waits for the piece still gets it.
  void _forget(String name) => _pieces.remove(name)?.ignore();
}

/// The clear length first, then the bytes; padded to a whole piece size so
/// the last one does not tell the exact size of the file.
Future<_Piece> _sealPiece(Uint8List bytes) async {
  final key = randomBytes(StreamingAead.keyBytes);
  final (cipher, digest) = await runInBackground(() async {
    const unit = 16 * 1024;
    final padded = Uint8List((4 + bytes.length + unit - 1) ~/ unit * unit);
    ByteData.sublistView(padded).setUint32(0, bytes.length);
    padded.setAll(4, bytes);
    final cipher = await _cipher.seal(
      padded,
      key: key,
      context: utf8.encode('$_version/piece'),
    );
    return (cipher, hashes.sha256.convert(cipher).toString());
  });
  return (cipher: cipher, key: base64Encode(key), digest: digest);
}

Future<Uint8List> _openPiece(Uint8List cipher, Uint8List key) =>
    runInBackground(() async {
      final padded = await _cipher.open(
        cipher,
        key: key,
        context: utf8.encode('$_version/piece'),
      );
      final length = ByteData.sublistView(padded).getUint32(0);
      if (length > padded.length - 4) throw const DamagedDataException();
      return Uint8List.sublistView(padded, 4, 4 + length);
    });
