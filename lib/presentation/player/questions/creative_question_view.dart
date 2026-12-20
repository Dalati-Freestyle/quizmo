/// Player input of a creative task (#101): draw with finger, stylus or
/// mouse, or take/choose a photo; text is the keyboard alternative.
library;

import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:image/image.dart' as img;

import '../../../core/models/models.dart';
import '../../common/claim_drag.dart';
import '../../l10n/app_localizations.dart';

/// What a player hands in: picture bytes or text.
typedef CreativeSubmit = Future<void> Function({
  Uint8List? bytes,
  String mimeType,
  String text,
});

class CreativeQuestionView extends StatefulWidget {
  const CreativeQuestionView({
    required this.question,
    required this.enabled,
    required this.onSubmit,
    this.submitted = false,
    super.key,
  });

  final CreativeQuestion question;
  final bool enabled;
  final CreativeSubmit onSubmit;
  final bool submitted;

  @override
  State<CreativeQuestionView> createState() => _CreativeQuestionViewState();
}

class _Stroke {
  _Stroke(this.color, this.width);
  final Color color;
  final double width;
  final List<Offset> points = [];
}

class _CreativeQuestionViewState extends State<CreativeQuestionView> {
  final List<_Stroke> _strokes = [];

  /// The stroke being drawn and its finger; further fingers are ignored.
  _Stroke? _current;
  int? _pointer;
  Color _color = Colors.black;
  double _width = 6;
  final _text = TextEditingController();
  Uint8List? _photo;
  bool _sending = false;
  String? _error;
  static const _canvas = Size(600, 450);

  static const _colors = [
    ('Schwarz', Colors.black),
    ('Rot', Colors.red),
    ('Blau', Colors.blue),
    ('Grün', Colors.green),
    ('Orange', Colors.orange),
    ('Lila', Colors.purple),
  ];

  void _startStroke(int pointer, Offset point) {
    if (_pointer != null) return;
    _pointer = pointer;
    final stroke = _Stroke(_color, _width)..points.add(point);
    _current = stroke;
    setState(() => _strokes.add(stroke));
  }

