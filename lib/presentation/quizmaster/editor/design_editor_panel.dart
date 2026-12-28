/// Editor panel for the look of a quiz (#97): logo, colours, font, contrast
/// warnings and saved designs.
library;

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/quiz_design_theme.dart';
import '../../common/quizmo_theme.dart';
import '../../l10n/app_localizations.dart';
import '../../settings/design_templates.dart';
import 'media_upload.dart';

/// Ready-made colours offered next to the hex input, named so that the
/// colour is never the only cue.
const List<(int, String)> kDesignSwatches = [
  (0x0B132B, 'Nachtblau'),
  (0x14213D, 'Marine'),
  (0x1B4332, 'Tannengrün'),
  (0x3C096C, 'Aubergine'),
  (0x2B2D42, 'Anthrazit'),
  (0xF8F9FA, 'Weiß'),
  (0xFAF3E0, 'Creme'),
  (0xFFB300, 'Gold'),
  (0xE63946, 'Signalrot'),
  (0x2A9D8F, 'Smaragd'),
  (0x4361EE, 'Königsblau'),
  (0xF72585, 'Magenta'),
];

/// Logo, accent and background colour, font and saved designs of [quiz].
class DesignEditorPanel extends StatelessWidget {
  /// Creates the panel.
  const DesignEditorPanel({
    required this.quiz,
    required this.onChanged,
    this.store,
    super.key,
  });

  /// The quiz being edited.
  final Quiz quiz;

  /// Receives the changed design.
  final ValueChanged<QuizDesign> onChanged;

  /// Saved designs; [DesignTemplateStore.instance] when `null`.
  final DesignTemplateStore? store;

  QuizDesign get _design => quiz.design;

  @override
  Widget build(BuildContext context) {
    final design = _design;
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final colors = QuizmoColors.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.45,
    );
    // Every part of the design is a block: its label, then its controls.
    // Blocks stand further apart than the lines inside one.
    const block = SizedBox(height: QuizmoSpace.lg);
    return PanelCard(
      key: const ValueKey('design-panel'),
      title: context.tr('Erscheinungsbild (optional)'),
      icon: Icons.palette_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.tr(
              'Logo, Farben und Schrift für TV und Spielergeräte. Ohne Angaben sieht alles aus wie gewohnt.',
            ),
            style: quiet,
          ),
          block,
          _LogoRow(design: design, onChanged: onChanged),
          block,
          _ColorRow(
            key: const ValueKey('design-accent'),
            label: context.tr('Akzentfarbe'),
            value: design.accentColor,
            onChanged: (color) => onChanged(
              color == null
                  ? design.copyWith(clearAccent: true)
                  : design.copyWith(accentColor: color),
            ),
          ),
          block,
          _ColorRow(
            key: const ValueKey('design-background'),
            label: context.tr('Hintergrundfarbe'),
            value: design.backgroundColor,
            onChanged: (color) => onChanged(
              color == null
                  ? design.copyWith(clearBackground: true)
                  : design.copyWith(backgroundColor: color),
            ),
          ),
          block,
          Text(context.tr('Schrift'), style: theme.textTheme.labelLarge),
          const SizedBox(height: QuizmoSpace.sm),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.xs,
            children: [
              for (final font in QuizFont.values)
                ChoiceChip(
                  key: ValueKey('design-font-${font.name}'),
                  label: Text(
                    context.tr(font.labelKey),
                    style: TextStyle(
                      fontFamily: quizFontFamilies[font]!.firstOrNull,
                      fontFamilyFallback: quizFontFamilies[font]!
                          .skip(1)
                          .toList(),
                    ),
                  ),
                  selected: design.font == font,
                  onSelected: (_) => onChanged(design.copyWith(font: font)),
                ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.xs),
          Text(
            context.tr(
              'Systemschriften: Ein Gerät ohne diese Schrift zeigt die Standardschrift.',
            ),
            style: quiet,
          ),
          block,
          _DesignPreview(design: design),
          // A warning never blocks saving, but it must not be overlooked:
          // its own ground, an icon and the words.
          for (final warning in design.warnings)
            Padding(
              padding: const EdgeInsets.only(top: QuizmoSpace.sm),
              child: DecoratedBox(
                decoration: BoxDecoration(
                  color: colors.warningContainer,
                  borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.md),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        Icons.warning_amber_rounded,
                        size: 20,
                        color: colors.onWarningContainer,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Expanded(
                        child: Text(
                          _warningText(context, warning),
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: colors.onWarningContainer,
                            height: 1.45,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          block,
          const Divider(),
          const SizedBox(height: QuizmoSpace.md),
          _TemplateRow(
            design: design,
            store: store ?? DesignTemplateStore.instance,
            onApply: onChanged,
          ),
          if (!design.isDefault) ...[
            const SizedBox(height: QuizmoSpace.xs),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: TextButton.icon(
                key: const ValueKey('design-reset'),
                onPressed: () => onChanged(QuizDesign.none),
                icon: const Icon(Icons.restart_alt),
                label: Text(context.tr('Normales Aussehen wiederherstellen')),
              ),
            ),
          ],
        ],
      ),
    );
  }

