import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:equatable/equatable.dart';

import 'json.dart';
import 'media_aspect.dart';

/// Default upload limit for one media file in the quiz editor.
///
/// Only the editor enforces it (see the "unlimited media" advanced setting);
/// stored quizzes, imports and downloads accept assets of any size since quiz
/// schema 11.
const maxMediaBytes = 20 * 1024 * 1024;

/// Largest slice of one asset a relay round trip carries (Base64 adds a third,
/// staying below the relay's 28 MiB body limit).
const mediaChunkBytes = 16 * 1024 * 1024;

/// Receives every asset with bytes that is serialized inside
/// [MediaAsset.collectInto] instead of putting its bytes into the JSON
/// (#125).
typedef MediaCollector = void Function(MediaAsset asset);

/// Supplies the bytes of assets that come without `data` inside
/// [MediaAsset.provideFrom]; `null` keeps the asset a reference.
typedef MediaProvider = Uint8List? Function(String id);

/// Bytes of an asset that stay on the device's storage until somebody looks
/// (large meme libraries do not fit into a phone's memory). Implementations
/// are plain data, so they may travel to a background isolate.
abstract interface class MediaSource {
  /// The bytes, at most the first [max]; `null` when they are gone.
  Uint8List? readSync({int? max});

  /// How many bytes there are, without reading them; `null` when they are
  /// gone.
  int? lengthSync();
}

/// Supplies the source of assets that come without `data` inside
/// [MediaAsset.sourceFrom].
typedef MediaSourceProvider = MediaSource? Function(String id);

final class MediaAsset extends Equatable {
  const MediaAsset({
    required this.id,
    required this.mimeType,
    String? data,
    this.sentAspectRatio,
  }) : _data = data,
       _raw = null,
       source = null;

  /// An asset holding its raw [bytes] (from the media store, #125): no Base64
  /// copy exists until [data] is asked for.
  const MediaAsset.raw({
    required this.id,
    required this.mimeType,
    required Uint8List bytes,
    this.sentAspectRatio,
  }) : _data = null,
       _raw = bytes,
       source = null;

  /// An asset whose bytes are read from [source] whenever they are needed and
  /// kept only as long as somebody uses them.
  const MediaAsset.stored({
    required this.id,
    required this.mimeType,
    required MediaSource this.source,
    this.sentAspectRatio,
  }) : _data = null,
       _raw = null;

  final String id;
  final String mimeType;
  final String? _data;
  final Uint8List? _raw;

  /// Where the bytes are, when they are not in memory.
  final MediaSource? source;

  /// The bytes as Base64 (files, the wire). Encoded once per asset that
  /// holds raw bytes.
  String? get data {
    if (source != null) {
      // Never kept: the point of a source is that nothing stays in memory.
      final bytes = this.bytes;
      return bytes == null ? null : base64Encode(bytes);
    }
    final raw = _raw;
    if (raw == null) return _data;
    return _encoded[this] ??= base64Encode(raw);
  }

  /// Whether the bytes are at hand (not just a reference).
  bool get hasData => _raw != null || _data != null || source != null;

  /// The decoded [data]. Decoded once per asset and kept as long as the asset
  /// lives: views ask on every rebuild, and a new list each time made
  /// pictures decode again and again (`MemoryImage` compares bytes by
  /// identity). Treat the list as read-only.
  Uint8List? get bytes {
    final raw = _raw;
    if (raw != null) return raw;
    if (source case final source?) {
      final held = _read[this]?.target;
      if (held != null) return held;
      final bytes = source.readSync();
      if (bytes != null) _read[this] = WeakReference(bytes);
      return bytes;
    }
    final data = _data;
    if (data == null) return null;
    return _decoded[this] ??= base64Decode(data);
  }

  static final _decoded = Expando<Uint8List>('MediaAsset.bytes');
  static final _encoded = Expando<String>('MediaAsset.data');

  /// Bytes read from a [source]: the same list for everybody who looks at the
  /// same time, gone when nobody does.
  static final _read = Expando<WeakReference<Uint8List>>('MediaAsset.read');

  static const _collectorKey = #quizmoMediaCollector;
  static const _providerKey = #quizmoMediaProvider;
  static const _sourceKey = #quizmoMediaSource;
  static const _assetsKey = #quizmoMediaAssets;

  /// Runs [encode]; every asset serialized meanwhile hands its bytes to
  /// [collector] and is written as a reference (id, type) only. The local
  /// libraries keep their documents small this way (#125).
  static R collectInto<R>(MediaCollector collector, R Function() encode) =>
      runZoned(encode, zoneValues: {_collectorKey: collector});

