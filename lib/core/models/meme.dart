/// Meme templates for the Meme-Party format (#116): pictures with text
/// boxes, sets of pictures and the library that keeps them.
///
/// A picture is identified by the SHA-256 of its unchanged bytes and owns its
/// text boxes, so it exists once however many sets and quizzes use it. A set
/// has a fixed [MemeSet.id] and a [MemeSet.versionId] that changes with every
/// picture added or removed; a meme quiz names the sets it plays by both.
library;

import 'dart:convert';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:equatable/equatable.dart';

import 'json.dart';
import 'media_attachment.dart';
import 'meme_feedback.dart';

/// How the text of a box is drawn.
enum MemeTextStyle {
  /// White letters with a black outline, the classic meme look.
  outline,

  /// Black letters without outline (white panels).
  plainDark,

  /// White letters without outline (dark panels).
  plainLight;

  /// The style named [name], or `null`.
  static MemeTextStyle? byName(String name) =>
      values.where((style) => style.name == name).firstOrNull;
}

/// The font of a text box. Only fonts without licence trouble: Roboto ships
/// with Quizmo (Apache 2.0, the same file as the protocol PDF) and looks the
/// same on every device; the others are system fonts Quizmo only asks for
/// (browsers and devices without them show Roboto).
enum MemeFont {
  /// Roboto Bold, bundled: the same on every device (default).
  roboto,

  /// Impact, the classic meme font, where the system has it.
  impact,

  /// Arial / Helvetica, where the system has it.
  arial,

  /// A serif system font (Georgia, Times).
  serif;

  /// The font named [name], or `null`.
  static MemeFont? byName(String name) =>
      values.where((font) => font.name == name).firstOrNull;
}

/// Horizontal alignment of the text in its box.
enum MemeTextAlign {
  left,
  center,
  right;

  /// The alignment named [name], or `null`.
  static MemeTextAlign? byName(String name) =>
      values.where((align) => align.name == name).firstOrNull;
}

