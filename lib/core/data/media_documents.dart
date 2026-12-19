/// Library documents without media (#125): the index a repository writes is
/// the familiar JSON document, but every asset is only a reference (id and
/// type); the bytes go to the [MediaStore]. The first key marks the format,
/// so an old document with embedded Base64 media is told apart without
/// parsing hundreds of megabytes.
///
/// ```text
/// {"mediaStore":1, …the document as before, assets without "data"…}
/// ```
library;

import 'dart:convert';

import '../models/json.dart';
import '../models/media_attachment.dart';
import 'background.dart';
import 'media_store.dart';

/// Encoding and decoding of index documents.
abstract final class MediaDocuments {
  /// Key and version of the format marker.
  static const marker = 'mediaStore';
  static const version = 1;

  /// Whether [contents] is an index document (media in the store).
  static bool isIndex(String contents) => contents.startsWith('{"$marker":');

  /// The index document of [toJson] and the media it references.
  static ({String document, Map<String, MediaAsset> media}) encode(
    JsonMap Function() toJson,
  ) {
    final media = <String, MediaAsset>{};
    final json = MediaAsset.collectInto(
      (asset) => media[asset.id] = asset,
      toJson,
    );
    return (document: jsonEncode({marker: version, ...json}), media: media);
  }

  /// Ids of every asset referenced in the decoded JSON [value]: maps with a
  /// SHA-256 `id`, a `mimeType` and no `data`.
  static Set<String> referencedIds(Object? value) {
    final ids = <String>{};
    void walk(Object? value) {
      if (value is List) {
        value.forEach(walk);
      } else if (value is Map) {
        final id = value['id'];
        if (id is String &&
            value['mimeType'] is String &&
            value['data'] == null &&
            _sha.hasMatch(id)) {
          ids.add(id);
        }
        value.values.forEach(walk);
      }
    }

    walk(value);
    return ids;
  }

  static final _sha = RegExp(r'^[a-f0-9]{64}$');

  /// Reads the index [document] with the bytes of its media from [store]
  /// through [decode] (the document's usual decoder). With [onDemand] the
  /// bytes stay in the store until they are needed, where it can do that.
  static Future<T> decode<T>(
    String document,
    MediaStore store,
    T Function(String document) decode, {
    void Function(int done, int total)? onProgress,
    bool onDemand = false,
  }) async {
    final ids = referencedIds(jsonDecode(document));
    if (onDemand) {
      if (await store.sourcesOf(ids) case final sources?) {
        onProgress?.call(ids.length, ids.length);
        return MediaAsset.sourceFrom(
          (id) => sources[id],
          () => decode(document),
        );
      }
    }
    final bytes = await store.readAll(ids, onProgress: onProgress);
    return MediaAsset.provideFrom((id) => bytes[id], () => decode(document));
  }

  /// Decodes an old document with embedded media away from the UI.
  static Future<T> decodeLegacy<T>(
    String document,
    T Function(String document) decode,
  ) => runInBackground(() => decode(document));
}
