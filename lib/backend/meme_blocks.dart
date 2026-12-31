/// Brings the pictures of a Meme-Party to the server of an encrypted room
/// (#228): encrypts what the party needs next, uploads every picture once and
/// hands each device the keys for exactly the pictures in its own view.
library;

import 'dart:async';
import 'dart:typed_data';

import '../core/crypto/media_vault.dart';
import '../core/data/background.dart';
import '../core/engine/quiz_engine_bloc.dart';
import '../core/models/media_attachment.dart';
import '../core/models/meme.dart';
import '../core/models/meme_game.dart';
import '../core/net/block_protocol.dart';
import '../core/net/block_uploader.dart';
import '../core/net/meme_server_store.dart' show MemeServerStore;

/// The hub's view of the encrypted media of a room.
abstract interface class GuestMediaGrants {
  /// Brings the media of the running game to the server; [screens]: a TV is
  /// watching.
  void sync(QuizEngineBloc engine, {required bool screens});

  /// The grants for a device that sees [view], as far as the server has the
  /// media already.
  Iterable<BlockGrant> grantsFor(MemeState view);

  /// Something new reached the server.
  Stream<void> get changes;
}

/// Encrypts and uploads the pictures of the party.
final class MemeBlocks implements GuestMediaGrants {
  /// Reads pictures from [library] and sends them with [uploader].
  /// [onUnavailable] runs once when the server takes no more pictures;
  /// [onSkipped] for a single picture that is too large.
  MemeBlocks({
    required this.library,
    required this.uploader,
    required this.onUnavailable,
    required this.onSkipped,
    this.fixedSets,
    this.server,
  });

  /// The host's access to the fixed sets of a server (#228), for templates
  /// that are not in its library. Those on [server] itself are not uploaded:
  /// guests get the grants for the blocks that lie there already.
  final Future<MemeServerStore?> Function()? fixedSets;

  /// The server of the room.
  final Uri? server;

  /// The host's meme library.
  final Future<MemeLibrary> Function() library;

  /// The connection to the server.
  final BlockUploader uploader;

  /// See the constructor.
  final void Function(BlockRefusal reason) onUnavailable;

  /// See the constructor.
  final void Function(String name) onSkipped;

  /// Lives as long as the room, in memory only.
  final _vault = MediaVault.random();

  /// What the room has on the server, by asset id.
  final _grants = <String, BlockGrant>{};

  /// Grants for the server's fixed sets, by asset id.
  final _fixed = <String, BlockGrant>{};

  /// Being encrypted or uploaded: block id by asset id.
  final _underWay = <String, String>{};
  final _skipped = <String>{};
  Set<String> _needed = const {};
  bool _unavailable = false;
  bool _closed = false;
  final _changes = StreamController<void>.broadcast();

  @override
  Stream<void> get changes => _changes.stream;

  @override
  Iterable<BlockGrant> grantsFor(MemeState view) sync* {
    for (final id in memesInView(view)) {
      if (_grants[id] ?? _fixed[id] case final grant?) yield grant;
      if (view.templates[id]?.poster case final poster?) {
        if (_grants[poster.id] ?? _fixed[poster.id] case final grant?) {
          yield grant;
        }
      }
    }
  }

  @override
  void sync(QuizEngineBloc engine, {required bool screens}) {
    final meme = engine.state.game.meme;
    if (_closed || _unavailable || meme == null || !meme.streamed) return;
    final wanted = memesToUpload(
      meme,
      engine.state.game.players.keys,
      screens: screens,
    );
    _needed = {...wanted.now, ...wanted.ahead};
    for (final id in wanted.now) {
      unawaited(_provide(meme, id, urgent: true));
    }
    for (final id in wanted.ahead) {
      unawaited(_provide(meme, id, urgent: false));
    }
  }

  Future<void> _provide(
    MemeState meme,
    String id, {
    required bool urgent,
  }) async {
    final template = meme.templates[id];
    if (template == null) return;
    final parts = [id, ?template.poster?.id];
    if (urgent) {
      for (final part in parts) {
        if (_underWay[part] case final block?) uploader.hurry(block);
      }
    }
    if (parts.every(
      (part) =>
          _grants.containsKey(part) ||
          _fixed.containsKey(part) ||
          _skipped.contains(part) ||
          _underWay.containsKey(part),
    )) {
      return;
    }
    final MemeImage? image;
    try {
      image = (await library()).images[id];
    } on Object {
      return;
    }
    if (_closed) return;
    MemeServerStore? fixed;
    if (image == null) {
      try {
        fixed = await fixedSets?.call();
      } on Object {
        fixed = null;
      }
      if (fixed == null || _closed) return;
      if (await _grantFixed(fixed, template)) return;
    }
    final source = image ?? template;
    for (final asset in [source.asset, ?source.poster]) {
      await _upload(asset, source.name, urgent: urgent, fixed: fixed);
    }
  }

  /// Whether the pictures of [template] lie on the server of the room already.
  Future<bool> _grantFixed(MemeServerStore fixed, MemeImage template) async {
    final server = this.server;
    if (server == null) return false;
    final grants = [
      for (final asset in [template.asset, ?template.poster])
        ?await fixed.grantOf(asset, server),
    ];
    if (grants.isEmpty || _closed) return grants.isNotEmpty;
    for (final grant in grants) {
      _fixed[grant.assetId] = grant;
    }
    _changes.add(null);
    return true;
  }

