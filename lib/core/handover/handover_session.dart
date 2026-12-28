/// Handing a quiz or meme sets to another device in the LAN (#176): one
/// offer, one random token, one receiver. Pure rules; the server around it
/// is `backend/handover/`, the receiving side `handover_client.dart`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import '../models/display_name.dart';
import '../models/json.dart';

/// What is handed over; the bytes are the same file an export writes.
enum HandoverKind {
  /// A `*.quizmo.json` file.
  quiz,

  /// A `*.quizmo-memes.zip` file (a Meme-Party with its sets, or sets).
  memes,

  /// The document of a whole library (#222); the receiver fetches the media it
  /// lacks one by one afterwards. From app to app only.
  library,
}

/// What the receiver sees before anything is transferred.
final class HandoverOffer {
  const HandoverOffer({
    required this.title,
    required this.kind,
    required this.items,
    required this.bytes,
    required this.sha256,
    this.mediaBytes = 0,
  });

  factory HandoverOffer.fromJson(JsonMap json) => HandoverOffer(
    title: json.readString('title'),
    kind:
        HandoverKind.values
            .where((kind) => kind.name == json.readString('kind'))
            .firstOrNull ??
        (throw const JsonContractException('Unknown handover.')),
    items: json.readInt('items'),
    bytes: json.readInt('bytes'),
    sha256: json.readString('sha256'),
    mediaBytes: json.readIntOrNull('mediaBytes') ?? 0,
  );

  final String title;
  final HandoverKind kind;

  /// Questions of a quiz, pictures of meme sets.
  final int items;

  /// Size of the file.
  final int bytes;
  final String sha256;

  /// Size of the media of a library beside the file; the receiver fetches
  /// only what it lacks.
  final int mediaBytes;

  JsonMap toJson() => {
    'title': title,
    'kind': kind.name,
    'items': items,
    'bytes': bytes,
    'sha256': sha256,
    if (mediaBytes > 0) 'mediaBytes': mediaBytes,
  };
}

/// Where a handover stands.
enum HandoverPhase {
  /// The link waits for its one receiver.
  open,

  /// A device asked; the sender decides.
  asked,

  /// Allowed: the file is on its way.
  sending,

  /// The receiver has the whole file.
  done,

  /// The sender said no.
  denied,

  /// Ended by either side.
  cancelled,

  /// Nobody came in time.
  expired;

  /// Whether the link is dead.
  bool get isOver => index >= done.index;
}

/// The sender's side of one handover.
final class HandoverSession {
  /// Creates the session; the link works until [lifetime] is over, unless a
  /// transfer is allowed by then.
  HandoverSession(
    this.offer, {
    String? token,
    DateTime Function() now = DateTime.now,
    this.lifetime = const Duration(minutes: 10),
  }) : token = token ?? newHandoverToken(),
       _now = now {
    _end = now().add(lifetime);
  }

  final HandoverOffer offer;

  /// Random, in the link only; worthless once the session is over.
  final String token;
  final Duration lifetime;
  final DateTime Function() _now;
  late final DateTime _end;

  final _changes = StreamController<HandoverPhase>.broadcast();

  /// Every change of [phase] and every transferred piece.
  Stream<HandoverPhase> get changes => _changes.stream;

  HandoverPhase _phase = HandoverPhase.open;

  /// The phase right now; looks at the clock.
  HandoverPhase get phase {
    if ((_phase == HandoverPhase.open || _phase == HandoverPhase.asked) &&
        !_now().isBefore(_end)) {
      _set(HandoverPhase.expired);
    }
    return _phase;
  }

  /// Name of the device that asked.
  String? device;
  String? _receiver;

  /// Bytes handed out so far.
  int sent = 0;

  void _set(HandoverPhase phase) {
    _phase = phase;
    if (!_changes.isClosed) _changes.add(phase);
  }

  /// Whether [token] opens this session.
  bool opens(String token) => _same(token, this.token) && !phase.isOver;

  /// The first device that asks gets a key of its own, everybody after it
  /// `null`: the link works once.
  String? ask(String deviceName) {
    if (phase != HandoverPhase.open) return null;
    final name = cleanDisplayName(deviceName);
    device = displayNameProblem(name) == null ? name : '?';
    _receiver = newHandoverToken();
    _set(HandoverPhase.asked);
    return _receiver;
  }