  static String _warningText(BuildContext context, DesignWarning warning) =>
      switch (warning) {
        LowAccentContrast(:final ratio) => context.tr(
          'Akzentfarbe und Hintergrund unterscheiden sich kaum (Kontrast {0}:1, empfohlen mindestens 3:1). Knöpfe sind schwer zu erkennen.',
          [ratio.toStringAsFixed(1)],
        ),
        LowTeamContrast(:final color, :final ratio) => context.tr(
          'Die Teamfarbe {0} ist auf diesem Hintergrund schwer zu erkennen (Kontrast {1}:1).',
          [context.tr(color.labelKey), ratio.toStringAsFixed(1)],
        ),
        AccentLikeTeamColor(:final vision, :final color) => context.tr(
          'Mit dem Farbsehen „{0}“ ist die Akzentfarbe kaum von der Teamfarbe {1} zu unterscheiden.',
          [context.tr(vision.labelKey), context.tr(color.labelKey)],
        ),
      };
}

class _LogoRow extends StatefulWidget {
  const _LogoRow({required this.design, required this.onChanged});

  final QuizDesign design;
  final ValueChanged<QuizDesign> onChanged;

  @override
  State<_LogoRow> createState() => _LogoRowState();
}

class _LogoRowState extends State<_LogoRow> {
  bool loading = false;

  Future<void> _pick() async {
    setState(() => loading = true);
    try {
      final file = await FilePicker.pickFile(
        type: FileType.custom,
        allowedExtensions: const ['png', 'jpg', 'jpeg', 'webp', 'svg'],
      );
      if (file == null || !mounted) return;
      final asset = await readMediaUpload(file);
      if (!asset.mimeType.startsWith('image/')) {
        throw const JsonContractException('Das Logo muss ein Bild sein.');
      }
      if (mounted) widget.onChanged(widget.design.copyWith(logo: asset));
    } on JsonContractException catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text(context.tr(error.message))));
      }
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final logo = widget.design.logo;
    // The label above, as in the other blocks: beside it the buttons have
    // no room in the side column of the editor.
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(context.tr('Logo'), style: theme.textTheme.labelLarge),
        const SizedBox(height: QuizmoSpace.sm),
        Wrap(
          spacing: QuizmoSpace.sm,
          runSpacing: QuizmoSpace.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            if (logo != null)
              // On a ground of its own, so a logo with a clear background
              // shows where it ends.
              DecoratedBox(
                decoration: BoxDecoration(
                  color: scheme.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(QuizmoRadius.sm),
                  border: Border.all(color: scheme.outlineVariant),
                ),
                child: Padding(
                  padding: const EdgeInsets.all(QuizmoSpace.xs),
                  child: DesignLogo(design: widget.design, height: 40),
                ),
              ),
            OutlinedButton.icon(
              key: const ValueKey('design-logo-pick'),
              onPressed: loading ? null : _pick,
              icon: const Icon(Icons.image_outlined),
              label: Text(
                logo == null
                    ? context.tr('Logo wählen')
                    : context.tr('Logo ersetzen'),
              ),
            ),
            if (logo != null)
              TextButton(
                key: const ValueKey('design-logo-remove'),
                onPressed: () =>
                    widget.onChanged(widget.design.copyWith(clearLogo: true)),
                child: Text(context.tr('Logo entfernen')),
              ),
          ],
        ),
      ],
    );
  }
}