/// A rectangle of a picture that takes text, in picture coordinates from 0
/// (left/top) to 1 (right/bottom).
final class MemeTextBox extends Equatable {
  /// Creates a box.
  const MemeTextBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.rotation = 0,
    this.align = MemeTextAlign.center,
    this.style = MemeTextStyle.outline,
    this.hint = '',
    this.defaultText = '',
    this.whiteBackground = false,
    this.font = MemeFont.roboto,
  });

  /// Restores a box from [json].
  factory MemeTextBox.fromJson(JsonMap json) {
    final box = MemeTextBox(
      left: readFiniteDouble(json, 'left'),
      top: readFiniteDouble(json, 'top'),
      right: readFiniteDouble(json, 'right'),
      bottom: readFiniteDouble(json, 'bottom'),
      rotation: json['rotation'] == null
          ? 0
          : readFiniteDouble(json, 'rotation'),
      align: switch (json.readStringOrNull('align')) {
        null => MemeTextAlign.center,
        final name =>
          MemeTextAlign.byName(name) ??
              (throw JsonContractException('Unbekannte Ausrichtung "$name".')),
      },
      style: switch (json.readStringOrNull('style')) {
        null => MemeTextStyle.outline,
        final name =>
          MemeTextStyle.byName(name) ??
              (throw JsonContractException('Unbekannter Textstil "$name".')),
      },
      hint: json.readStringOrNull('hint') ?? '',
      defaultText: json.readStringOrNull('defaultText') ?? '',
      whiteBackground: json.readBool('whiteBackground', orElse: false),
      font: switch (json.readStringOrNull('font')) {
        null => MemeFont.roboto,
        final name =>
          MemeFont.byName(name) ??
              (throw JsonContractException('Unbekannte Meme-Schrift "$name".')),
      },
    );
    final errors = box.validationErrors;
    if (errors.isNotEmpty) throw JsonContractException(errors.join(' '));
    return box;
  }

  /// The two classic boxes (top and bottom) of a picture without own boxes.
  static const classic = [
    MemeTextBox(left: 0.04, top: 0.02, right: 0.96, bottom: 0.22),
    MemeTextBox(left: 0.04, top: 0.78, right: 0.96, bottom: 0.98),
  ];

  final double left;
  final double top;
  final double right;
  final double bottom;

  /// Rotation in degrees around the centre of the box (−45 to 45).
  final double rotation;

  final MemeTextAlign align;
  final MemeTextStyle style;

  /// Tells the players what belongs here, e.g. "Was Drake ablehnt".
  final String hint;

  /// Shown when a player leaves the box empty.
  final String defaultText;

  /// Draws the text on a white box (players' extra texts).
  final bool whiteBackground;

  /// The font of the text.
  final MemeFont font;

  /// Width as a share of the picture width.
  double get width => right - left;

  /// Height as a share of the picture height.
  double get height => bottom - top;

  /// Problems of the box; empty when it is valid.
  List<String> get validationErrors => [
    if (!(left >= 0 && top >= 0 && right <= 1 && bottom <= 1) ||
        right - left < 0.02 ||
        bottom - top < 0.02)
      'Ein Textfeld muss innerhalb des Bildes liegen und eine Größe haben.',
    if (rotation.abs() > 45) 'Ein Textfeld darf höchstens 45° gedreht sein.',
    if (hint.length > 80 || defaultText.length > 200)
      'Hinweis oder Standardtext eines Textfelds ist zu lang.',
  ];

  /// Returns a copy with selected fields replaced.
  MemeTextBox copyWith({
    double? left,
    double? top,
    double? right,
    double? bottom,
    double? rotation,
    MemeTextAlign? align,
    MemeTextStyle? style,
    String? hint,
    String? defaultText,
    bool? whiteBackground,
    MemeFont? font,
  }) => MemeTextBox(
    left: left ?? this.left,
    top: top ?? this.top,
    right: right ?? this.right,
    bottom: bottom ?? this.bottom,
    rotation: rotation ?? this.rotation,
    align: align ?? this.align,
    style: style ?? this.style,
    hint: hint ?? this.hint,
    defaultText: defaultText ?? this.defaultText,
    whiteBackground: whiteBackground ?? this.whiteBackground,
    font: font ?? this.font,
  );

  /// The box moved by ([dx], [dy]) and kept inside the picture.
  MemeTextBox movedBy(double dx, double dy) {
    final x = (left + dx).clamp(0.0, 1 - width);
    final y = (top + dy).clamp(0.0, 1 - height);
    return copyWith(left: x, top: y, right: x + width, bottom: y + height);
  }

  /// Smallest width and height of a box a player sizes, as shares of the
  /// picture.
  static const double minWidth = 0.08;
  static const double minHeight = 0.05;

  /// The box with its right and bottom edge moved by [dx] / [dy]: width and
  /// height change on their own, so the box takes any format (#140). It
  /// stays on the picture and never gets smaller than [minWidth] ×
  /// [minHeight]; at the right or lower edge it grows to the other side.
  MemeTextBox resizedBy(double dx, double dy) {
    final newWidth = (width + dx).clamp(minWidth, 1.0);
    final newHeight = (height + dy).clamp(minHeight, 1.0);
    final x = left.clamp(0.0, 1 - newWidth);
    final y = top.clamp(0.0, 1 - newHeight);
    return copyWith(
      left: x,
      top: y,
      right: x + newWidth,
      bottom: y + newHeight,
    );
  }

  /// Serializes the box.
  JsonMap toJson() => {
    'left': _round(left),
    'top': _round(top),
    'right': _round(right),
    'bottom': _round(bottom),
    if (rotation != 0) 'rotation': _round(rotation),
    if (align != MemeTextAlign.center) 'align': align.name,
    if (style != MemeTextStyle.outline) 'style': style.name,
    if (hint.isNotEmpty) 'hint': hint,
    if (defaultText.isNotEmpty) 'defaultText': defaultText,
    if (whiteBackground) 'whiteBackground': true,
    if (font != MemeFont.roboto) 'font': font.name,
  };

  static double _round(double value) => (value * 10000).roundToDouble() / 10000;

  @override
  List<Object?> get props => [
    left,
    top,
    right,
    bottom,
    rotation,
    align,
    style,
    hint,
    defaultText,
    whiteBackground,
    font,
  ];
}

/// The part of a picture a meme shows (#214), in picture coordinates from 0
/// to 1. The picture itself is never cut: every device draws only this part,
/// so it works for GIFs and videos as well.
final class MemeCrop extends Equatable {
  /// Creates a crop.
  const MemeCrop({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
  });

  /// Restores a crop from [json].
  factory MemeCrop.fromJson(JsonMap json) {
    final crop = MemeCrop(
      left: readFiniteDouble(json, 'left'),
      top: readFiniteDouble(json, 'top'),
      right: readFiniteDouble(json, 'right'),
      bottom: readFiniteDouble(json, 'bottom'),
    );
    if (crop.problem case final problem?) throw JsonContractException(problem);
    return crop;
  }

  /// The whole picture.
  static const full = MemeCrop(left: 0, top: 0, right: 1, bottom: 1);

  /// Smallest width and height, as shares of the picture.
  static const double minSide = 0.15;

  final double left;
  final double top;
  final double right;
  final double bottom;

  double get width => right - left;
  double get height => bottom - top;

  /// Whether nothing is cut off.
  bool get isFull => left <= 0 && top <= 0 && right >= 1 && bottom >= 1;

