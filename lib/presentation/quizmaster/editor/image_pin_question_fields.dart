/// Editor of a picture question (#99): target areas set directly on the
/// picture (the first image of the question media) and the falloff of the
/// points.
library;

import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/pin_picture.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';

class ImagePinQuestionFields extends StatefulWidget {
  const ImagePinQuestionFields({
    required this.question,
    required this.media,
    required this.onChanged,
    this.showSolution = true,
    super.key,
  });

  final ImagePinQuestion question;

  /// The media of the question as they are being edited.
  final List<MediaAttachment> media;

  /// The changed kind specific fields, as JSON of the question.
  final ValueChanged<Map<String, Object?>> onChanged;
  final bool showSolution;

  @override
  State<ImagePinQuestionFields> createState() => _ImagePinQuestionFieldsState();
}

class _ImagePinQuestionFieldsState extends State<ImagePinQuestionFields> {
  late List<PinArea> _areas = [...?widget.question.areas];
  late double _falloff = widget.question.falloff;
  int? _selected;

  @override
  void initState() {
    super.initState();
    _selected = _areas.isEmpty ? null : 0;
  }

  void _changed() => widget.onChanged({
    'areas': widget.showSolution
        ? [for (final area in _areas) area.toJson()]
        : null,
    'falloff': _falloff,
  });

  PinArea _centered(
    double x,
    double y,
    double width,
    double height,
    PinShape shape,
  ) {
    final w = width.clamp(0.02, 1.0);
    final h = height.clamp(0.02, 1.0);
    final left = (x - w / 2).clamp(0.0, 1 - w);
    final top = (y - h / 2).clamp(0.0, 1 - h);
    return PinArea(
      left: left,
      top: top,
      right: left + w,
      bottom: top + h,
      shape: shape,
    );
  }

  void _update(int index, PinArea area) {
    setState(() => _areas[index] = area);
    _changed();
  }