  void _endStroke(PointerEvent event) {
    if (event.pointer != _pointer) return;
    _pointer = null;
    _current = null;
  }

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<Uint8List> _drawingPng() async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder);
    canvas.drawRect(Offset.zero & _canvas, Paint()..color = Colors.white);
    _DrawingPainter(_strokes).paint(canvas, _canvas);
    final image = await recorder.endRecording().toImage(
      _canvas.width.toInt(),
      _canvas.height.toInt(),
    );
    final data = await image.toByteData(format: ui.ImageByteFormat.png);
    return data!.buffer.asUint8List();
  }

  Future<void> _pickPhoto() async {
    final file = await FilePicker.pickFile(type: FileType.image);
    if (file == null) return;
    final raw = await file.readAsBytes();
    final decoded = img.decodeImage(raw);
    if (decoded == null) {
      setState(() => _error = context.tr('Das Bild lässt sich nicht lesen.'));
      return;
    }
    // Small enough for the trip to the host, sharp enough for the TV.
    final resized = decoded.width > 1024 || decoded.height > 1024
        ? (decoded.width >= decoded.height
              ? img.copyResize(decoded, width: 1024)
              : img.copyResize(decoded, height: 1024))
        : decoded;
    setState(() {
      _photo = img.encodeJpg(resized, quality: 75);
      _error = null;
    });
  }

  Future<void> _send({bool asText = false}) async {
    setState(() {
      _sending = true;
      _error = null;
    });
    try {
      if (asText) {
        await widget.onSubmit(text: _text.text.trim());
      } else if (widget.question.creativeKind == CreativeKind.photo) {
        await widget.onSubmit(bytes: _photo, mimeType: 'image/jpeg');
      } else {
        await widget.onSubmit(
          bytes: await _drawingPng(),
          mimeType: 'image/png',
        );
      }
    } on Object catch (error) {
      if (mounted) setState(() => _error = '$error');
    } finally {
      if (mounted) setState(() => _sending = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final enabled = widget.enabled && !_sending;
    final drawing = widget.question.creativeKind == CreativeKind.drawing;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (drawing) ...[
          AspectRatio(
            aspectRatio: _canvas.aspectRatio,
            child: LayoutBuilder(
              builder: (context, constraints) {
                final scale = _canvas.width / constraints.maxWidth;
                Offset local(Offset position) => position * scale;
                return Semantics(
                  label: context.tr('Zeichenfläche'),
                  // Raw pointer events on a claimed area: a stroke starts at
                  // once, and an upright one does not scroll the page.
                  child: ClaimDrag(
                    enabled: enabled,
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: enabled
                          ? (event) => _startStroke(
                              event.pointer,
                              local(event.localPosition),
                            )
                          : null,
                      onPointerMove: enabled
                          ? (event) {
                              if (event.pointer != _pointer) return;
                              setState(
                                () => _current?.points.add(
                                  local(event.localPosition),
                                ),
                              );
                            }
                          : null,
                      onPointerUp: _endStroke,
                      onPointerCancel: _endStroke,
                      child: ClipRect(
                        child: DecoratedBox(
                          decoration: BoxDecoration(
                            color: Colors.white,
                            border: Border.all(color: Colors.grey),
                          ),
                          child: CustomPaint(
                            painter: _DrawingPainter(_strokes, 1 / scale),
                            size: Size.infinite,
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              for (final (name, color) in _colors)
                IconButton(
                  tooltip: context.tr(name),
                  isSelected: _color == color,
                  onPressed: () => setState(() => _color = color),
                  icon: Icon(Icons.circle_outlined, color: color),
                  selectedIcon: Icon(Icons.circle, color: color),
                ),
              IconButton(
                tooltip: context.tr('Dicker Stift'),
                isSelected: _width > 6,
                onPressed: () => setState(() => _width = _width > 6 ? 6 : 14),
                icon: const Icon(Icons.line_weight),
              ),
              IconButton(
                tooltip: context.tr('Letzten Strich entfernen'),
                onPressed: _strokes.isEmpty
                    ? null
                    : () => setState(_strokes.removeLast),
                icon: const Icon(Icons.undo),
              ),
              IconButton(
                tooltip: context.tr('Alles löschen'),
                onPressed: _strokes.isEmpty
                    ? null
                    : () => setState(_strokes.clear),
                icon: const Icon(Icons.delete_outline),
              ),
            ],
          ),
        ] else ...[
          if (_photo case final photo?)
            Image.memory(photo, height: 280, fit: BoxFit.contain),
          OutlinedButton.icon(
            key: const ValueKey('creative-photo'),
            onPressed: enabled ? _pickPhoto : null,
            icon: const Icon(Icons.photo_camera_outlined),
            label: Text(context.tr('Foto aufnehmen oder auswählen')),
          ),
        ],
        const SizedBox(height: 8),
        FilledButton.icon(
          key: const ValueKey('creative-send'),
          onPressed: enabled && (drawing ? _strokes.isNotEmpty : _photo != null)
              ? _send
              : null,
          icon: _sending
              ? const SizedBox.square(
                  dimension: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.send),
          label: Text(
            widget.submitted
                ? context.tr('Bild ersetzen')
                : context.tr('Bild abgeben'),
          ),
        ),
        const SizedBox(height: 12),
        // Keyboard and screen reader path.
        TextField(
          key: const ValueKey('creative-text'),
          controller: _text,
          enabled: enabled,
          maxLength: 200,
          decoration: InputDecoration(
            labelText: context.tr('Oder Text statt Bild'),
          ),
          onChanged: (_) => setState(() {}),
        ),
        TextButton(
          onPressed: enabled && _text.text.trim().isNotEmpty
              ? () => _send(asText: true)
              : null,
          child: Text(context.tr('Text abgeben')),
        ),
        if (_error case final error?)
          Text(
            error,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
      ],
    );
  }
}

class _DrawingPainter extends CustomPainter {
  _DrawingPainter(this.strokes, [this.scale = 1]);

  final List<_Stroke> strokes;
  final double scale;

  @override
  void paint(Canvas canvas, Size size) {
    for (final stroke in strokes) {
      final paint = Paint()
        ..color = stroke.color
        ..strokeWidth = stroke.width * scale
        ..strokeCap = StrokeCap.round
        ..strokeJoin = StrokeJoin.round
        ..style = PaintingStyle.stroke;
      if (stroke.points.length == 1) {
        canvas.drawCircle(
          stroke.points.single * scale,
          stroke.width * scale / 2,
          paint..style = PaintingStyle.fill,
        );
        continue;
      }
      final path = Path()
        ..moveTo(
          stroke.points.first.dx * scale,
          stroke.points.first.dy * scale,
        );
      for (final point in stroke.points.skip(1)) {
        path.lineTo(point.dx * scale, point.dy * scale);
      }
      canvas.drawPath(path, paint);
    }
  }

  @override
  bool shouldRepaint(_DrawingPainter old) => true;
}