class _ColorRow extends StatefulWidget {
  const _ColorRow({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String label;
  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  State<_ColorRow> createState() => _ColorRowState();
}

class _ColorRowState extends State<_ColorRow> {
  late final controller = TextEditingController(text: _text(widget.value));
  String? error;

  static String _text(int? value) => value == null ? '' : colorToHex(value);

  @override
  void didUpdateWidget(_ColorRow oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value &&
        colorFromHex(controller.text) != widget.value) {
      controller.text = _text(widget.value);
      error = null;
    }
  }

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  void _typed(String text) {
    if (text.trim().isEmpty) {
      setState(() => error = null);
      widget.onChanged(null);
      return;
    }
    final color = colorFromHex(text);
    setState(
      () => error = color == null ? context.tr('Format: #RRGGBB') : null,
    );
    if (color != null) widget.onChanged(color);
  }

  /// Diameter of a swatch and the gap between two.
  static const double _swatch = 32;
  static const double _gap = QuizmoSpace.sm;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // The label on its own line: next to the field a long one
        // ("Hintergrundfarbe") broke in the middle of the word.
        Text(widget.label, style: theme.textTheme.labelLarge),
        const SizedBox(height: QuizmoSpace.sm),
        Row(
          children: [
            SizedBox(
              width: 160,
              child: TextField(
                controller: controller,
                decoration: InputDecoration(
                  hintText: context.tr('Standard'),
                  errorText: error,
                  prefixIcon: widget.value == null
                      ? null
                      : Padding(
                          padding: const EdgeInsets.all(10),
                          child: DecoratedBox(
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              color: Color(0xFF000000 | widget.value!),
                              border: Border.all(color: scheme.outline),
                            ),
                            child: const SizedBox.square(dimension: 18),
                          ),
                        ),
                ),
                onChanged: _typed,
              ),
            ),
            const Spacer(),
            if (widget.value != null)
              TextButton(
                onPressed: () {
                  controller.clear();
                  setState(() => error = null);
                  widget.onChanged(null);
                },
                child: Text(context.tr('Standard')),
              ),
          ],
        ),
        const SizedBox(height: QuizmoSpace.sm),
        LayoutBuilder(
          builder: (context, constraints) {
            // All in one line where they fit, otherwise two even lines.
            final count = kDesignSwatches.length;
            double width(int perLine) =>
                perLine * _swatch + (perLine - 1) * _gap;
            final perLine = constraints.maxWidth >= width(count)
                ? count
                : (count / 2).ceil();
            return Align(
              alignment: AlignmentDirectional.centerStart,
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: width(perLine)),
                child: Wrap(
                  spacing: _gap,
                  runSpacing: _gap,
                  children: [
                    for (final (color, name) in kDesignSwatches)
                      Tooltip(
                        message: context.tr(name),
                        child: Semantics(
                          button: true,
                          selected: color == widget.value,
                          label: context.tr(name),
                          child: InkWell(
                            customBorder: const CircleBorder(),
                            onTap: () {
                              controller.text = colorToHex(color);
                              setState(() => error = null);
                              widget.onChanged(color);
                            },
                            // The chosen one has a strong ring and a check
                            // mark, not only its colour.
                            child: CircleAvatar(
                              radius: _swatch / 2,
                              backgroundColor: color == widget.value
                                  ? scheme.onSurface
                                  : scheme.outline,
                              child: CircleAvatar(
                                radius:
                                    _swatch / 2 -
                                    (color == widget.value ? 3 : 1),
                                backgroundColor: Color(0xFF000000 | color),
                                child: color == widget.value
                                    ? Icon(
                                        Icons.check,
                                        size: 16,
                                        color: prefersLightText(color)
                                            ? Colors.white
                                            : Colors.black,
                                      )
                                    : null,
                              ),
                            ),
                          ),
                        ),
                      ),
                  ],
                ),
              ),
            );
          },
        ),
      ],
    );
  }
}

/// A small sample of the design: background, text, a button and the team
/// colours.
class _DesignPreview extends StatelessWidget {
  const _DesignPreview({required this.design});

  final QuizDesign design;

