/// Cropping a meme template (#214): the whole picture with a frame on it that
/// moves and takes any size. The party's caption editor, the meme creator and
/// the template editor share it. The picture itself is never cut; only the
/// part to show is chosen.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../common/claim_drag.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import 'meme_box_controls.dart';
import 'meme_view.dart';

/// The whole [template] with the frame of [crop] to move and to size.
class MemeCropPicture extends StatelessWidget {
  /// Shows the picture.
  const MemeCropPicture({
    required this.template,
    required this.crop,
    required this.onChanged,
    super.key,
  });

  final MemeImage template;
  final MemeCrop crop;
  final ValueChanged<MemeCrop> onChanged;

  @override
  Widget build(BuildContext context) => MemeView(
    key: const ValueKey('meme-crop-picture'),
    imageId: template.id,
    template: template,
    boxes: const [],
    overlay: (context, size) =>
        _CropFrame(size: size, crop: crop, onChanged: onChanged),
  );
}

class _CropFrame extends StatefulWidget {
  const _CropFrame({
    required this.size,
    required this.crop,
    required this.onChanged,
  });

  final Size size;
  final MemeCrop crop;
  final ValueChanged<MemeCrop> onChanged;

  @override
  State<_CropFrame> createState() => _CropFrameState();
}

/// Raw pointer events like the text boxes: the frame follows the finger at
/// once, counted from where the drag started.
class _CropFrameState extends State<_CropFrame> {
  Offset? _start;
  MemeCrop? _original;

  /// Reach of a corner and the size of its mark.
  static const double _reach = 36;
  static const double _mark = 16;

  /// Alignment of the mark in its reach for a corner at [corner] of a side
  /// that is [side] long.
  static double _markAt(double corner, double side) {
    final start = (corner - _reach / 2).clamp(
      0.0,
      (side - _reach).clamp(0.0, double.infinity),
    );
    const room = _reach - _mark;
    return 2 * (corner - start - _mark / 2).clamp(0.0, room) / room - 1;
  }