  /// Runs [encode] without the bytes of any asset. In the apps they stay in
  /// files: whoever throws them away afterwards has read and encoded every
  /// file for nothing, in one piece on the main thread (#258).
  static R withoutData<R>(R Function() encode) => collectInto((_) {}, encode);

  /// Runs [copy], which writes something to JSON and reads it again; its
  /// assets are handed over as they are instead of being read, encoded,
  /// decoded and hashed once more.
  static R handingOver<R>(R Function() copy) {
    final assets = <String, MediaAsset>{};
    return runZoned(
      copy,
      zoneValues: {
        _collectorKey: (MediaAsset asset) {
          assets[asset.id] = asset;
        },
        _assetsKey: assets,
      },
    );
  }

  /// Runs [decode]; every asset read meanwhile without `data` asks
  /// [provider] for its bytes. Bytes from the provider are trusted (the
  /// content-addressed media store), so they are not hashed again.
  static R provideFrom<R>(MediaProvider provider, R Function() decode) =>
      runZoned(decode, zoneValues: {_providerKey: provider});

  /// Like [provideFrom], but the bytes stay where [provider] points to.
  static R sourceFrom<R>(MediaSourceProvider provider, R Function() decode) =>
      runZoned(decode, zoneValues: {_sourceKey: provider});

  String get route => '/api/media/$id';

  /// Aspect ratio sent by the host along with a reference without bytes.
  final double? sentAspectRatio;

  static final Map<String, double?> _aspectRatios = {};

  /// Width divided by height of a picture or video, if it is known.
  double? get aspectRatio =>
      sentAspectRatio ??
      (!hasData
          ? null
          : _aspectRatios.putIfAbsent(
              id,
              () => mimeType.startsWith('audio/')
                  ? null
                  : _ratioOfHead() ??
                        switch (bytes) {
                          final bytes? => mediaAspectRatio(bytes, mimeType),
                          null => null,
                        },
            ));

  /// The size stands at the beginning of nearly every file: no need to read
  /// megabytes for it.
  double? _ratioOfHead() => switch (source?.readSync(max: 64 * 1024)) {
    final head? => mediaAspectRatio(head, mimeType),
    null => null,
  };

  factory MediaAsset.upload(Uint8List bytes, String extension) {
    if (bytes.isEmpty) {
      throw const JsonContractException('Leere Mediendatei.');
    }
    final mime = switch (extension.toLowerCase()) {
      'png' => 'image/png',
      'jpg' || 'jpeg' => 'image/jpeg',
      'webp' => 'image/webp',
      'gif' => 'image/gif',
      'svg' => 'image/svg+xml',
      'mp3' => 'audio/mpeg',
      'wav' => 'audio/wav',
      'ogg' => 'audio/ogg',
      'mp4' => 'video/mp4',
      _ => throw const JsonContractException(
        'Nicht unterstütztes Dateiformat.',
      ),
    };
    // Raw bytes, hashed once: no Base64 copy and no second hash. A large
    // meme archive holds thousands of pictures, and the copies used to cost
    // several times its size in memory (an Android import ran out of it).
    if (!_signatureFits(bytes, mime)) {
      throw const JsonContractException(
        'Dateiinhalt passt nicht zum Medienformat oder enthält unsicheres SVG.',
      );
    }
    return MediaAsset.raw(
      id: sha256.convert(bytes).toString(),
      mimeType: mime,
      bytes: bytes,
    );
  }

  factory MediaAsset.fromJson(JsonMap json) {
    final id = json.readString('id');
    final mimeType = json.readString('mimeType');
    final data = json.readStringOrNull('data');
    final ratio = switch (json['aspectRatio']) {
      final num ratio when ratio.isFinite && ratio > 0 => ratio.toDouble(),
      _ => null,
    };
    if (data == null) {
      final assets = Zone.current[_assetsKey] as Map<String, MediaAsset>?;
      if (assets?[id] case final asset? when asset.mimeType == mimeType) {
        return asset;
      }
      final sources = Zone.current[_sourceKey] as MediaSourceProvider?;
      if (sources?.call(id) case final source?) {
        final asset = MediaAsset.stored(
          id: id,
          mimeType: mimeType,
          source: source,
          sentAspectRatio: ratio,
        );
        asset._validateReference();
        return asset;
      }
      final provider = Zone.current[_providerKey] as MediaProvider?;
      if (provider?.call(id) case final bytes?) {
        final asset = MediaAsset.raw(
          id: id,
          mimeType: mimeType,
          bytes: bytes,
          sentAspectRatio: ratio,
        );
        asset._validateReference();
        return asset;
      }
    }
    final asset = MediaAsset(
      id: id,
      mimeType: mimeType,
      data: data,
      sentAspectRatio: ratio,
    );
    asset.validate();
    return asset;
  }

