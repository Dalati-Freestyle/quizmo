/// The encrypted connection between a guest and the host of an internet room
/// (#228). The relay in between sees base64 text it cannot read or change.
///
/// Used in internet rooms only. In the local network nothing of this runs.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:cryptography/cryptography.dart';

import '../crypto/noise_psk.dart';
import '../crypto/streaming_aead.dart' show DamagedDataException, randomBytes;
import '../protocol/messages.dart';

/// Marks the two frames of the handshake.
const _handshake = 'quizmo-sealed-1:';

/// Largest message of Noise; longer frames are cut into several.
const _maxNoise = 65535;
const _maxClear = _maxNoise - 16 - 1;

// The first byte of every message, so a frame cut off is noticed.
const _more = 0;
const _text = 1;
const _spliced = 2;

/// Codes of the few messages that may arrive unencrypted: they only refuse,
/// and a server that wants to refuse can always do so.
const _plainRefusals = {'roomFull', kRoomCodeWrong, kRoomCodeNeeded};

/// What people read for the two codes: written here, never taken from the
/// unencrypted message, which the server could have changed.
const roomCodeMessages = {
  kRoomCodeNeeded: 'Dieser Raum ist verschlüsselt. Füge den Raum-Code ein, den die Spielleitung zeigt.',
  kRoomCodeWrong: 'Der Raum-Code passt nicht zu diesem Raum. Lass dir den aktuellen Code geben.',
};

/// The host does not accept the key of the device.
const String kRoomCodeWrong = 'roomCodeWrong';

/// The room is encrypted and the device has no key.
const String kRoomCodeNeeded = 'roomCodeNeeded';

/// Runs one job after the other, so frames keep their order although every
/// encryption waits.
final class _Line {
  Future<void> _last = Future.value();

  Future<void> add(FutureOr<void> Function() job) =>
      // A socket that is gone must not stop the jobs behind this one.
      _last = _last.then((_) => job()).catchError((Object _) {});
}

/// Both directions of one connection after its handshake.
final class _Link {
  _Link(this._session);

  final NoiseSession _session;

  Future<String> seal(int kind, String text) async {
    final clear = utf8.encode(text);
    final out = BytesBuilder(copy: false);
    var start = 0;
    do {
      final end = start + _maxClear;
      final last = end >= clear.length;
      final part = Uint8List.sublistView(clear, start, last ? null : end);
      out.add(
        await _session.send.seal(
          Uint8List(part.length + 1)
            ..[0] = last ? kind : _more
            ..setAll(1, part),
        ),
      );
      start = end;
    } while (start < clear.length);
    return base64Encode(out.takeBytes());
  }

  Future<(int, String)> open(String frame) async {
    final Uint8List sealed;
    try {
      sealed = base64Decode(frame);
    } on FormatException {
      throw const DamagedDataException();
    }
    final out = BytesBuilder(copy: false);
    for (var start = 0; ; start += _maxNoise) {
      final end = start + _maxNoise;
      final last = end >= sealed.length;
      final clear = await _session.receive.open(
        Uint8List.sublistView(sealed, start, last ? null : end),
      );
      if (clear.isEmpty || (clear[0] == _more) == last) {
        throw const DamagedDataException();
      }
      out.add(Uint8List.sublistView(clear, 1));
      if (last) return (clear[0], utf8.decode(out.takeBytes()));
    }
  }
}

/// Encrypts the part of a snapshot that is the same for many guests once
/// (#152). Every guest gets the key over its own connection.
///
/// One per room, for as long as it is open: its numbers never repeat.
final class SharedSeal {
  /// Creates the seal with a new random key.
  SharedSeal() : key = randomBytes(32);

  /// The key, for the guests only.
  final Uint8List key;

  late final _cipher = NoiseCipher(key);
  int _number = 0;

  /// The last few parts: guests of one broadcast ask one after the other.
  final _recent = <String, Future<({int number, String tag, String sealed})>>{};

  static final _data = utf8.encode('quizmo/shared/1');

