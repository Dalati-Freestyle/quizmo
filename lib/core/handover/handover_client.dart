/// The receiving side of a handover (#176): looks at the offer, asks, waits
/// for the sender and fetches the file piece by piece.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart' as crypto;
import 'package:http/http.dart' as http;

import '../models/json.dart';
import 'handover_session.dart';

/// Why a handover did not work; [message] is a message key.
final class HandoverException implements Exception {
  const HandoverException(this.message);

  static const gone = HandoverException(
    'Dieser Link gilt nicht mehr. Lass dir auf dem anderen Gerät einen neuen zeigen.',
  );
  static const unreachable = HandoverException(
    'Das andere Gerät ist nicht erreichbar. Sind beide im selben WLAN?',
  );
  static const denied = HandoverException(
    'Auf dem anderen Gerät wurde die Übergabe abgelehnt.',
  );
  static const damaged = HandoverException(
    'Die Übertragung war unvollständig. Es wurde nichts übernommen.',
  );

  final String message;

  @override
  String toString() => message;
}

/// Receives the pieces of a file (a temporary file in the apps, memory in a
/// browser).
abstract interface class HandoverSink {
  Future<void> add(Uint8List piece);

  /// The complete file: its path in the apps, its bytes in a browser.
  Future<({String? path, Uint8List? bytes})> finish();

  /// Throws everything away.
  Future<void> discard();
}

/// One handover, from the receiver's view.
final class HandoverClient {
  /// Creates the client for a checked [link] (see `parseHandoverLink`).
  HandoverClient(
    Uri link, {
    http.Client? client,
    this.pollInterval = const Duration(milliseconds: 700),
    this.pieceBytes = 1024 * 1024,
  }) : _base = link.replace(
         path: '/api/handover/${handoverTokenOf(link)}',
         queryParameters: const {},
       ),
       _http = client ?? http.Client();

  final Uri _base;
  final http.Client _http;
  final Duration pollInterval;
  final int pieceBytes;
  String? _receiver;
  bool _closed = false;

  static const _timeout = Duration(seconds: 15);

  Uri _uri(String action) => _base.replace(
    path: '${_base.path}/$action',
    queryParameters: {'receiver': ?_receiver},
  );

  Future<T> _reach<T>(Future<T> Function() request) async {
    try {
      return await request().timeout(_timeout);
    } on HandoverException {
      rethrow;
    } on Object {
      throw HandoverException.unreachable;
    }
  }

  JsonMap _json(http.Response response) {
    if (response.statusCode != 200) throw HandoverException.gone;
    return jsonDecode(utf8.decode(response.bodyBytes)) as JsonMap;
  }

  /// What the link offers.
  Future<HandoverOffer> offer() => _reach(
    () async => HandoverOffer.fromJson(_json(await _http.get(_uri('offer')))),
  );

  /// Asks as [deviceName] and waits until the sender allowed it.
  Future<void> ask(String deviceName) async {
    _receiver = await _reach(
      () async => _json(
        await _http.post(
          _uri('ask'),
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({'device': deviceName}),
        ),
      ).readString('receiver'),
    );
    while (!_closed) {
      final phase = await _reach(
        () async => _json(await _http.get(_uri('phase'))).readString('phase'),
      );
      if (phase == HandoverPhase.sending.name) return;
      if (phase == HandoverPhase.denied.name) throw HandoverException.denied;
      if (phase != HandoverPhase.asked.name) throw HandoverException.gone;
      await Future<void>.delayed(pollInterval);
    }
    throw HandoverException.gone;
  }

  /// Fetches the file of [offer] into [sink], checks its size and hash and
  /// tells the sender, unless more follows ([last] false: a library, whose
  /// media come with [medium], then [finish]). On any failure the sink is emptied.
  Future<({String? path, Uint8List? bytes})> fetch(
    HandoverOffer offer,
    HandoverSink sink, {
    void Function(int received)? onProgress,
    bool last = true,
  }) async {
    try {
      final file = await fetchInRanges(
        _http,
        _uri('file'),
        bytes: offer.bytes,
        sha256: offer.sha256,
        sink: sink,
        pieceBytes: pieceBytes,
        onProgress: onProgress,
        cancelled: () => _closed,
      );
      if (last) await _tell(ok: true);
      return file;
    } on Object {
      await _tell(ok: false);
      rethrow;
    }
  }

  /// The medium [id] of [bytes] bytes of an offered library (#222).
  Future<Uint8List> medium(String id, int bytes) async {
    final result = BytesBuilder(copy: false);
    while (result.length < bytes) {
      if (_closed) throw HandoverException.gone;
      final start = result.length;
      final end = start + pieceBytes < bytes ? start + pieceBytes : bytes;
      final piece = await _reach(() async {
        final response = await _http.get(
          _uri('media/$id'),
          headers: {'range': 'bytes=$start-${end - 1}'},
        );
        if (response.statusCode != 206) throw HandoverException.gone;
        return response.bodyBytes;
      });
      if (piece.length != end - start) throw HandoverException.damaged;
      result.add(piece);
    }
    return result.takeBytes();
  }

  /// Tells the sender that everything is here and ends.
  Future<void> finish() async {
    await _tell(ok: true);
    await close();
  }

  Future<void> _tell({required bool ok}) async {
    try {
      await _http
          .post(_uri(ok ? 'done' : 'cancel'))
          .timeout(const Duration(seconds: 3));
    } on Object {
      // The sender sees it by itself or ends the handover.
    }
  }

  /// Gives up; a waiting sender is told.
  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    _http.close();
  }

  /// Like [close], but tells the sender that nothing more will come.
  Future<void> cancel() async {
    if (_closed) return;
    if (_receiver != null) await _tell(ok: false);
    await close();
  }
}

/// Fetches [bytes] bytes from [uri] in `range` requests of [pieceBytes] into
/// [sink] and checks their [sha256] (hex). On any failure the sink is
/// emptied and a [HandoverException] tells what went wrong. Used by the
/// handover (#176) and the meme sets of a host (#209).
Future<({String? path, Uint8List? bytes})> fetchInRanges(
  http.Client client,
  Uri uri, {
  required int bytes,
  required String sha256,
  required HandoverSink sink,
  int pieceBytes = 1024 * 1024,
  Map<String, String> headers = const {},
  Duration timeout = const Duration(seconds: 15),
  void Function(int received)? onProgress,
  bool Function()? cancelled,
}) async {
  final digest = _Digest();
  final hasher = crypto.sha256.startChunkedConversion(digest);
  var received = 0;
  try {
    while (received < bytes) {
      if (cancelled?.call() ?? false) throw HandoverException.gone;
      final end = received + pieceBytes < bytes ? received + pieceBytes : bytes;
      final Uint8List piece;
      try {
        final response = await client
            .get(
              uri,
              headers: {...headers, 'range': 'bytes=$received-${end - 1}'},
            )
            .timeout(timeout);
        if (response.statusCode != 206) throw HandoverException.gone;
        piece = response.bodyBytes;
      } on HandoverException {
        rethrow;
      } on Object {
        throw HandoverException.unreachable;
      }
      if (piece.length != end - received) throw HandoverException.damaged;
      hasher.add(piece);
      await sink.add(piece);
      received = end;
      onProgress?.call(received);
    }
    hasher.close();
    if (digest.value.toString() != sha256) throw HandoverException.damaged;
    return await sink.finish();
  } on Object {
    await sink.discard();
    rethrow;
  }
}

final class _Digest implements Sink<crypto.Digest> {
  late crypto.Digest value;

  @override
  void add(crypto.Digest data) => value = data;

  @override
  void close() {}
}
