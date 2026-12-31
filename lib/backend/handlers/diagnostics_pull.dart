/// Fetches the technical logs of the devices for the host (#227).
///
/// The host asks and the device answers with one piece, so nobody can flood
/// it. A few devices at a time, and nothing while somebody may answer, buzz
/// or write.
library;

import 'dart:async';

import '../../core/diagnostics/diagnostic_log.dart';
import '../../core/diagnostics/diagnostics_collector.dart';
import '../../core/models/game_state.dart';
import '../../core/protocol/messages.dart';
import '../../core/sync/clock.dart';

/// A connected device that keeps a log.
final class _Guest {
  _Guest(this.device, this.logId, this.send);

  final DiagnosticDevice device;

  /// `null` for an older app.
  final String? logId;
  final void Function(ServerMessage) send;

  /// Pieces taken since the last request.
  int pieces = 0;
  Timer? patience;

  bool get canAnswer => logId != null && !device.isHostDevice;
}

/// One per hub.
class DiagnosticsPull {
  /// Creates the puller for [collector]; [game] is the game on stage.
  DiagnosticsPull({
    required this.collector,
    required this.game,
    required this.now,
    this.retryAfter = const Duration(milliseconds: 500),
    this.answerTime = const Duration(seconds: 10),
  }) : _toldCollect = collector.enabled {
    _changes = collector.changes.listen((_) => _tellCollect());
    _requests = collector.requests.listen((_) => _guests.values.forEach(_ask));
  }

  final DiagnosticsCollector collector;
  final GameState Function() game;
  final NowMicros now;

  /// How long to wait while answers or buzzers are open.
  final Duration retryAfter;

  /// How long a device may take for one piece.
  final Duration answerTime;

  /// Devices that send at the same time.
  static const atOnce = 4;

  /// Most pieces of one request.
  static const maxPieces = 60;

  final Map<String, _Guest> _guests = {};
  final List<_Guest> _waiting = [];
  final Set<_Guest> _sending = {};
  late final StreamSubscription<void> _changes;
  late final StreamSubscription<void> _requests;
  Timer? _retry;
  bool _toldCollect;
  bool _over = false;
  String? _phase;

  /// A device entered on the socket [connectionId].
  void entered(
    String connectionId,
    String deviceId,
    DiagnosticRole role, {
    required String? logId,
    required void Function(ServerMessage) send,
    String? name,
  }) {
    final (:device, :returning) = collector.connected(
      deviceId,
      role,
      logId: logId,
      name: name,
    );
    final guest = _guests[connectionId] = _Guest(device, logId, send);
    if (!guest.canAnswer) return;
    send(DiagnosticsMessage(collect: collector.enabled));
    // What happened while the device was away is worth having right away.
    if (returning) _ask(guest);
  }

  /// The socket [connectionId] is gone.
  void left(String connectionId) {
    final guest = _guests.remove(connectionId);
    if (guest == null) return;
    _drop(guest);
    // Its device may be back on another socket already.
    if (_guests.values.any((other) => other.device == guest.device)) return;
    collector.disconnected(guest.device);
    _pump();
  }

  void _drop(_Guest guest) {
    guest.patience?.cancel();
    _waiting.remove(guest);
    _sending.remove(guest);
  }

  void _tellCollect() {
    if (collector.enabled == _toldCollect) return;
    _toldCollect = collector.enabled;
    for (final guest in _guests.values) {
      if (!guest.canAnswer) continue;
      guest.send(DiagnosticsMessage(collect: _toldCollect));
      if (_toldCollect) continue;
      _drop(guest);
      guest.device.asked = false;
    }
  }

  void _ask(_Guest guest) {
    if (!collector.enabled || !guest.canAnswer) return;
    if (_waiting.contains(guest) || _sending.contains(guest)) return;
    guest.pieces = 0;
    _waiting.add(guest);
    collector.asking(guest.device);
    _pump();
  }

  void _pump() {
    if (_waiting.isEmpty || _sending.length >= atOnce) return;
    if (!diagnosticsMayTravel(game(), now())) {
      _retry ??= Timer(retryAfter, () {
        _retry = null;
        _pump();
      });
      return;
    }
    while (_waiting.isNotEmpty && _sending.length < atOnce) {
      final guest = _waiting.removeAt(0);
      _sending.add(guest);
      guest.patience = Timer(answerTime, () {
        _sending.remove(guest);
        collector.gaveUp(guest.device);
        _pump();
      });
      guest.send(
        DiagnosticsMessage(
          collect: true,
          after: guest.device.logs[guest.logId]?.lastSeq ?? 0,
        ),
      );
    }
  }

  /// A piece arrived. Whatever nobody asked for is ignored.
  void receive(String connectionId, DiagnosticsChunkMessage piece) {
    final guest = _guests[connectionId];
    if (guest == null || guest.logId != piece.logId) return;
    if (!_sending.remove(guest)) return;
    guest.patience?.cancel();
    final goesOn = collector.receive(
      guest.device,
      piece.logId,
      entries: piece.entries,
      more: piece.more,
      app: piece.app,
      platform: piece.platform,
      dropped: piece.dropped,
    );
    if (goesOn) {
      if (++guest.pieces < maxPieces) {
        _waiting.insert(0, guest);
      } else {
        collector.gaveUp(guest.device);
      }
    }
    _pump();
  }

  /// Notes the phases of [game]; its end asks every device for its log.
  void gameChanged(GameState game) {
    final phase = describePhase(game);
    if (phase != _phase) {
      _phase = phase;
      collector.hostLog.add(DiagnosticKind.phase, phase);
    }
    if (game.isOver && !_over) collector.collect();
    _over = game.isOver;
  }

  void dispose() {
    unawaited(_changes.cancel());
    unawaited(_requests.cancel());
    _retry?.cancel();
    for (final guest in _guests.values.toList()) {
      _drop(guest);
      collector.disconnected(guest.device);
    }
    _guests.clear();
  }
}