  Widget _handle(
    String key,
    MemeCrop Function(MemeCrop crop, double dx, double dy) apply, {
    MouseCursor cursor = SystemMouseCursors.move,
    Widget? child,
  }) => MouseRegion(
    cursor: cursor,
    child: ClaimDrag(
      child: Listener(
        key: ValueKey('meme-crop-$key'),
        behavior: HitTestBehavior.opaque,
        onPointerDown: (event) {
          _start = event.position;
          _original = widget.crop;
        },
        onPointerMove: (event) {
          final (start, original) = (_start, _original);
          if (start == null || original == null) return;
          final moved = event.position - start;
          widget.onChanged(
            apply(
              original,
              moved.dx / widget.size.width,
              moved.dy / widget.size.height,
            ),
          );
        },
        onPointerUp: (_) => _start = _original = null,
        onPointerCancel: (_) => _start = _original = null,
        // The buttons below the picture do the same for keyboards and screen
        // readers.
        child: ExcludeSemantics(child: child ?? const SizedBox.expand()),
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final colors = QuizmoColors.of(context);
    final size = widget.size;
    final crop = widget.crop;
    final frame = Rect.fromLTRB(
      crop.left * size.width,
      crop.top * size.height,
      crop.right * size.width,
      crop.bottom * size.height,
    );
    return Stack(
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(
              painter: _CropShade(
                frame,
                line: colors.marquee,
                edge: colors.onMarquee,
              ),
            ),
          ),
        ),
        Positioned.fromRect(
          rect: frame,
          child: _handle('move', (crop, dx, dy) => crop.movedBy(dx, dy)),
        ),
        for (final (atLeft, atTop) in const [
          (true, true),
          (false, true),
          (true, false),
          (false, false),
        ])
          Positioned(
            // Whole even at the edge of the picture, which clips.
            left: ((atLeft ? frame.left : frame.right) - _reach / 2).clamp(
              0.0,
              (size.width - _reach).clamp(0.0, double.infinity),
            ),
            top: ((atTop ? frame.top : frame.bottom) - _reach / 2).clamp(
              0.0,
              (size.height - _reach).clamp(0.0, double.infinity),
            ),
            width: _reach,
            height: _reach,
            child: _handle(
              '${atTop ? 'top' : 'bottom'}-${atLeft ? 'left' : 'right'}',
              (crop, dx, dy) =>
                  crop.withCornerMoved(dx, dy, atLeft: atLeft, atTop: atTop),
              cursor: atLeft == atTop
                  ? SystemMouseCursors.resizeUpLeftDownRight
                  : SystemMouseCursors.resizeUpRightDownLeft,
              child: Align(
                // On the corner itself, also where the reach was moved in.
                alignment: Alignment(
                  _markAt(atLeft ? frame.left : frame.right, size.width),
                  _markAt(atTop ? frame.top : frame.bottom, size.height),
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: colors.marquee,
                    shape: BoxShape.circle,
                    border: Border.all(color: colors.onMarquee, width: 2),
                  ),
                  child: const SizedBox.square(dimension: _mark),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// Darkens what is cut off and draws the frame.
class _CropShade extends CustomPainter {
  const _CropShade(this.frame, {required this.line, required this.edge});

  final Rect frame;
  final Color line;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    canvas
      ..drawPath(
        Path.combine(
          PathOperation.difference,
          Path()..addRect(Offset.zero & size),
          Path()..addRect(frame),
        ),
        Paint()..color = const Color(0xA6000000),
      )
      // The accent on a dark hairline shows on any picture.
      ..drawRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 4
          ..color = edge,
      )
      ..drawRect(
        frame,
        Paint()
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2
          ..color = line,
      );
  }

  @override
  bool shouldRepaint(_CropShade old) =>
      old.frame != frame || old.line != line || old.edge != edge;
}

/// Buttons below a [MemeCropPicture]: the same without a pointer, the whole
/// picture again, done and cancel.
class MemeCropControls extends StatelessWidget {
  /// Controls the frame [crop].
  const MemeCropControls({
    required this.crop,
    required this.onChanged,
    required this.onDone,
    required this.onCancel,
    super.key,
  });

  final MemeCrop crop;
  final ValueChanged<MemeCrop> onChanged;
  final VoidCallback onDone;
  final VoidCallback onCancel;

  void _take(MemeTextBox box) {
    // The shared buttons know boxes, which may get smaller than a crop.
    final next = MemeCrop(
      left: box.left,
      top: box.top,
      right: box.right,
      bottom: box.bottom,
    );
    if (next.problem == null) onChanged(next);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          context.tr(
            'Zieh den Rahmen über den Teil, den dein Meme zeigen soll. Textfelder außerhalb rücken an den Rand.',
          ),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        Wrap(
          spacing: QuizmoSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            ...memeBoxMoveButtons(
              context,
              index: -1,
              box: MemeTextBox(
                left: crop.left,
                top: crop.top,
                right: crop.right,
                bottom: crop.bottom,
              ),
              onChanged: _take,
            ),
            TextButton.icon(
              key: const ValueKey('meme-crop-full'),
              onPressed: crop.isFull ? null : () => onChanged(MemeCrop.full),
              icon: const Icon(Icons.crop_free),
              label: Text(context.tr('Ganzes Bild')),
            ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.md),
        Wrap(
          spacing: QuizmoSpace.sm,
          runSpacing: QuizmoSpace.sm,
          children: [
            FilledButton.icon(
              key: const ValueKey('meme-crop-done'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: onDone,
              icon: const Icon(Icons.check),
              label: Text(context.tr('Zuschnitt übernehmen')),
            ),
            TextButton(
              key: const ValueKey('meme-crop-cancel'),
              onPressed: onCancel,
              child: Text(context.tr('Abbrechen')),
            ),
          ],
        ),
      ],
    );
  }
}