  /// What is wrong with the crop, or `null`.
  String? get problem =>
      !(left >= 0 && top >= 0 && right <= 1 && bottom <= 1) ||
          width < minSide - 0.001 ||
          height < minSide - 0.001
      ? 'Der Zuschnitt muss innerhalb des Bildes liegen und eine Größe haben.'
      : null;

  /// The crop moved by ([dx], [dy]), kept inside the picture.
  MemeCrop movedBy(double dx, double dy) {
    final x = (left + dx).clamp(0.0, 1 - width);
    final y = (top + dy).clamp(0.0, 1 - height);
    return MemeCrop(left: x, top: y, right: x + width, bottom: y + height);
  }

  /// The crop with one corner moved by ([dx], [dy]): the left or the right
  /// edge and the upper or the lower one follow, never past [minSide].
  MemeCrop withCornerMoved(
    double dx,
    double dy, {
    required bool atLeft,
    required bool atTop,
  }) => MemeCrop(
    left: atLeft ? (left + dx).clamp(0.0, right - minSide) : left,
    top: atTop ? (top + dy).clamp(0.0, bottom - minSide) : top,
    right: atLeft ? right : (right + dx).clamp(left + minSide, 1.0),
    bottom: atTop ? bottom : (bottom + dy).clamp(top + minSide, 1.0),
  );

  /// Serializes the crop.
  JsonMap toJson() => {
    'left': MemeTextBox._round(left),
    'top': MemeTextBox._round(top),
    'right': MemeTextBox._round(right),
    'bottom': MemeTextBox._round(bottom),
  };

  @override
  List<Object?> get props => [left, top, right, bottom];
}

/// [boxes] that stand on the part [from] of a picture, placed on the part
/// [to] of it (`null`: the whole picture). They keep their place on the
/// picture; what would lie outside moves to the edge, so no text gets lost.
List<MemeTextBox> remapMemeBoxes(
  List<MemeTextBox> boxes, {
  MemeCrop? from,
  MemeCrop? to,
}) {
  final source = from ?? MemeCrop.full;
  final target = to ?? MemeCrop.full;
  if (source == target) return boxes;
  (double, double) side(
    double start,
    double end,
    double sourceStart,
    double sourceSize,
    double targetStart,
    double targetSize,
  ) {
    final size = ((end - start) * sourceSize / targetSize).clamp(0.02, 1.0);
    final at = (sourceStart + start * sourceSize - targetStart) / targetSize;
    final low = at.clamp(0.0, 1 - size);
    return (low, low + size);
  }

  return [
    for (final box in boxes)
      switch ((
        side(
          box.left,
          box.right,
          source.left,
          source.width,
          target.left,
          target.width,
        ),
        side(
          box.top,
          box.bottom,
          source.top,
          source.height,
          target.top,
          target.height,
        ),
      )) {
        ((final left, final right), (final top, final bottom)) => box.copyWith(
          left: left,
          top: top,
          right: math.min(right, 1),
          bottom: math.min(bottom, 1),
        ),
      },
  ];
}

/// Most text boxes a template may have.
const memeMaxBoxes = 8;

/// Picture formats a meme template (or the poster of a video template) may
/// have; GIFs play animated.
const memePictureTypes = {'image/png', 'image/jpeg', 'image/webp', 'image/gif'};

/// Still picture formats a video template's [MemeImage.poster] may have.
const memePosterTypes = {'image/png', 'image/jpeg', 'image/webp'};

/// A meme template: the unchanged picture bytes plus its text boxes.
///
/// Since quiz schema 28 the template may also be a silent MP4 loop
/// ([isVideo]); its optional [poster] is a still frame for lists, the box
/// detection and the duplicate check, because MP4 cannot be decoded in pure
/// Dart.
final class MemeImage extends Equatable {
  /// Creates a template.
  const MemeImage({
    required this.asset,
    this.name = '',
    this.boxes = const [],
    this.poster,
    this.crop,
  });

  /// Restores a template from [json].
  factory MemeImage.fromJson(JsonMap json) {
    final (boxes, crop) = layoutFromJson(json);
    final image = MemeImage(
      asset: MediaAsset.fromJson(json.readObject('asset')),
      poster: switch (json.readObjectOrNull('poster')) {
        final JsonMap value => MediaAsset.fromJson(value),
        null => null,
      },
      name: json.readStringOrNull('name') ?? '',
      boxes: boxes,
      crop: crop,
    );
    final errors = image.validationErrors;
    if (errors.isNotEmpty) throw JsonContractException(errors.join(' '));
    return image;
  }

  /// Reads the text boxes and the crop of a template (also from the sidecar
  /// file of an archive).
  static (List<MemeTextBox>, MemeCrop?) layoutFromJson(JsonMap json) {
    final cropped = json.readObjectOrNull('crop');
    final source = cropped ?? json;
    return (
      source['boxes'] == null
          ? const []
          : source.readList('boxes', MemeTextBox.fromJson),
      cropped == null ? null : MemeCrop.fromJson(cropped),
    );
  }

