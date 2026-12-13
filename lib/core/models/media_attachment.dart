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

final class MediaAsset extends Equatable {
  const MediaAsset({
    required this.id,
    required this.mimeType,
    this.data,
    this.sentAspectRatio,
  });
  final String id;
  final String mimeType;
  final String? data;

  /// The decoded [data]. Decoded once per asset and kept as long as the asset
  /// lives: views ask on every rebuild, and a new list each time made
  /// pictures decode again and again (`MemoryImage` compares bytes by
  /// identity). Treat the list as read-only.
  Uint8List? get bytes {
    final data = this.data;
    if (data == null) return null;
    return _decoded[this] ??= base64Decode(data);
  }

  static final _decoded = Expando<Uint8List>('MediaAsset.bytes');

  String get route => '/api/media/$id';

  /// Aspect ratio sent by the host along with a reference without bytes.
  final double? sentAspectRatio;

  static final Map<String, double?> _aspectRatios = {};

  /// Width divided by height of a picture or video, if it is known.
  double? get aspectRatio =>
      sentAspectRatio ??
      (data == null
          ? null
          : _aspectRatios.putIfAbsent(
              id,
              () => mimeType.startsWith('audio/')
                  ? null
                  : mediaAspectRatio(bytes!, mimeType),
            ));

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
    final asset = MediaAsset(
      id: sha256.convert(bytes).toString(),
      mimeType: mime,
      data: base64Encode(bytes),
    );
    asset.validate();
    return asset;
  }

  factory MediaAsset.fromJson(JsonMap json) {
    final asset = MediaAsset(
      id: json.readString('id'),
      mimeType: json.readString('mimeType'),
      data: json.readStringOrNull('data'),
      sentAspectRatio: switch (json['aspectRatio']) {
        final num ratio when ratio.isFinite && ratio > 0 => ratio.toDouble(),
        _ => null,
      },
    );
    asset.validate();
    return asset;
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
    if (data == null) return;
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
  /// [bytes] are kept as they are (no decoding from [data] later).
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
    final asset = MediaAsset(
      id: id,
      mimeType: mimeType,
      data: base64Encode(bytes),
    );
    _decoded[asset] = bytes;
    return asset;
  }

  JsonMap toJson({bool includeData = true}) => {
    'id': id,
    'mimeType': mimeType,
    if (includeData && data != null) 'data': data,
  };
  @override
  List<Object?> get props => [id, mimeType, data];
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
      playbackLimitSeconds: json.readIntOrNull('playbackLimitSeconds'),
      softPlaybackLimit: json.readBool('softPlaybackLimit', orElse: false),
    ),
    'video' => VideoAttachment(
      asset: json['asset'] == null
          ? null
          : MediaAsset.fromJson(json.readObject('asset')),
      youtubeId: json.readStringOrNull('youtubeId'),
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
      ],
      VideoAttachment(:final asset, :final youtubeId) => [
        if ((asset == null) == (youtubeId == null) ||
            asset != null && asset.mimeType != 'video/mp4' ||
            youtubeId != null &&
                !RegExp(r'^[a-zA-Z0-9_-]{11}$').hasMatch(youtubeId))
          'MP4 oder gültige YouTube-ID angeben.',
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
    this.playbackLimitSeconds,
    this.softPlaybackLimit = false,
    super.caption,
    super.hideDetails,
  });
  @override
  final MediaAsset asset;
  final int? playbackLimitSeconds;
  final bool softPlaybackLimit;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'audio',
    'caption': caption,
    'hideDetails': hideDetails,
    'playbackLimitSeconds': playbackLimitSeconds,
    'softPlaybackLimit': softPlaybackLimit,
    'asset': asset.toJson(includeData: includeData),
  };
  @override
  List<Object?> get props => [
    asset,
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
    super.caption,
    super.hideDetails,
  });
  @override
  final MediaAsset? asset;
  final String? youtubeId;
  @override
  JsonMap toJson({bool includeData = true}) => {
    'type': 'video',
    'caption': caption,
    'hideDetails': hideDetails,
    'asset': asset?.toJson(includeData: includeData),
    'youtubeId': youtubeId,
  };
  @override
  List<Object?> get props => [asset, youtubeId, caption, hideDetails];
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