  /// Encrypts [shared], or returns it as it was encrypted a moment ago.
  Future<({int number, String tag, String sealed})> seal(String shared) {
    if (_recent[shared] case final known?) return known;
    if (_recent.length >= 4) _recent.remove(_recent.keys.first);
    final number = _number++;
    return _recent[shared] = () async {
      final sealed = await _cipher.seal(utf8.encode(shared), data: _data);
      return (
        number: number,
        tag: base64Encode(Uint8List.sublistView(sealed, sealed.length - 16)),
        sealed: base64Encode(sealed),
      );
    }();
  }

  /// Opens a part with the number and tag the guest's own part promised.
  static Future<String> open(
    String text, {
    required List<int> key,
    required int number,
    required String tag,
  }) async {
    try {
      final sealed = base64Decode(text);
      if (sealed.length < 16) throw const DamagedDataException();
      final end = sealed.length - 16;
      final mac = Uint8List.sublistView(sealed, end);
      if (base64Encode(mac) != tag) throw const DamagedDataException();
      return utf8.decode(
        await AesGcm.with256bits().decrypt(
          SecretBox(
            Uint8List.sublistView(sealed, 0, end),
            nonce: NoiseCipher.nonce(number),
            mac: Mac(mac),
          ),
          secretKey: SecretKey(key),
          aad: _data,
        ),
      );
    } on SecretBoxAuthenticationError {
      throw const DamagedDataException();
    } on FormatException {
      throw const DamagedDataException();
    }
  }
}

/// The host's end of one guest's connection.
final class SealedHostEnd {
  SealedHostEnd._(this._link, this._shared);

  final _Link _link;
  final SharedSeal _shared;
  final _sending = _Line();
  final _receiving = _Line();

  /// Answers the first [frame] of a guest. Returns the end and the answer to
  /// send; throws a [DamagedDataException] when the guest does not know
  /// [roomKey].
  static Future<(SealedHostEnd, String)> accept(
    String frame, {
    required List<int> roomKey,
    required List<int> prologue,
    required SharedSeal shared,
  }) async {
    if (!frame.startsWith(_handshake)) throw const DamagedDataException();
    final Uint8List hello;
    try {
      hello = base64Decode(frame.substring(_handshake.length));
    } on FormatException {
      throw const DamagedDataException();
    }
    final result = await answerNoiseGuest(
      hello,
      psk: roomKey,
      prologue: prologue,
      payload: shared.key,
    );
    return (
      SealedHostEnd._(_Link(result.session), shared),
      '$_handshake${base64Encode(result.answer)}',
    );
  }

  /// Whether [frame] is the start of an encrypted connection at all.
  static bool isHandshake(String frame) => frame.startsWith(_handshake);

  /// Encrypts [text] and hands it to [deliver], in order.
  void send(String text, void Function(String) deliver) =>
      _sending.add(() async => deliver(await _link.seal(_text, text)));

  /// Encrypts a snapshot whose shared part goes to many guests.
  void sendSpliced(SplicedFrame frame, void Function(SplicedFrame) deliver) {
    // Asked now, so all guests of a broadcast find the same part.
    final part = _shared.seal(frame.shared);
    _sending.add(() async {
      final shared = await part;
      final own = await _link.seal(
        _spliced,
        jsonEncode([shared.number, shared.tag, frame.head, frame.tail]),
      );
      // A dot is no base64: it marks where the shared part begins.
      deliver(SplicedFrame(head: '$own.', shared: shared.sealed, tail: ''));
    });
  }

  /// Runs [job] after everything sent so far, e.g. the close.
  Future<void> afterSending(FutureOr<void> Function() job) => _sending.add(job);

  /// Runs [job] after everything received so far.
  Future<void> afterReceiving(FutureOr<void> Function() job) =>
      _receiving.add(job);

  /// Opens [frame] and hands the text to [deliver], in order; [damaged] runs
  /// once instead when the frame is not what the guest sent.
  void receive(
    String frame,
    void Function(String) deliver,
    void Function() damaged,
  ) => _receiving.add(() async {
    if (_broken) return;
    try {
      final (kind, text) = await _link.open(frame);
      if (kind != _text) throw const DamagedDataException();
      deliver(text);
    } on Exception {
      _broken = true;
      damaged();
    }
  });

  bool _broken = false;
}

