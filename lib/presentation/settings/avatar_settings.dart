/// "Mein Bild" (#167): the own picture of this device, used in every quiz
/// and Meme-Party it joins. Stored per device, never in a quiz.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/engine/player_avatars.dart';
import '../common/player_avatar.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';

/// The stored picture and whether this session uses it.
class AvatarSettings {
  /// Creates the settings; with [initial] nothing is read (tests).
  AvatarSettings({Uint8List? initial}) {
    if (initial != null) {
      picture.value = initial;
      _loaded = true;
    }
  }

  /// The settings of this app.
  static AvatarSettings instance = AvatarSettings();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useSettings(AvatarSettings settings) => instance = settings;

  static const _key = 'quizmo.player.avatar';

  late final _preferences = SharedPreferencesAsync();

  /// The small JPEG, `null` without a picture.
  final picture = ValueNotifier<Uint8List?>(null);

  /// Whether the picture goes along; switched off for one session only, so
  /// this is never stored.
  final use = ValueNotifier<bool>(true);

  /// Both, for whoever sends the picture.
  late final Listenable changes = Listenable.merge([picture, use]);

  /// What the host gets right now.
  Uint8List? get current => use.value ? picture.value : null;

  bool _loaded = false;

  /// Reads the stored picture once.
  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final stored = await _preferences.getString(_key);
      if (stored == null) return;
      final bytes = base64Decode(stored);
      if (plainJpegSize(bytes) != null) picture.value = bytes;
    } on Object {
      // Unreadable: no picture.
    }
  }

  /// Stores [value] and uses it at once; `null` removes it. Returns false
  /// when the device could not store it (it holds until the app restarts).
  Future<bool> save(Uint8List? value) async {
    picture.value = value;
    use.value = true;
    try {
      if (value == null) {
        await _preferences.remove(_key);
      } else {
        await _preferences.setString(_key, base64Encode(value));
      }
      return true;
    } on Object {
      return false;
    }
  }
}

/// The square of a picture that becomes the avatar: [zoom] 1 is the largest
/// square that fits, [x] and [y] (0 to 1) move it.
@immutable
class AvatarCrop {
  /// Creates the crop; the middle of the picture by default.
  const AvatarCrop({this.zoom = 1, this.x = 0.5, this.y = 0.5});

  static const maxZoom = 5.0;

  final double zoom;
  final double x;
  final double y;

  /// A copy within the limits.
  AvatarCrop copyWith({double? zoom, double? x, double? y}) => AvatarCrop(
    zoom: (zoom ?? this.zoom).clamp(1, maxZoom).toDouble(),
    x: (x ?? this.x).clamp(0, 1).toDouble(),
    y: (y ?? this.y).clamp(0, 1).toDouble(),
  );

  /// The square within a picture of [size].
  Rect rectIn(Size size) {
    final side = size.shortestSide / zoom;
    return Rect.fromLTWH(
      (size.width - side) * x,
      (size.height - side) * y,
      side,
      side,
    );
  }
}

/// Draws [crop] of [source] at 256 × 256 and encodes it anew as a JPEG within
/// the size limit. Only pixels survive: no EXIF, no place, no device.
Future<Uint8List> encodeAvatar(ui.Image source, AvatarCrop crop) async {
  const side = PlayerAvatars.maxSide;
  const target = Rect.fromLTWH(0, 0, side * 1.0, side * 1.0);
  final recorder = ui.PictureRecorder();
  Canvas(recorder)
    // A JPEG has no transparency.
    ..drawRect(target, Paint()..color = const Color(0xFFFFFFFF))
    ..drawImageRect(
      source,
      crop.rectIn(Size(source.width * 1.0, source.height * 1.0)),
      target,
      Paint()..filterQuality = FilterQuality.medium,
    );
  final small = await recorder.endRecording().toImage(side, side);
  final data = await small.toByteData();
  small.dispose();
  final pixels = img.Image.fromBytes(
    width: side,
    height: side,
    bytes: data!.buffer,
    numChannels: 4,
  );
  for (var quality = 85; ; quality -= 10) {
    final jpeg = img.encodeJpg(pixels, quality: quality);
    if (jpeg.length <= PlayerAvatars.maxBytes || quality <= 15) return jpeg;
  }
}

/// The section in the settings: show, choose, remove.
class AvatarChoice extends StatefulWidget {
  /// Creates the section.
  const AvatarChoice({this.pick, super.key});