  @override
  Widget build(BuildContext context) => QuizDesignTheme(
    design: design,
    child: Builder(
      builder: (context) {
        final theme = Theme.of(context);
        return Container(
          key: const ValueKey('design-preview'),
          padding: const EdgeInsets.all(QuizmoSpace.lg),
          decoration: BoxDecoration(
            color: theme.colorScheme.surface,
            borderRadius: BorderRadius.circular(QuizmoRadius.lg),
            border: Border.all(color: theme.colorScheme.outlineVariant),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  DesignLogo(design: design, height: 32),
                  if (design.logo != null)
                    const SizedBox(width: QuizmoSpace.md),
                  Expanded(
                    child: Text(
                      context.tr('Vorschau'),
                      style: theme.textTheme.titleLarge?.copyWith(
                        color: theme.colorScheme.onSurface,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: QuizmoSpace.md),
              // On its own line: the side column of the editor is narrow.
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton(
                  // The app theme stretches filled buttons to full width.
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
                  onPressed: () {},
                  child: Text(context.tr('Antwort senden')),
                ),
              ),
              const SizedBox(height: QuizmoSpace.sm),
              Wrap(
                spacing: QuizmoSpace.xs,
                runSpacing: QuizmoSpace.xs,
                children: [
                  for (final color in TeamColor.values.take(8))
                    Chip(
                      visualDensity: VisualDensity.compact,
                      avatar: CircleAvatar(
                        backgroundColor: paintedTeamColor(context, color.argb),
                      ),
                      label: Text(context.tr(color.labelKey)),
                    ),
                ],
              ),
            ],
          ),
        );
      },
    ),
  );
}

class _TemplateRow extends StatefulWidget {
  const _TemplateRow({
    required this.design,
    required this.store,
    required this.onApply,
  });

  final QuizDesign design;
  final DesignTemplateStore store;
  final ValueChanged<QuizDesign> onApply;

  @override
  State<_TemplateRow> createState() => _TemplateRowState();
}

class _TemplateRowState extends State<_TemplateRow> {
  List<DesignTemplate> templates = const [];

  @override
  void initState() {
    super.initState();
    _reload();
  }

  Future<void> _reload() async {
    final loaded = await widget.store.load();
    if (mounted) setState(() => templates = loaded);
  }

  Future<void> _save() async {
    final name = await showDialog<String>(
      context: context,
      builder: (context) => const _TemplateNameDialog(),
    );
    final trimmed = name?.trim() ?? '';
    if (trimmed.isEmpty) return;
    await widget.store.save(
      DesignTemplate(name: trimmed, design: widget.design),
    );
    await _reload();
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(context.tr('Design „{0}“ gespeichert.', [trimmed])),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) => Wrap(
    spacing: QuizmoSpace.sm,
    runSpacing: QuizmoSpace.sm,
    crossAxisAlignment: WrapCrossAlignment.center,
    children: [
      OutlinedButton.icon(
        key: const ValueKey('design-template-store'),
        onPressed: widget.design.isDefault ? null : _save,
        icon: const Icon(Icons.bookmark_add_outlined),
        label: Text(context.tr('Als Vorlage speichern')),
      ),
      // Saved designs: a tap applies one, the cross deletes it.
      for (final template in templates)
        InputChip(
          key: ValueKey('design-template-${template.name}'),
          avatar: const Icon(Icons.bookmark_outline),
          label: Text(template.name),
          tooltip: context.tr('Gespeichertes Design anwenden'),
          onPressed: () => widget.onApply(template.design),
          deleteButtonTooltipMessage: context.tr('Vorlage löschen: {0}', [
            template.name,
          ]),
          onDeleted: () async {
            await widget.store.delete(template.name);
            await _reload();
          },
        ),
    ],
  );
}

/// Asks for the name of a new design template; owns its text controller so
/// it lives as long as the closing animation.
class _TemplateNameDialog extends StatefulWidget {
  const _TemplateNameDialog();

  @override
  State<_TemplateNameDialog> createState() => _TemplateNameDialogState();
}

class _TemplateNameDialogState extends State<_TemplateNameDialog> {
  final controller = TextEditingController();

  @override
  void dispose() {
    controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr('Design als Vorlage speichern')),
    content: TextField(
      key: const ValueKey('design-template-name'),
      controller: controller,
      autofocus: true,
      decoration: InputDecoration(labelText: context.tr('Name')),
      onSubmitted: (value) => Navigator.of(context).pop(value),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(),
        child: Text(context.tr('Cancel')),
      ),
      FilledButton(
        key: const ValueKey('design-template-save'),
        // In a row with "Cancel": not stretched.
        style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
        onPressed: () => Navigator.of(context).pop(controller.text),
        child: Text(context.tr('Speichern')),
      ),
    ],
  );
}