  /// The text boxes and the crop for a file or the wire. Apps before 1.10.1
  /// know no crop: they find the boxes at their place on the whole picture in
  /// `boxes`, newer ones read the boxes of the crop inside of `crop`.
  JsonMap layoutToJson() => {
    'boxes': [
      for (final box in remapMemeBoxes(boxes, from: crop)) box.toJson(),
    ],
    if (crop case final crop?)
      'crop': {
        ...crop.toJson(),
        'boxes': [for (final box in boxes) box.toJson()],
      },
  };

  /// Picture bytes; its id is the SHA-256 of these bytes and the id of the
  /// template.
  final MediaAsset asset;

  /// File name without extension, e.g. "drake".
  final String name;

  /// The text boxes; empty means "not tagged yet" and plays with
  /// [MemeTextBox.classic]. They stand on the part the [crop] shows.
  final List<MemeTextBox> boxes;

  /// The part of the picture to show; `null` for the whole one.
  final MemeCrop? crop;

  /// Still frame of a video template (PNG, JPEG or WebP), if known.
  final MediaAsset? poster;

  /// Id of the template (SHA-256 of the picture).
  String get id => asset.id;

  /// Whether the template is an MP4 loop instead of a picture.
  bool get isVideo => asset.mimeType == 'video/mp4';

  /// Decodable still bytes: the picture itself (a GIF's first frame is
  /// read by the decoders), or the poster of a video; `null` for a video
  /// without poster or a template without bytes.
  Uint8List? get stillBytes => isVideo ? poster?.bytes : asset.bytes;

  /// Whether somebody defined the text boxes of this picture.
  bool get isTagged => boxes.isNotEmpty;

  /// Width by height of what is shown with [crop] (`null`: all of it).
  double? shownRatio(MemeCrop? crop) => switch (asset.aspectRatio) {
    final ratio? when crop != null => ratio * crop.width / crop.height,
    final ratio => ratio,
  };

  /// The boxes the players fill.
  List<MemeTextBox> get effectiveBoxes =>
      boxes.isEmpty ? MemeTextBox.classic : boxes;

  /// [effectiveBoxes] when [crop] is shown instead of the own one. The
  /// classic boxes always stand at the top and bottom of what is shown.
  List<MemeTextBox> boxesIn(MemeCrop? crop) => boxes.isEmpty
      ? MemeTextBox.classic
      : remapMemeBoxes(boxes, from: this.crop, to: crop);

  /// Problems of the template; empty when it is valid.
  List<String> get validationErrors => [
    if (!memePictureTypes.contains(asset.mimeType) && !isVideo) 'Meme-Vorlagen müssen PNG-, JPEG-, WebP-, GIF-Bilder oder MP4-Videos sein.',
    if (poster case final poster?) ...[
      if (!isVideo) 'Nur Video-Vorlagen haben ein Vorschaubild.',
      if (!memePosterTypes.contains(poster.mimeType))
        'Das Vorschaubild muss ein PNG-, JPEG- oder WebP-Bild sein.',
    ],
    if (boxes.length > memeMaxBoxes) 'Höchstens acht Textfelder pro Bild.',
    for (final box in boxes) ...box.validationErrors,
    ?crop?.problem,
  ];

  /// Returns a copy with other [boxes], [name] or [poster].
  MemeImage copyWith({
    List<MemeTextBox>? boxes,
    String? name,
    MediaAsset? poster,
  }) => MemeImage(
    asset: asset,
    name: name ?? this.name,
    boxes: boxes ?? this.boxes,
    poster: poster ?? this.poster,
    crop: crop,
  );

  /// The template with other [boxes] that stand on [crop] (`null` or all of
  /// it: the whole picture).
  MemeImage withLayout(List<MemeTextBox> boxes, MemeCrop? crop) => MemeImage(
    asset: asset,
    name: name,
    boxes: boxes,
    poster: poster,
    crop: crop == null || crop.isFull ? null : crop,
  );

  /// This template with the poster of [other] when it has none itself (the
  /// same video arrived again, now with a still frame).
  MemeImage withPosterOf(MemeImage other) =>
      poster == null && other.poster != null && other.id == id
      ? copyWith(poster: other.poster)
      : this;

  /// The template without picture bytes (wire, references). The poster
  /// stays as a reference too, so a device that loads the pictures of a
  /// server set by id knows which still belongs to a video.
  MemeImage withoutData() => MemeImage(
    asset: MediaAsset(
      id: asset.id,
      mimeType: asset.mimeType,
      sentAspectRatio: asset.aspectRatio,
    ),
    name: name,
    boxes: boxes,
    crop: crop,
    poster: switch (poster) {
      final poster? => MediaAsset(
        id: poster.id,
        mimeType: poster.mimeType,
        sentAspectRatio: poster.aspectRatio,
      ),
      null => null,
    },
  );