  /// The sender's answer to the device that asked.
  void decide({required bool allow}) {
    if (phase != HandoverPhase.asked) return;
    _set(allow ? HandoverPhase.sending : HandoverPhase.denied);
  }

  /// Whether [receiver] is the device that asked.
  bool isReceiver(String? receiver) =>
      receiver != null && _receiver != null && _same(receiver, _receiver!);

  /// Counts a piece that ends at [end].
  void pieceSent(int end) {
    if (_phase != HandoverPhase.sending) return;
    sent = max(sent, end);
    _set(HandoverPhase.sending);
  }

  /// Bytes of single media handed out so far (a library).
  int mediaSent = 0;

  /// Counts [bytes] of a medium.
  void mediumSent(int bytes) {
    if (_phase != HandoverPhase.sending) return;
    mediaSent += bytes;
    _set(HandoverPhase.sending);
  }

  /// The receiver has everything ([ok]) or gave up.
  void finish({required bool ok}) {
    if (phase.isOver) return;
    _set(
      ok && _phase == HandoverPhase.sending
          ? HandoverPhase.done
          : HandoverPhase.cancelled,
    );
  }

  /// The sender ends it.
  void cancel() => finish(ok: false);

  /// Frees the stream.
  Future<void> close() async {
    cancel();
    await _changes.close();
  }
}

/// 128 random bits as hex.
String newHandoverToken() => [
  for (var i = 0; i < 16; i++)
    Random.secure().nextInt(256).toRadixString(16).padLeft(2, '0'),
].join();

/// Compares without telling by its duration where the difference is.
bool _same(String a, String b) {
  final (x, y) = (utf8.encode(a), utf8.encode(b));
  if (x.length != y.length) return false;
  var difference = 0;
  for (var i = 0; i < x.length; i++) {
    difference |= x[i] ^ y[i];
  }
  return difference == 0;
}

/// The link for [base] and [token]: the web app of the sender opens it, the
/// Quizmo app takes it too.
Uri handoverLinkFor(Uri base, String token) => base.replace(
  path: '/',
  queryParameters: {'view': 'handover', 'handover': token},
);

/// The token of a handover link, or `null`.
String? handoverTokenOf(Uri uri) {
  final token = uri.queryParameters['view'] == 'handover'
      ? uri.queryParameters['handover']
      : null;
  return token != null && RegExp(r'^[0-9a-f]{32}$').hasMatch(token)
      ? token
      : null;
}

/// `quizmo://handover?link=…`: opens the installed app with [link].
Uri handoverAppLink(Uri link) => Uri(
  scheme: 'quizmo',
  host: 'handover',
  queryParameters: {'link': link.toString()},
);

/// The handover link in [text] (typed, pasted or an app link), or `null`
/// when it is none or does not lead into the local network.
Uri? parseHandoverLink(String text) {
  var uri = Uri.tryParse(text.trim());
  if (uri != null && uri.scheme == 'quizmo') {
    if (uri.host != 'handover') return null;
    uri = Uri.tryParse(uri.queryParameters['link'] ?? '');
  }
  if (uri == null ||
      uri.scheme != 'http' ||
      uri.userInfo.isNotEmpty ||
      !isLocalNetworkHost(uri.host) ||
      handoverTokenOf(uri) == null) {
    return null;
  }
  return uri;
}

/// Whether [host] is this device or a private IPv4 address. Handovers never
/// cross the internet.
bool isLocalNetworkHost(String host) {
  if (host == 'localhost') return true;
  final parts = host.split('.');
  if (parts.length != 4) return false;
  final octets = [for (final part in parts) int.tryParse(part) ?? -1];
  if (octets.any((octet) => octet < 0 || octet > 255)) return false;
  return switch (octets) {
    [10 || 127, ...] => true,
    [192, 168, ...] => true,
    [172, final b, ...] => b >= 16 && b <= 31,
    [169, 254, ...] => true,
    // Carrier grade NAT, used by some hotspots and VPNs at home.
    [100, final b, ...] => b >= 64 && b <= 127,
    _ => false,
  };
}