  void _validateReference() {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id)) {
      throw const JsonContractException('Ungültiges Medien-Asset.');
    }
  }

  void validate() {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) ||
        !const {
          'image/png',
          'image/jpeg',
          'image/webp',
          'image/gif',
          'image/svg+xml',
          'audio/mpeg',
          'audio/wav',
          'audio/ogg',
          'video/mp4',
        }.contains(mimeType)) {
      throw const JsonContractException('Ungültiges Medien-Asset.');
    }
    if (!hasData) return;
    final decoded = bytes!;
    if (decoded.isEmpty || sha256.convert(decoded).toString() != id) {
      throw const JsonContractException('Beschädigtes Medien-Asset.');
    }
    final valid = _signatureFits(decoded, mimeType);
    if (!valid) {
      throw const JsonContractException(
        'Dateiinhalt passt nicht zum Medienformat oder enthält unsicheres SVG.',
      );
    }
  }

  /// Whether [decoded] starts like a file of [mimeType].
  static bool _signatureFits(Uint8List decoded, String mimeType) {
    bool starts(List<int> signature) =>
        decoded.length >= signature.length &&
        signature.indexed.every((e) => decoded[e.$1] == e.$2);
    String chunk(int start, int end) => decoded.length < end
        ? ''
        : String.fromCharCodes(decoded.sublist(start, end));
    return switch (mimeType) {
      'image/png' => starts([137, 80, 78, 71, 13, 10, 26, 10]),
      'image/jpeg' => starts([255, 216, 255]),
      'image/webp' => chunk(0, 4) == 'RIFF' && chunk(8, 12) == 'WEBP',
      'image/gif' => chunk(0, 6) == 'GIF87a' || chunk(0, 6) == 'GIF89a',
      'audio/wav' => chunk(0, 4) == 'RIFF' && chunk(8, 12) == 'WAVE',
      'audio/ogg' => chunk(0, 4) == 'OggS',
      'audio/mpeg' =>
        chunk(0, 3) == 'ID3' ||
            decoded.length > 1 && decoded[0] == 255 && decoded[1] & 224 == 224,
      'video/mp4' => chunk(4, 8) == 'ftyp',
      'image/svg+xml' => _safeSvg(utf8.decode(decoded)),
      _ => false,
    };
  }

  /// The picture or video format [bytes] start like (PNG, JPEG, WebP, GIF
  /// or MP4), `null` for anything else. For bytes that arrive without
  /// their type (a meme template fetched by id).
  static String? sniffPictureType(Uint8List bytes) {
    for (final type in const [
      'image/png',
      'image/jpeg',
      'image/webp',
      'image/gif',
      'video/mp4',
    ]) {
      if (_signatureFits(bytes, type)) return type;
    }
    return null;
  }

  /// An asset around [bytes] that were fetched by their [id] from a server
  /// the app trusts (the meme store of the own origin). The file signature
  /// is checked, the SHA-256 is not computed again: hashing megabytes
  /// would freeze a browser tab, and the server addresses by content. The
  /// [bytes] are kept as they are: a Base64 copy would cost a phone a third
  /// more memory than the picture itself (#216).
  factory MediaAsset.fetched({
    required String id,
    required String mimeType,
    required Uint8List bytes,
  }) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(id) ||
        bytes.isEmpty ||
        !_signatureFits(bytes, mimeType)) {
      throw const JsonContractException(
        'Dateiinhalt passt nicht zum Medienformat oder enthält unsicheres SVG.',
      );
    }
    return MediaAsset.raw(id: id, mimeType: mimeType, bytes: bytes);
  }

  JsonMap toJson({bool includeData = true}) {
    if (includeData && hasData) {
      final collector = Zone.current[_collectorKey] as MediaCollector?;
      if (collector != null) {
        collector(this);
        return {'id': id, 'mimeType': mimeType};
      }
    }
    return {
      'id': id,
      'mimeType': mimeType,
      if (includeData && hasData) 'data': data,
    };
  }

  // The id is the SHA-256 of the bytes: equal ids mean equal bytes, so the
  // bytes are never compared (cheap for assets of many megabytes).
  @override
  List<Object?> get props => [id, mimeType, hasData];
}