  void _tap(double x, double y) {
    final index = _selected;
    if (index == null || index >= _areas.length) {
      setState(() {
        _areas = [..._areas, _centered(x, y, 0.15, 0.15, PinShape.ellipse)];
        _selected = _areas.length - 1;
      });
      _changed();
      return;
    }
    final area = _areas[index];
    _update(
      index,
      _centered(
        x,
        y,
        area.right - area.left,
        area.bottom - area.top,
        area.shape,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = ImagePinQuestion(
      id: widget.question.id,
      prompt: '',
      media: widget.media,
    );
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
      height: 1.45,
    );
    return PanelCard(
      title: context.tr('Stelle auf dem Bild'),
      icon: Icons.ads_click,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'Das erste Bild unter „Fragemedien“ ist das Bild, auf dem die Spielenden markieren. Tippe auf das Bild, um den gewählten Zielbereich dorthin zu setzen (ohne Auswahl entsteht ein neuer).',
            ),
            style: quiet,
          ),
          const SizedBox(height: QuizmoSpace.md),
          if (preview.picture == null)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(
                  Icons.error_outline,
                  size: 18,
                  color: theme.colorScheme.error,
                ),
                const SizedBox(width: QuizmoSpace.sm),
                Expanded(
                  child: Text(
                    context.tr('Ein Bild als Medium der Frage hinzufügen.'),
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
              ],
            )
          else if (widget.showSolution)
            PinPicture(
              question: preview,
              areas: _areas,
              maxHeight: 420,
              onTap: _tap,
              marks: [
                if (_selected case final index? when index < _areas.length)
                  PinMark(
                    x: _areas[index].centerX,
                    y: _areas[index].centerY,
                    color: theme.colorScheme.primary,
                    label: '${index + 1}',
                  ),
              ],
            ),
          if (widget.showSolution) ...[
            const SizedBox(height: QuizmoSpace.md),
            for (final (index, area) in _areas.indexed)
              Container(
                margin: const EdgeInsets.only(bottom: QuizmoSpace.sm),
                // The chosen area: filled and framed, next to its radio.
                decoration: BoxDecoration(
                  color: index == _selected
                      ? theme.colorScheme.secondaryContainer
                      : theme.colorScheme.surfaceContainer,
                  borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  border: Border.all(
                    color: index == _selected
                        ? theme.colorScheme.primary
                        : theme.colorScheme.outlineVariant,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.sm),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Radio<int>(
                            value: index,
                            // ignore: deprecated_member_use
                            groupValue: _selected,
                            // ignore: deprecated_member_use
                            onChanged: (value) =>
                                setState(() => _selected = value),
                          ),
                          Expanded(
                            child: Text(
                              context.tr('Bereich {0} · {1}', [
                                index + 1,
                                pinSpotLabel(area.centerX, area.centerY),
                              ]),
                            ),
                          ),
                          SegmentedButton<PinShape>(
                            showSelectedIcon: false,
                            segments: [
                              ButtonSegment(
                                value: PinShape.ellipse,
                                icon: const Icon(Icons.circle_outlined),
                                tooltip: context.tr('Ellipse'),
                              ),
                              ButtonSegment(
                                value: PinShape.rectangle,
                                icon: const Icon(Icons.crop_square),
                                tooltip: context.tr('Rechteck'),
                              ),
                            ],
                            selected: {area.shape},
                            onSelectionChanged: (value) => _update(
                              index,
                              PinArea(
                                left: area.left,
                                top: area.top,
                                right: area.right,
                                bottom: area.bottom,
                                shape: value.single,
                              ),
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr('Bereich entfernen'),
                            icon: const Icon(Icons.delete_outline),
                            onPressed: () {
                              setState(() {
                                _areas = [..._areas]..removeAt(index);
                                _selected = _areas.isEmpty ? null : 0;
                              });
                              _changed();
                            },
                          ),
                        ],
                      ),
                      _SizeSlider(
                        label: context.tr('Breite'),
                        value: area.right - area.left,
                        onChanged: (value) => _update(
                          index,
                          _centered(
                            area.centerX,
                            area.centerY,
                            value,
                            area.bottom - area.top,
                            area.shape,
                          ),
                        ),
                      ),
                      _SizeSlider(
                        label: context.tr('Höhe'),
                        value: area.bottom - area.top,
                        onChanged: (value) => _update(
                          index,
                          _centered(
                            area.centerX,
                            area.centerY,
                            area.right - area.left,
                            value,
                            area.shape,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('pin-add-area'),
                icon: const Icon(Icons.add),
                label: Text(context.tr('Zielbereich hinzufügen')),
                onPressed: () {
                  setState(() {
                    _areas = [
                      ..._areas,
                      _centered(0.5, 0.5, 0.2, 0.2, PinShape.ellipse),
                    ];
                    _selected = _areas.length - 1;
                  });
                  _changed();
                },
              ),
            ),
          ],
          const SizedBox(height: QuizmoSpace.sm),
          _SizeSlider(
            label: context.tr('Teilpunkte bis Abstand'),
            value: _falloff,
            min: 0,
            max: 0.5,
            onChanged: (value) {
              setState(() => _falloff = value);
              _changed();
            },
          ),
          Text(
            _falloff <= 0
                ? context.tr('Punkte nur für Markierungen im Zielbereich.')
                : context.tr(
                    'Volle Punkte im Zielbereich, danach weniger bis 0 Punkte bei {0} % der Bildgröße Abstand.',
                    [(_falloff * 100).round()],
                  ),
            style: quiet,
          ),
        ],
      ),
    );
  }
}

class _SizeSlider extends StatelessWidget {
  const _SizeSlider({
    required this.label,
    required this.value,
    required this.onChanged,
    this.min = 0.02,
    this.max = 1,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      SizedBox(
        width: 160,
        child: Text(
          '$label: ${(value * 100).round()} %',
          style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
        ),
      ),
      Expanded(
        child: Slider(
          value: value.clamp(min, max),
          min: min,
          max: max,
          divisions: ((max - min) * 100).round(),
          label: '${(value * 100).round()} %',
          onChanged: onChanged,
        ),
      ),
    ],
  );
}