/// The guest's end: takes and gives plain frames, encrypts in between.
final class SealedGuestEnd {
  /// Starts the handshake over a socket that is open: [frames] arrive from
  /// it, [send] writes to it. [onDamaged] runs when the connection cannot be
  /// trusted any more; the caller closes the socket.
  SealedGuestEnd({
    required Stream<dynamic> frames,
    required void Function(String) send,
    required List<int> roomKey,
    required List<int> prologue,
    required this.onDamaged,
  }) : _send = send {
    _start(roomKey, prologue);
    _subscription = frames.listen(
      (dynamic frame) => _receiving.add(() => _onFrame(frame)),
      onError: _clear.addError,
      onDone: () => _receiving.add(() {
        if (!_ready.isCompleted) _fail();
        unawaited(_clear.close());
      }),
    );
  }

  final void Function(String) _send;

  /// See the constructor.
  final void Function() onDamaged;

  late final StreamSubscription<dynamic> _subscription;
  final _clear = StreamController<String>();
  final _sending = _Line();
  final _receiving = _Line();
  final _started = Completer<NoiseGuest>();
  final _ready = Completer<_Link>();
  late Uint8List _sharedKey;
  bool _broken = false;

  /// The frames of the host in the clear.
  Stream<String> get frames => _clear.stream;

  Future<void> _start(List<int> roomKey, List<int> prologue) async {
    // Whoever sends waits for it; without anybody it is no error.
    _ready.future.ignore();
    final guest = await NoiseGuest.start(psk: roomKey, prologue: prologue);
    _started.complete(guest);
    _send('$_handshake${base64Encode(guest.hello)}');
  }

  void _fail() {
    if (_broken) return;
    _broken = true;
    if (!_ready.isCompleted) {
      _ready.completeError(StateError('The connection is not encrypted.'));
    }
    onDamaged();
  }

  /// The refusal in [frame] with our own words, or `null`.
  static String? _refusal(String frame) {
    if (frame.length > 4096 || !frame.startsWith('{')) return null;
    try {
      return switch (ServerMessage.decode(frame)) {
        ProtocolErrorMessage(:final code) when _plainRefusals.contains(code) =>
          ProtocolErrorMessage(
            code: code,
            message: roomCodeMessages[code] ?? 'Der Raum ist voll. Frag die Spielleitung, ob ein Gerät den Raum verlassen kann.',
          ).encode(),
        _ => null,
      };
    } on Object {
      return null;
    }
  }

  Future<void> _onFrame(dynamic frame) async {
    if (_broken || frame is! String) return;
    try {
      if (!_ready.isCompleted) {
        if (_refusal(frame) case final refusal?) {
          _clear.add(refusal);
          return;
        }
        if (!frame.startsWith(_handshake)) throw const DamagedDataException();
        final result = await (await _started.future).finish(
          base64Decode(frame.substring(_handshake.length)),
        );
        _sharedKey = result.payload;
        _ready.complete(_Link(result.session));
        return;
      }
      final link = await _ready.future;
      final dot = frame.indexOf('.');
      final (kind, text) = await link.open(
        dot < 0 ? frame : frame.substring(0, dot),
      );
      switch (kind) {
        case _text when dot < 0:
          _clear.add(text);
        case _spliced when dot > 0:
          final [number as int, tag as String, head as String, tail as String] =
              jsonDecode(text) as List<dynamic>;
          final shared = await SharedSeal.open(
            frame.substring(dot + 1),
            key: _sharedKey,
            number: number,
            tag: tag,
          );
          _clear.add('$head$shared$tail');
        default:
          throw const DamagedDataException();
      }
    } on Object {
      _fail();
    }
  }

  /// Encrypts and sends [text], in order; before the handshake is done it
  /// waits for it.
  void add(String text) => _sending.add(() async {
    try {
      _send(await (await _ready.future).seal(_text, text));
    } on Object {
      // The connection is gone or not trusted; nothing leaves unencrypted.
    }
  });

  /// Waits until everything given to [add] is sent, but never for long.
  Future<void> flush() async {
    if (!_ready.isCompleted || _broken) return;
    try {
      await _sending.add(() {}).timeout(const Duration(seconds: 1));
    } on Object {
      // The socket closes anyway.
    }
  }

  /// Stops listening to the socket.
  Future<void> cancel() => _subscription.cancel();
}