bool _safeSvg(String svg) =>
    svg.contains(RegExp(r'<svg\b', caseSensitive: false)) &&
    !svg.contains(
      RegExp(
        r'<\s*(?:[\w.-]+:)?(script|foreignObject|iframe|image|use|style|animate|set)\b|\bon\w+\s*=|href\s*=|url\s*\(|<!DOCTYPE|<!ENTITY',
        caseSensitive: false,
      ),
    );

sealed class MediaAttachment extends Equatable {
  const MediaAttachment({this.caption = '', this.hideDetails = false});
  final bool hideDetails;

  /// The second an audio or a video starts at (#172); 0 is the beginning, and
  /// always for other kinds.
  int get startSeconds => 0;

  /// The latest start: a day.
  static const maxStartSeconds = 86400;

  List<String> get _startErrors => [
    if (startSeconds < 0 || startSeconds > maxStartSeconds)
      'Ungültige Startzeit.',
  ];

  /// The same medium starting at [seconds]; other kinds have no start.
  MediaAttachment withStart(int seconds) => switch (this) {
    final AudioAttachment audio => AudioAttachment(
      asset: audio.asset,
      startSeconds: seconds,
      playbackLimitSeconds: audio.playbackLimitSeconds,
      softPlaybackLimit: audio.softPlaybackLimit,
      caption: caption,
      hideDetails: hideDetails,
    ),
    final VideoAttachment video => VideoAttachment(
      asset: video.asset,
      youtubeId: video.youtubeId,
      startSeconds: seconds,
      caption: caption,
      hideDetails: hideDetails,
    ),
    ImageAttachment() || CodeAttachment() || GeoAttachment() => this,
  };

  MediaAttachment withHiddenDetails(bool value) =>
      MediaAttachment.fromJson({...toJson(), 'hideDetails': value});
  JsonMap forWire({bool includeData = false}) => {
    ...toJson(includeData: includeData),
    // Lets the views reserve the right space while the bytes still load.
    if (asset case final asset? when asset.aspectRatio != null)
      'asset': {
        ...asset.toJson(includeData: includeData),
        'aspectRatio': asset.aspectRatio,
      },
    if (hideDetails) 'caption': '',
  };
  final String caption;
  MediaAsset? get asset => null;
  JsonMap toJson({bool includeData = true});
  static MediaAttachment fromJson(JsonMap json) => switch (json.readString(
    'type',
  )) {
    'image' => ImageAttachment(
      asset: MediaAsset.fromJson(json.readObject('asset')),
      caption: json.readString('caption'),
      hideDetails: json.readBool('hideDetails', orElse: false),
      zoom: json.readBool('zoom', orElse: true),
    ),
    'audio' => AudioAttachment(
      asset: MediaAsset.fromJson(json.readObject('asset')),
      caption: json.readString('caption'),
      hideDetails: json.readBool('hideDetails', orElse: false),
      startSeconds: json.readIntOrNull('startSeconds') ?? 0,
      playbackLimitSeconds: json.readIntOrNull('playbackLimitSeconds'),
      softPlaybackLimit: json.readBool('softPlaybackLimit', orElse: false),
    ),
    'video' => VideoAttachment(
      asset: json['asset'] == null
          ? null
          : MediaAsset.fromJson(json.readObject('asset')),
      youtubeId: json.readStringOrNull('youtubeId'),
      startSeconds: json.readIntOrNull('startSeconds') ?? 0,
      caption: json.readString('caption'),
      hideDetails: json.readBool('hideDetails', orElse: false),
    ),
    'code' => CodeAttachment(
      code: json.readString('code'),
      language: json.readString('language'),
      caption: json.readString('caption'),
      hideDetails: json.readBool('hideDetails', orElse: false),
    ),
    'geo' => GeoAttachment(
      latitude: readFiniteDouble(json, 'latitude'),
      longitude: readFiniteDouble(json, 'longitude'),
      zoom: readFiniteDouble(json, 'zoom'),
      caption: json.readString('caption'),
      hideDetails: json.readBool('hideDetails', orElse: false),
    ),
    final tag => throw JsonContractException('Unbekannter Medientyp "$tag".'),
  };
  List<String> get validationErrors => [
    ...switch (this) {
      ImageAttachment(:final asset) => [
        if (!asset.mimeType.startsWith('image/')) 'Bildformat erwartet.',
      ],
      AudioAttachment(:final asset, :final playbackLimitSeconds) => [
        if (!asset.mimeType.startsWith('audio/')) 'Audioformat erwartet.',
        if (playbackLimitSeconds != null && playbackLimitSeconds <= 0)
          'Abspiellimit muss positiv sein.',
        ..._startErrors,
      ],
      VideoAttachment(:final asset, :final youtubeId) => [
        if ((asset == null) == (youtubeId == null) ||
            asset != null && asset.mimeType != 'video/mp4' ||
            youtubeId != null &&
                !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(youtubeId))
          'MP4 oder gültige YouTube-ID angeben.',
        ..._startErrors,
      ],
      CodeAttachment(:final code, :final language) => [
        if (code.isEmpty ||
            code.length > 100000 ||
            !RegExp(r'^[a-zA-Z0-9_+-]{1,30}$').hasMatch(language))
          'Code und gültige Sprache angeben.',
      ],
      GeoAttachment(:final latitude, :final longitude, :final zoom) => [
        if (!latitude.isFinite ||
            latitude.abs() > 90 ||
            !longitude.isFinite ||
            longitude.abs() > 180 ||
            !zoom.isFinite ||
            zoom < 1 ||
            zoom > 18)
          'Ungültiger Kartenausschnitt.',
      ],
    },
  ];
}