  /// Serializes the template; [includeData] embeds the bytes.
  JsonMap toJson({bool includeData = true}) => {
    'asset': asset.toJson(includeData: includeData),
    if (poster case final poster?)
      'poster': poster.toJson(includeData: includeData),
    if (name.isNotEmpty) 'name': name,
    if (boxes.isNotEmpty || crop != null) ...layoutToJson(),
  };

  @override
  List<Object?> get props => [
    asset.id,
    asset.hasData,
    name,
    boxes,
    poster,
    crop,
  ];
}

/// A set as a meme quiz refers to it.
final class MemeSetRef extends Equatable {
  /// Creates a reference.
  const MemeSetRef({
    required this.id,
    required this.versionId,
    required this.name,
  });

  /// Restores a reference from [json].
  factory MemeSetRef.fromJson(JsonMap json) => MemeSetRef(
    id: json.readString('id'),
    versionId: json.readString('versionId'),
    name: json.readString('name'),
  );

  /// Fixed id of the set.
  final String id;

  /// The version the quiz plays.
  final String versionId;

  /// Name of the set (to tell people what is missing).
  final String name;

  /// Serializes the reference.
  JsonMap toJson() => {'id': id, 'versionId': versionId, 'name': name};

  @override
  List<Object?> get props => [id, versionId, name];
}

/// A named, ordered collection of templates.
final class MemeSet extends Equatable {
  /// Creates a set.
  const MemeSet({
    required this.id,
    required this.versionId,
    required this.name,
    this.imageIds = const [],
  });

  /// Restores a set from [json].
  factory MemeSet.fromJson(JsonMap json) {
    final set = MemeSet(
      id: json.readString('id'),
      versionId: json.readString('versionId'),
      name: json.readString('name'),
      imageIds: json.readStringList('imageIds'),
    );
    final errors = set.validationErrors;
    if (errors.isNotEmpty) throw JsonContractException(errors.join(' '));
    return set;
  }

  /// Fixed id, never changes (also not when the set is renamed).
  final String id;

  /// Changes with every picture added or removed.
  final String versionId;

  /// Name, e.g. "classic".
  final String name;

  /// Templates of the set in their order.
  final List<String> imageIds;

  /// The reference a quiz stores.
  MemeSetRef get ref => MemeSetRef(id: id, versionId: versionId, name: name);

  /// Problems of the set; empty when it is valid.
  List<String> get validationErrors => [
    if (!_idPattern.hasMatch(id) || !_idPattern.hasMatch(versionId))
      'Ungültige Set-ID.',
    if (name.trim().isEmpty) 'Ein Meme-Set braucht einen Namen.',
    if (imageIds.toSet().length != imageIds.length)
      'Ein Bild kommt im Set doppelt vor.',
  ];

  static final _idPattern = RegExp(r'^[A-Za-z0-9_-]{1,64}$');

  /// Returns a copy; a different set of pictures needs [versionId].
  MemeSet copyWith({String? versionId, String? name, List<String>? imageIds}) =>
      MemeSet(
        id: id,
        versionId: versionId ?? this.versionId,
        name: name ?? this.name,
        imageIds: imageIds ?? this.imageIds,
      );

  /// Serializes the set.
  JsonMap toJson() => {
    'id': id,
    'versionId': versionId,
    'name': name,
    'imageIds': imageIds,
  };

  @override
  List<Object?> get props => [id, versionId, name, imageIds];
}

/// A random version 4 UUID (ids of sets and their versions).
String newMemeUuid([math.Random? random]) {
  final source = random ?? math.Random.secure();
  final bytes = List<int>.generate(16, (_) => source.nextInt(256));
  bytes[6] = (bytes[6] & 0x0F) | 0x40;
  bytes[8] = (bytes[8] & 0x3F) | 0x80;
  final hex = [for (final byte in bytes) byte.toRadixString(16).padLeft(2, '0')]
      .join();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
}

/// The templates and sets of one device. Pure data; persisted as one JSON
/// document by `MemeLibraryRepository`.
final class MemeLibrary extends Equatable {
  /// Creates a library.
  const MemeLibrary({
    this.images = const {},
    this.sets = const {},
    this.trashedSets = const [],
    this.feedback = const {},
  });