  /// Replaces the file picker (tests).
  @visibleForTesting
  final Future<Uint8List?> Function()? pick;

  @override
  State<AvatarChoice> createState() => _AvatarChoiceState();
}

class _AvatarChoiceState extends State<AvatarChoice> {
  final _settings = AvatarSettings.instance;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_settings.load());
  }

  Future<Uint8List?> _pickFile() async =>
      (await FilePicker.pickFile(type: FileType.image))?.readAsBytes();

  Future<void> _choose() async {
    setState(() => _error = null);
    ui.Image? image;
    try {
      final raw = await (widget.pick ?? _pickFile)();
      if (raw == null) return;
      // Decoded smaller than a camera picture; turned upright by the codec.
      final codec = await ui.instantiateImageCodecWithSize(
        await ui.ImmutableBuffer.fromUint8List(raw),
        getTargetSize: (width, height) {
          final scale = math.min(1, 1600 / math.max(width, height));
          return ui.TargetImageSize(
            width: math.max(1, (width * scale).round()),
            height: math.max(1, (height * scale).round()),
          );
        },
      );
      image = (await codec.getNextFrame()).image;
      codec.dispose();
    } on Object {
      if (mounted) {
        setState(() => _error = context.tr('Das Bild lässt sich nicht lesen.'));
      }
      return;
    }
    if (!mounted) {
      image.dispose();
      return;
    }
    final source = image;
    final jpeg = await showDialog<Uint8List>(
      context: context,
      builder: (_) => AvatarCropDialog(image: source),
    );
    // The closing dialog still paints the picture for a moment.
    Timer(const Duration(seconds: 1), source.dispose);
    if (jpeg == null) return;
    final stored = await _settings.save(jpeg);
    if (!stored && mounted) {
      setState(
        () => _error = context.tr(
          'Das Bild gilt nur, bis du Quizmo schließt: Es konnte nicht gespeichert werden.',
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return ValueListenableBuilder<Uint8List?>(
      valueListenable: _settings.picture,
      builder: (context, picture, _) => Padding(
        padding: const EdgeInsets.symmetric(vertical: QuizmoSpace.md),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Semantics(
              image: true,
              label: picture == null
                  ? context.tr('Noch kein Bild')
                  : context.tr('Dein Bild'),
              child: CircleAvatar(
                key: const ValueKey('settings-avatar'),
                radius: 32,
                backgroundColor: theme.colorScheme.surfaceContainerHighest,
                foregroundImage: picture == null ? null : MemoryImage(picture),
                child: Icon(
                  Icons.person_outline,
                  size: 32,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
            ),
            const SizedBox(width: QuizmoSpace.lg),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.tr(
                      'Steht neben deinem Namen, in jedem Quiz und jeder Meme-Party. Alle Mitspielenden und der TV sehen es. Ort und Kameradaten werden entfernt.',
                    ),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: QuizmoSpace.sm),
                  Wrap(
                    spacing: QuizmoSpace.sm,
                    runSpacing: QuizmoSpace.sm,
                    children: [
                      OutlinedButton.icon(
                        key: const ValueKey('settings-avatar-choose'),
                        onPressed: _choose,
                        icon: const Icon(Icons.add_a_photo_outlined),
                        label: Text(
                          picture == null
                              ? context.tr('Bild wählen')
                              : context.tr('Anderes Bild'),
                        ),
                      ),
                      if (picture != null)
                        TextButton.icon(
                          key: const ValueKey('settings-avatar-remove'),
                          onPressed: () => _settings.save(null),
                          icon: const Icon(Icons.delete_outline),
                          label: Text(context.tr('Entfernen')),
                        ),
                    ],
                  ),
                  if (_error case final error?)
                    Padding(
                      padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                      child: Text(
                        error,
                        style: TextStyle(color: theme.colorScheme.error),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Picks the square: drag the picture, or use the three sliders (keyboard).
class AvatarCropDialog extends StatefulWidget {
  /// Creates the dialog for [image].
  const AvatarCropDialog({required this.image, super.key});

  final ui.Image image;

  @override
  State<AvatarCropDialog> createState() => _AvatarCropDialogState();
}

class _AvatarCropDialogState extends State<AvatarCropDialog> {
  static const _preview = 220.0;

  var _crop = const AvatarCrop();
  var _busy = false;

  Size get _size => Size(widget.image.width * 1.0, widget.image.height * 1.0);

  void _drag(DragUpdateDetails details) {
    final rect = _crop.rectIn(_size);
    final perPixel = rect.width / _preview;
    double moved(double position, double delta, double room) =>
        room <= 0 ? position : position - delta * perPixel / room;
    setState(
      () => _crop = _crop.copyWith(
        x: moved(_crop.x, details.delta.dx, _size.width - rect.width),
        y: moved(_crop.y, details.delta.dy, _size.height - rect.height),
      ),
    );
  }

  Future<void> _take() async {
    setState(() => _busy = true);
    final jpeg = await encodeAvatar(widget.image, _crop);
    if (mounted) Navigator.of(context).pop(jpeg);
  }

  @override
  Widget build(BuildContext context) {
    Widget slider(
      String key,
      IconData icon,
      String label,
      double value,
      double min,
      double max,
      ValueChanged<double>? onChanged,
    ) => Row(
      children: [
        Icon(icon, size: 20),
        Expanded(
          child: Semantics(
            label: label,
            child: Slider(
              key: ValueKey('avatar-$key'),
              value: value,
              min: min,
              max: max,
              divisions: 20,
              onChanged: onChanged,
            ),
          ),
        ),
      ],
    );
    final rect = _crop.rectIn(_size);
    return AlertDialog(
      title: Text(context.tr('Ausschnitt wählen')),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              GestureDetector(
                onPanUpdate: _drag,
                child: ClipOval(
                  child: CustomPaint(
                    size: const Size.square(_preview),
                    painter: _CropPainter(widget.image, _crop),
                  ),
                ),
              ),
              const SizedBox(height: QuizmoSpace.md),
              slider(
                'zoom',
                Icons.zoom_in,
                context.tr('Vergrößern'),
                _crop.zoom,
                1,
                AvatarCrop.maxZoom,
                (value) => setState(() => _crop = _crop.copyWith(zoom: value)),
              ),
              slider(
                'x',
                Icons.swap_horiz,
                context.tr('Nach links oder rechts'),
                _crop.x,
                0,
                1,
                _size.width - rect.width < 1
                    ? null
                    : (value) =>
                          setState(() => _crop = _crop.copyWith(x: value)),
              ),
              slider(
                'y',
                Icons.swap_vert,
                context.tr('Nach oben oder unten'),
                _crop.y,
                0,
                1,
                _size.height - rect.height < 1
                    ? null
                    : (value) =>
                          setState(() => _crop = _crop.copyWith(y: value)),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(context.tr('Abbrechen')),
        ),
        FilledButton(
          key: const ValueKey('avatar-take'),
          style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
          onPressed: _busy ? null : _take,
          child: Text(context.tr('Übernehmen')),
        ),
      ],
    );
  }
}

class _CropPainter extends CustomPainter {
  const _CropPainter(this.image, this.crop);

  final ui.Image image;
  final AvatarCrop crop;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawImageRect(
    image,
    crop.rectIn(Size(image.width * 1.0, image.height * 1.0)),
    Offset.zero & size,
    Paint()..filterQuality = FilterQuality.medium,
  );

  @override
  bool shouldRepaint(_CropPainter old) =>
      old.image != image || old.crop != crop;
}

/// The row in the join form: the own picture goes along, or stays at home
/// for this session. Nothing without a picture.
class AvatarJoinSwitch extends StatefulWidget {
  /// Creates the row.
  const AvatarJoinSwitch({super.key});

  @override
  State<AvatarJoinSwitch> createState() => _AvatarJoinSwitchState();
}

class _AvatarJoinSwitchState extends State<AvatarJoinSwitch> {
  final _settings = AvatarSettings.instance;

  @override
  void initState() {
    super.initState();
    unawaited(_settings.load());
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: _settings.changes,
    builder: (context, _) {
      final picture = _settings.picture.value;
      if (picture == null) return const SizedBox.shrink();
      return SwitchListTile(
        key: const ValueKey('join-avatar'),
        contentPadding: EdgeInsets.zero,
        secondary: ExcludeSemantics(
          child: AvatarCircle(
            size: 40,
            name: '',
            picture: Image.memory(picture, fit: BoxFit.cover),
          ),
        ),
        title: Text(context.tr('Mit meinem Bild beitreten')),
        value: _settings.use.value,
        onChanged: (value) => _settings.use.value = value,
      );
    },
  );
}
