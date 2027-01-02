/// The fixed meme sets of a server (#116, encrypted since #228): the catalog
/// of the sets, the templates of one set without bytes, and single pictures
/// by id. Only an installed app with their key reads them
/// (`sealed_meme_store.dart`); everybody else gets single pictures from the
/// host of a party.
library;

import 'dart:typed_data';

import 'package:equatable/equatable.dart';

import '../crypto/media_vault.dart';
import '../models/json.dart';
import '../models/media_attachment.dart';
import '../models/meme.dart';
import '../models/meme_game.dart';
import '../models/quiz_format.dart';

/// A set in the server's catalog.
final class MemeServerSetInfo extends Equatable {
  /// Creates the entry.
  const MemeServerSetInfo({
    required this.id,
    required this.versionId,
    required this.name,
    required this.count,
    this.hash = '',
  });

  final String id;
  final String versionId;
  final String name;

  /// Number of templates in the set.
  final int count;

  /// Changes with everything in the set, also with text boxes, which give it
  /// no new version (#260).
  final String hash;

  /// The reference a quiz stores for this set.
  MemeSetRef get ref => MemeSetRef(id: id, versionId: versionId, name: name);

  @override
  List<Object?> get props => [id, versionId, name, count, hash];
}

/// The templates of one server set, without picture bytes.
final class MemeServerSet {
  /// Creates the set.
  const MemeServerSet({
    required this.id,
    required this.versionId,
    required this.name,
    required this.images,
  });

  /// Restores a set from [json]. A template the app cannot read (a newer
  /// format, a broken entry) is left out instead of failing the whole set.
  factory MemeServerSet.fromJson(JsonMap json) {
    final images = json['images'];
    if (images is! List<Object?>) {
      throw const JsonContractException('"images" muss eine Liste sein.');
    }
    final templates = <MemeImage>[];
    final seen = <String>{};
    for (final entry in images) {
      try {
        final image = MemeImage.fromJson(entry as JsonMap).withoutData();
        if (seen.add(image.id)) templates.add(image);
      } on Object {
        continue;
      }
    }
    return MemeServerSet(
      id: json.readString('id'),
      versionId: json.readString('versionId'),
      name: json.readString('name'),
      images: templates,
    );
  }

  final String id;
  final String versionId;
  final String name;

  /// The templates in the order of the set, metadata only.
  final List<MemeImage> images;

  /// The reference a quiz stores for this set.
  MemeSetRef get ref => MemeSetRef(id: id, versionId: versionId, name: name);
}

/// The server's meme store could not answer (unreachable, not found, an
/// answer the app does not understand).
final class MemeServerException implements Exception {
  /// Creates the failure.
  const MemeServerException(this.message, {this.statusCode});

  final String message;

  /// HTTP status of the answer, `null` when there was none.
  final int? statusCode;

  @override
  String toString() => 'MemeServerException: $message';
}

/// Read access to the meme sets of a server.
abstract interface class MemeServerStore {
  /// The sets the server offers; empty when it has none.
  Future<List<MemeServerSetInfo>> catalog();

  /// The templates of the set [setId] without bytes.
  Future<MemeServerSet> loadSet(String setId);

  /// The bytes of the picture, video or poster [assetId] (a SHA-256 in hex).
  /// Kept in memory for a while; requests under way are shared.
  Future<Uint8List> asset(String assetId);

  /// The bytes of [assetId] when they are in memory already.
  Uint8List? cachedAsset(String assetId);

  /// What a guest in an encrypted room on [server] needs to load [asset] of a
  /// fixed set there itself; `null` when these sets are on another server.
  Future<BlockGrant?> grantOf(MediaAsset asset, Uri server);
}

/// Whether the set [ref] of a quiz is played from the server, given the
/// version the server's catalog lists for its id ([serverVersionId], `null`
/// when the server does not have the set).
///
/// A quiz stores no "this is a server set" mark (no schema change); the host
/// decides here when hosting. The server wins when it has exactly the
/// version the quiz names, because then no device needs the set (devices
/// that hold the pictures anyway still use their own copy). It also wins
/// when this device cannot play the named version itself: the quiz then
/// follows the server's current version, as local quizzes follow local
/// sets. Only a set this device holds in the named version while the server
/// has another one stays local.
bool memeSetPlaysFromServer(
  MemeSetRef ref,
  MemeLibrary library,
  String? serverVersionId,
) =>
    serverVersionId != null &&
    (serverVersionId == ref.versionId || !library.has(ref));

/// The lobby state of a Meme-Party with [format]: the templates of local
/// sets from [library], the templates of server sets from [serverSets] (by
/// set id, loaded when hosting starts), and which sets are server sets
/// ([memeSetPlaysFromServer]). A template that is in both keeps the boxes of
/// this device's library.
MemeState memePartyState(
  MemeFormat format,
  MemeLibrary library, {
  Map<String, MemeServerSet> serverSets = const {},
}) {
  final templates = <String, MemeImage>{};
  final fromServer = <MemeSetRef>[];
  final setSizes = <String, int>{};
  for (final ref in format.sets) {
    final before = templates.length;
    final server = serverSets[ref.id];
    if (server != null &&
        memeSetPlaysFromServer(ref, library, server.versionId)) {
      fromServer.add(server.ref);
      for (final image in server.images) {
        templates.putIfAbsent(
          image.id,
          () => library.images[image.id] ?? image,
        );
      }
    } else if (library.sets[ref.id] case final set?) {
      for (final image in library.imagesOf(set)) {
        templates[image.id] = image;
      }
    }
    setSizes[ref.id] = templates.length - before;
  }
  return MemeState.start(
    format,
    templates.values,
    serverSets: fromServer,
    setSizes: setSizes,
  );
}