  /// Restores a library from [json].
  factory MemeLibrary.fromJson(JsonMap json) => MemeLibrary(
    images: {
      for (final image in json.readList('images', MemeImage.fromJson))
        image.id: image,
    },
    sets: {
      for (final set in json.readList('sets', MemeSet.fromJson)) set.id: set,
    },
    trashedSets: json['trashedSets'] == null
        ? const []
        : json.readList('trashedSets', MemeSet.fromJson),
    feedback: {
      for (final entry
          in (json['feedback'] as Map<String, Object?>? ?? const {}).entries)
        entry.key: MemeTemplateFeedback.fromJson(entry.value! as JsonMap),
    },
  );

  /// Decodes a stored library.
  factory MemeLibrary.decode(String contents) =>
      MemeLibrary.fromJson(jsonDecode(contents) as JsonMap);

  /// Templates by id.
  final Map<String, MemeImage> images;

  /// Sets by id.
  final Map<String, MemeSet> sets;

  /// Deleted sets that can be restored; their pictures stay until the
  /// trash is emptied.
  final List<MemeSet> trashedSets;

  /// What players said about templates, by template id, over every party
  /// (#140); never part of an archive.
  final Map<String, MemeTemplateFeedback> feedback;

  /// [added] (feedback of one party) on top of the stored feedback.
  MemeLibrary withFeedback(Map<String, MemeTemplateFeedback> added) {
    if (added.isEmpty) return this;
    final next = {...feedback};
    for (final MapEntry(key: id, value: party) in added.entries) {
      var merged = (next[id] ?? const MemeTemplateFeedback()).withPlays(
        rerolled: party.rerolled,
        used: party.used,
      );
      // Only what players said has a date.
      if (party.good + party.bad > 0) {
        merged = merged.withVerdicts(
          party.good,
          party.bad,
          party.lastAt ?? DateTime.now().toUtc(),
        );
      }
      for (final proposal in party.proposals) {
        for (var i = 0; i < proposal.count; i++) {
          merged = merged.withProposal(
            proposal.boxes,
            proposal.lastAt,
            crop: proposal.crop,
          );
        }
      }
      next[id] = merged;
    }
    return _copy(feedback: next);
  }

  /// The feedback on [imageId] replaced by [value] (`null` discards it).
  MemeLibrary withTemplateFeedback(
    String imageId,
    MemeTemplateFeedback? value,
  ) => _copy(
    feedback: {
      for (final entry in feedback.entries)
        if (entry.key != imageId) entry.key: entry.value,
      if (value != null && !value.isBlank) imageId: value,
    },
  );

  /// Takes the boxes of [proposal] for the template [imageId] and drops the
  /// proposal; the sets keep their version (a box change, #116).
  MemeLibrary applyProposal(String imageId, MemeBoxProposal proposal) {
    final image = images[imageId];
    if (image == null) return this;
    final rest = feedback[imageId]?.withoutProposal(proposal);
    return withImage(image.withLayout(proposal.boxes, proposal.crop))
        .withTemplateFeedback(imageId, rest);
  }

  /// Removes the templates [imageIds] from every set (each set gets a new
  /// version) and discards their feedback.
  MemeLibrary removeTemplates(Set<String> imageIds) {
    var library = this;
    for (final set in sets.values) {
      library = library.removeFromSet(set.id, imageIds);
    }
    for (final id in imageIds) {
      library = library.withTemplateFeedback(id, null);
    }
    return library;
  }

  /// Deletes the templates [imageIds]: [removeTemplates], and their pictures
  /// leave the library as well, unless a set in the trash still needs them.
  MemeLibrary deleteTemplates(Set<String> imageIds) {
    final library = removeTemplates(imageIds);
    final trashed = {for (final set in trashedSets) ...set.imageIds};
    return library._copy(
      images: {
        for (final entry in library.images.entries)
          if (!imageIds.contains(entry.key) || trashed.contains(entry.key))
            entry.key: entry.value,
      },
    );
  }

  /// The sets sorted by name.
  List<MemeSet> get sortedSets =>
      sets.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  /// The templates of [set] that exist in the library, in its order.
  List<MemeImage> imagesOf(MemeSet set) => [
    for (final id in set.imageIds) ?images[id],
  ];

  /// Whether [ref] is here in exactly this version.
  bool has(MemeSetRef ref) => sets[ref.id]?.versionId == ref.versionId;

  /// The references of [refs] that are missing or in another version.
  List<MemeSetRef> missing(Iterable<MemeSetRef> refs) => [
    for (final ref in refs)
      if (!has(ref)) ref,
  ];

  /// Ids of all sets (and trashed sets) using the template [imageId].
  Set<String> setsUsing(String imageId) => {
    for (final set in [...sets.values, ...trashedSets])
      if (set.imageIds.contains(imageId)) set.id,
  };

  /// Stores or replaces [image] (its boxes belong to the picture).
  MemeLibrary withImage(MemeImage image) =>
      _copy(images: {...images, image.id: image});