  Future<void> _upload(
    MediaAsset asset,
    String name, {
    required bool urgent,
    MemeServerStore? fixed,
    bool retried = false,
  }) async {
    if (_grants.containsKey(asset.id) ||
        _skipped.contains(asset.id) ||
        _underWay.containsKey(asset.id)) {
      return;
    }
    final block = _underWay[asset.id] = MediaVault.newBlockId();
    BlockRefusal? refusal;
    try {
      final grant = await _vault.grant(
        blockId: block,
        assetId: asset.id,
        mimeType: asset.mimeType,
      );
      refusal = await uploader.upload(grant.blockId, () async {
        // Read when its turn comes; the library keeps no pictures in memory.
        final bytes = asset.bytes ?? await fixed?.asset(asset.id);
        if (bytes == null) throw StateError('The picture is gone.');
        return _seal(grant, bytes);
      }, urgent: urgent);
      if (_closed) return;
      if (refusal == null) {
        _grants[asset.id] = grant;
        _changes.add(null);
        return;
      }
    } finally {
      _underWay.remove(asset.id);
    }
    switch (refusal) {
      case BlockRefusal.tooLarge:
        _skipped.add(asset.id);
        onSkipped(name);
      case BlockRefusal.roomFull when !retried && _makeRoom():
        await _upload(asset, name, urgent: urgent, fixed: fixed, retried: true);
      case BlockRefusal.unavailable when !_closed && !uploader.isClosed:
        // The host could not read its own file.
        _skipped.add(asset.id);
        onSkipped(name);
      case BlockRefusal.roomFull ||
          BlockRefusal.serverFull ||
          BlockRefusal.unavailable:
        if (_unavailable || _closed) return;
        _unavailable = true;
        onUnavailable(refusal);
    }
  }

  /// Takes pictures nobody needs any more off the server.
  bool _makeRoom() {
    final old = [
      for (final id in _grants.keys)
        if (!_needed.contains(id)) id,
    ];
    if (old.isEmpty) return false;
    uploader.delete([for (final id in old) _grants.remove(id)!.blockId]);
    return true;
  }

  /// Ends everything; the keys are gone with it.
  void close() {
    if (_closed) return;
    _closed = true;
    uploader.close();
    _grants.clear();
    _fixed.clear();
    unawaited(_changes.close());
  }
}

Future<Uint8List> _seal(BlockGrant grant, Uint8List bytes) =>
    runInBackground(() => MediaVault.sealFor(grant, bytes));

/// The templates a device with the game [view] may open: those of its own
/// view and every one already played. The same rule as [MemeState.mayStream]
/// and [MemeState.mayShowOnTv], asked of the snapshot the device gets.
Set<String> memesInView(MemeState view) => {
  ...view.templates.keys,
  for (final round in view.history)
    for (final result in round) result.entry.imageId,
}..remove('');

/// What must be on the server for [players]: `now` for what is on a screen,
/// `ahead` for what comes next. Devices that hold every set need nothing;
/// one that has not said yet what it holds only gets what it shows.
({List<String> now, List<String> ahead}) memesToUpload(
  MemeState meme,
  Iterable<String> players, {
  required bool screens,
}) {
  final now = <String>{};
  final ahead = <String>{};
  final lacking = [
    for (final player in players)
      if (meme.missingSets[player]?.isNotEmpty ?? true) player,
  ];
  if (lacking.isEmpty && !screens) return (now: const [], ahead: const []);
  switch (meme.phase) {
    case MemePhase.writing:
      for (final player in lacking) {
        now.add(meme.assignments[player] ?? '');
      }
    case MemePhase.voting:
      now.add(meme.entries[meme.currentAuthorId]?.imageId ?? '');
    case MemePhase.roundResult || MemePhase.finished:
      now.addAll([for (final result in meme.results) result.entry.imageId]);
    // All of them: the vote shows them side by side.
    case MemePhase.finaleShow || MemePhase.finaleVote || MemePhase.finaleResult:
      now.addAll([for (final result in meme.finaleMemes) result.entry.imageId]);
    case MemePhase.lobby:
      break;
  }
  // The rest of the vote is the same for everybody, TVs included.
  if (meme.phase == MemePhase.voting) {
    for (
      var i = meme.votingIndex + 1;
      i < meme.votingOrder.length &&
          i <= meme.votingIndex + MemeState.prefetchAhead;
      i++
    ) {
      ahead.add(meme.entries[meme.votingOrder[i]]?.imageId ?? '');
    }
  }
  // One after the other for all players, so nobody waits for the third
  // candidate of somebody else.
  final queues = [
    for (final player in lacking)
      if (meme.missingSets.containsKey(player)) meme.prefetchFor(player),
  ];
  for (var i = 0; i <= MemeState.prefetchAhead * 2 + 1; i++) {
    for (final queue in queues) {
      if (i < queue.length) ahead.add(queue[i]);
    }
  }
  // Rounds played, for whoever comes late.
  for (final round in meme.history) {
    for (final result in round) {
      ahead.add(result.entry.imageId);
    }
  }
  now.remove('');
  ahead
    ..remove('')
    ..removeAll(now);
  return (now: [...now], ahead: [...ahead]);
}