final class ImageAttachment extends MediaAttachment {
  const ImageAttachment({
    required this.asset,
    this.zoom = true,
    super.caption,
    super.hideDetails,
  });
  @override
  final MediaAsset asset;
  final bool zoom;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'image',
    'caption': caption,
    'hideDetails': hideDetails,
    'zoom': zoom,
    'asset': asset.toJson(includeData: includeData),
  };
  @override
  List<Object?> get props => [asset, zoom, caption, hideDetails];
}

final class AudioAttachment extends MediaAttachment {
  const AudioAttachment({
    required this.asset,
    this.startSeconds = 0,
    this.playbackLimitSeconds,
    this.softPlaybackLimit = false,
    super.caption,
    super.hideDetails,
  });
  @override
  final MediaAsset asset;
  @override
  final int startSeconds;

  /// How long it plays, counted from [startSeconds].
  final int? playbackLimitSeconds;
  final bool softPlaybackLimit;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'audio',
    'caption': caption,
    'hideDetails': hideDetails,
    if (startSeconds != 0) 'startSeconds': startSeconds,
    'playbackLimitSeconds': playbackLimitSeconds,
    'softPlaybackLimit': softPlaybackLimit,
    'asset': asset.toJson(includeData: includeData),
  };
  @override
  List<Object?> get props => [
    asset,
    startSeconds,
    playbackLimitSeconds,
    softPlaybackLimit,
    caption,
    hideDetails,
  ];
}

final class VideoAttachment extends MediaAttachment {
  const VideoAttachment({
    this.asset,
    this.youtubeId,
    this.startSeconds = 0,
    super.caption,
    super.hideDetails,
  });
  @override
  final MediaAsset? asset;
  final String? youtubeId;
  @override
  final int startSeconds;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'video',
    'caption': caption,
    'hideDetails': hideDetails,
    'asset': asset?.toJson(includeData: includeData),
    'youtubeId': youtubeId,
    if (startSeconds != 0) 'startSeconds': startSeconds,
  };
  @override
  List<Object?> get props => [
    asset,
    youtubeId,
    startSeconds,
    caption,
    hideDetails,
  ];
}

final class CodeAttachment extends MediaAttachment {
  const CodeAttachment({
    required this.code,
    this.language = 'dart',
    super.caption,
    super.hideDetails,
  });
  final String code;
  final String language;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'code',
    'caption': caption,
    'hideDetails': hideDetails,
    'code': code,
    'language': language,
  };
  @override
  List<Object?> get props => [code, language, caption, hideDetails];
}

final class GeoAttachment extends MediaAttachment {
  const GeoAttachment({
    required this.latitude,
    required this.longitude,
    this.zoom = 8,
    super.caption,
    super.hideDetails,
  });
  final double latitude;
  final double longitude;
  final double zoom;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'geo',
    'caption': caption,
    'hideDetails': hideDetails,
    'latitude': latitude,
    'longitude': longitude,
    'zoom': zoom,
  };
  @override
  List<Object?> get props => [latitude, longitude, zoom, caption, hideDetails];
}

List<MediaAttachment> readMedia(JsonMap json, String key) =>
    json[key] == null ? const [] : json.readList(key, MediaAttachment.fromJson);