  /// Stores or replaces [added] in one step (an import of thousands).
  MemeLibrary withImages(Iterable<MemeImage> added) =>
      _copy(images: {...images, for (final image in added) image.id: image});

  /// Stores or replaces [set].
  MemeLibrary withSet(MemeSet set) => _copy(sets: {...sets, set.id: set});

  /// Creates an empty set called [name].
  (MemeLibrary, MemeSet) createSet(String name, {math.Random? random}) {
    final set = MemeSet(
      id: newMemeUuid(random),
      versionId: newMemeUuid(random),
      name: name.trim(),
    );
    return (withSet(set), set);
  }

  /// Merges the sets [setIds] into a new one called [name] (#198): every
  /// template once, in the order of the sorted sets. The old sets move to the
  /// trash. Throws an [ArgumentError] for fewer than two sets or no name.
  (MemeLibrary, MemeSet) mergeSets(
    Set<String> setIds,
    String name, {
    math.Random? random,
  }) {
    final merged = [
      for (final set in sortedSets)
        if (setIds.contains(set.id)) set,
    ];
    if (merged.length < 2) {
      throw ArgumentError.value(setIds, 'setIds', 'needs two sets');
    }
    if (name.trim().isEmpty) throw ArgumentError.value(name, 'name', 'empty');
    final set = MemeSet(
      id: newMemeUuid(random),
      versionId: newMemeUuid(random),
      name: name.trim(),
      imageIds: {for (final old in merged) ...old.imageIds}.toList(),
    );
    var library = this;
    for (final old in merged) {
      library = library.trashSet(old.id);
    }
    return (library.withSet(set), set);
  }

  /// Adds [added] to the set [setId] (new version); templates already in the
  /// set are skipped, templates already in the library keep their boxes.
  MemeLibrary addToSet(
    String setId,
    Iterable<MemeImage> added, {
    math.Random? random,
  }) {
    final set = sets[setId];
    if (set == null) return this;
    var library = this;
    final ids = [...set.imageIds];
    for (final image in added) {
      if (library.images[image.id] case final known?) {
        library = library.withImage(known.withPosterOf(image));
      } else {
        library = library.withImage(image);
      }
      if (!ids.contains(image.id)) ids.add(image.id);
    }
    if (ids.length == set.imageIds.length) return library;
    return library.withSet(
      set.copyWith(versionId: newMemeUuid(random), imageIds: ids),
    );
  }

  /// Takes a picture somebody made a meme of (#206) into the set [setId], or
  /// into a new set called [newSetName]. [boxes] are the text boxes of that
  /// meme on its [crop]: they become the boxes of the template, without any
  /// text. Untouched
  /// [MemeTextBox.classic] boxes leave the template untagged.
  (MemeLibrary, MemeSet) withOwnTemplate(
    MemeImage image,
    List<MemeTextBox> boxes, {
    required String newSetName,
    String? setId,
    MemeCrop? crop,
    math.Random? random,
  }) {
    var library = this;
    var set = sets[setId];
    if (set == null) {
      (library, set) = library.createSet(newSetName, random: random);
    }
    final classic =
        boxes.length == MemeTextBox.classic.length &&
        boxes.indexed.every((e) => e.$2 == MemeTextBox.classic[e.$1]);
    library = library
        .withImage(
          image.withLayout(
            classic ? const [] : boxes.take(memeMaxBoxes).toList(),
            crop,
          ),
        )
        .addToSet(set.id, [image], random: random);
    return (library, library.sets[set.id]!);
  }

  /// Removes the templates [imageIds] from the set [setId] (new version).
  MemeLibrary removeFromSet(
    String setId,
    Set<String> imageIds, {
    math.Random? random,
  }) {
    final set = sets[setId];
    if (set == null) return this;
    final ids = [
      for (final id in set.imageIds)
        if (!imageIds.contains(id)) id,
    ];
    if (ids.length == set.imageIds.length) return this;
    return withSet(set.copyWith(versionId: newMemeUuid(random), imageIds: ids));
  }

  /// Replaces pictures by others in every set ([replacements]: duplicate →
  /// kept picture, #116 duplicate check); a set that changes gets a new
  /// version and holds each picture once.
  MemeLibrary replaceImages(
    Map<String, String> replacements, {
    math.Random? random,
  }) {
    if (replacements.isEmpty) return this;
    var library = this;
    for (final set in sets.values) {
      final ids = <String>[];
      final seen = <String>{};
      for (final id in set.imageIds) {
        final next = replacements[id] ?? id;
        if (seen.add(next)) ids.add(next);
      }
      if (ids.length != set.imageIds.length ||
          ids.indexed.any((e) => set.imageIds[e.$1] != e.$2)) {
        library = library.withSet(
          set.copyWith(versionId: newMemeUuid(random), imageIds: ids),
        );
      }
    }
    return library;
  }

  /// Renames the set [setId]; the version stays (no picture changed).
  MemeLibrary renameSet(String setId, String name) {
    final set = sets[setId];
    if (set == null || name.trim().isEmpty) return this;
    return withSet(set.copyWith(name: name.trim()));
  }

  /// Gives the set [setId] the id [newId], so it is the same set as one
  /// elsewhere. Does nothing when a set has that id already.
  MemeLibrary relinkSet(String setId, String newId, {math.Random? random}) {
    final set = sets[setId];
    if (set == null || sets.containsKey(newId)) return this;
    return _copy(
      sets: {
        for (final entry in sets.entries)
          if (entry.key != setId) entry.key: entry.value,
        newId: MemeSet(
          id: newId,
          versionId: newMemeUuid(random),
          name: set.name,
          imageIds: set.imageIds,
        ),
      },
    );
  }

  /// Moves the set [setId] to the trash.
  MemeLibrary trashSet(String setId) {
    final set = sets[setId];
    if (set == null) return this;
    return _copy(
      sets: {...sets}..remove(setId),
      trashedSets: [...trashedSets, set],
    );
  }

  /// Restores a trashed set (also when a set with its id came back meanwhile:
  /// the trashed copy then replaces nothing and stays in the trash).
  MemeLibrary restoreSet(String setId) {
    final set = trashedSets.where((s) => s.id == setId).firstOrNull;
    if (set == null || sets.containsKey(setId)) return this;
    return _copy(
      sets: {...sets, set.id: set},
      trashedSets: [
        for (final trashed in trashedSets)
          if (trashed.id != setId) trashed,
      ],
    );
  }

  /// Empties the trash and drops every template no set uses any more.
  MemeLibrary purgeTrash() {
    final used = {for (final set in sets.values) ...set.imageIds};
    return MemeLibrary(
      images: {
        for (final entry in images.entries)
          if (used.contains(entry.key)) entry.key: entry.value,
      },
      sets: sets,
      feedback: {
        for (final entry in feedback.entries)
          if (used.contains(entry.key)) entry.key: entry.value,
      },
    );
  }

  MemeLibrary _copy({
    Map<String, MemeImage>? images,
    Map<String, MemeSet>? sets,
    List<MemeSet>? trashedSets,
    Map<String, MemeTemplateFeedback>? feedback,
  }) => MemeLibrary(
    images: images ?? this.images,
    sets: sets ?? this.sets,
    trashedSets: trashedSets ?? this.trashedSets,
    feedback: feedback ?? this.feedback,
  );

  /// Serializes the library with all picture bytes.
  JsonMap toJson() => {
    'images': [for (final image in images.values) image.toJson()],
    'sets': [for (final set in sets.values) set.toJson()],
    if (trashedSets.isNotEmpty)
      'trashedSets': [for (final set in trashedSets) set.toJson()],
    if (feedback.isNotEmpty)
      'feedback': {
        for (final entry in feedback.entries) entry.key: entry.value.toJson(),
      },
  };

  /// Encodes the library for storage.
  String encode() => jsonEncode(toJson());

  @override
  List<Object?> get props => [images, sets, trashedSets, feedback];
}

/// Whether a template called [name] fits the search [query]: every word of
/// the query occurs in the name. Case, accents and umlauts are ignored, and
/// `-`, `_` and other marks separate words like spaces (file names such as
/// `ariel-meme.png`).
bool memeNameMatches(String name, String query) {
  final words = _searchWords(query);
  if (words.isEmpty) return true;
  final haystack = _searchWords(name).join(' ');
  return words.every(haystack.contains);
}

List<String> _searchWords(String text) {
  final buffer = StringBuffer();
  for (final rune in text.toLowerCase().runes) {
    final char = String.fromCharCode(rune);
    buffer.write(_folded[char] ?? char);
  }
  return buffer
      .toString()
      .split(RegExp(r'[^\p{L}\p{N}]+', unicode: true))
      .where((word) => word.isNotEmpty)
      .toList();
}

const _folded = {
  'ä': 'a',
  'ö': 'o',
  'ü': 'u',
  'ß': 'ss',
  'á': 'a',
  'à': 'a',
  'â': 'a',
  'ã': 'a',
  'å': 'a',
  'é': 'e',
  'è': 'e',
  'ê': 'e',
  'ë': 'e',
  'í': 'i',
  'ì': 'i',
  'î': 'i',
  'ï': 'i',
  'ó': 'o',
  'ò': 'o',
  'ô': 'o',
  'õ': 'o',
  'ø': 'o',
  'ú': 'u',
  'ù': 'u',
  'û': 'u',
  'ç': 'c',
  'ñ': 'n',
  'æ': 'ae',
  'œ': 'oe',
};
