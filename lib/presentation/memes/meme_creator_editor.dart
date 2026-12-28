/// Captions one template without a party (#206): the picture stays in sight,
/// its text boxes are filled, moved, styled, removed or added, and the result
/// is saved or shared as a picture file.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/data/export_names.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../quizmaster/editor/quiz_library_cubit.dart';
import 'meme_box_controls.dart';
import 'meme_cropper.dart';
import 'meme_file_transfer.dart';
import 'meme_keep_dialog.dart';
import 'meme_library_access.dart';
import 'meme_render.dart';
import 'meme_server_access.dart';
import 'meme_share.dart';
import 'meme_video_encoder.dart';
import 'meme_video_frames.dart';
import 'meme_view.dart';

/// Saves the file of a finished meme; `false` on cancel.
typedef MemeSaver = Future<bool> Function(
  String fileName,
  Uint8List bytes,
  String mimeType,
);

/// One text of the meme: its box and what is written in it.
class _MemeText {
  _MemeText(this.box);

  MemeTextBox box;
  final controller = TextEditingController();

  /// Finds the field in the list when its box is touched on the picture.
  final anchor = GlobalKey();
}

/// The editor for [template].
class MemeCreatorEditor extends StatefulWidget {
  /// Opens the editor. [own] marks a picture of this device that is in no set
  /// yet.
  const MemeCreatorEditor({
    required this.template,
    required this.quizLibrary,
    this.own = false,
    this.save,
    super.key,
  });

  /// The template, without bytes for one of the server.
  final MemeImage template;

  /// The quiz library: quizzes follow a set that gets the own picture.
  final QuizLibraryCubit Function() quizLibrary;

  final bool own;

  /// Replaces the save dialog (tests).
  @visibleForTesting
  final MemeSaver? save;

  @override
  State<MemeCreatorEditor> createState() => _MemeCreatorEditorState();
}

class _MemeCreatorEditorState extends State<MemeCreatorEditor> {
  late final List<_MemeText> texts = [
    for (final box in widget.template.effectiveBoxes) _text(box),
  ];

  /// Removed boxes; their controllers live until the page closes.
  final _gone = <_MemeText>[];

  /// The box marked on the picture, and the one whose look is open.
  int? selected;
  int? open;
  bool busy = false;

  /// The part of the picture the meme shows (#214), `null`: all of it.
  late MemeCrop? crop = widget.template.crop;

  /// The frame while cropping.
  MemeCrop? _cropping;

  /// The own picture went into the library / was offered to it.
  bool kept = false;
  bool asked = false;

  /// Counts the changes: what was exported stays valid until the next one.
  int _revision = 0;
  int _exported = 0;
  (int, MemeMotion, MemeFile)? _rendered;

  /// The format of a moving meme.
  MemeMotion motion = MemeMotion.mp4;

  MemeImage get template => widget.template;

  bool get dirty => _revision != _exported;

  /// Where the frames of a video cannot be read, its poster is saved, and
  /// without one there is nothing to draw on.
  bool get _stillOnly => template.isVideo && !canReadVideoFrames;
  bool get _unsavable => _stillOnly && template.poster == null;

  /// A frame that is not taken yet would be missing in the file.
  bool get _blocked => busy || _unsavable || _cropping != null;

  _MemeText _text(MemeTextBox box) {
    final text = _MemeText(box);
    var last = '';
    text.controller.addListener(() {
      // The cursor moves without a change.
      if (text.controller.text == last) return;
      last = text.controller.text;
      _changed();
    });
    return text;
  }

  void _changed([VoidCallback? change]) => setState(() {
    change?.call();
    _revision++;
  });

  @override
  void dispose() {
    for (final text in [...texts, ..._gone]) {
      text.controller.dispose();
    }
    super.dispose();
  }

  String _label(int index) => texts[index].box.hint.isEmpty
      ? context.tr('Text {0}', [index + 1])
      : texts[index].box.hint;

  void _add() {
    if (texts.length >= memeMaxBoxes) return;
    _changed(() {
      texts.add(
        _text(
          const MemeTextBox(left: 0.25, top: 0.4, right: 0.75, bottom: 0.56),
        ),
      );
      selected = texts.length - 1;
      open = null;
    });
    _reveal(texts.length - 1);
  }

  void _remove(int index) => _changed(() {
    _gone.add(texts.removeAt(index));
    selected = null;
    open = null;
  });

  /// Takes the frame: the texts keep their place on the picture.
  void _takeCrop() => _changed(() {
    final next = _cropping!;
    final moved = remapMemeBoxes(
      [for (final text in texts) text.box],
      from: crop,
      to: next,
    );
    for (final (index, box) in moved.indexed) {
      texts[index].box = box;
    }
    crop = next.isFull ? null : next;
    _cropping = null;
  });

  void _moveCrop(MemeCrop next) => setState(() => _cropping = next);

  void _reveal(int index) => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted || index >= texts.length) return;
    final field = texts[index].anchor.currentContext;
    if (field == null) return;
    unawaited(
      Scrollable.ensureVisible(
        field,
        alignment: 0.1,
        duration: QuizmoMotion.reduced(context)
            ? Duration.zero
            : QuizmoMotion.fast,
      ),
    );
  });

  void _tell(String message) => ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(SnackBar(content: Text(message)));

  /// The meme as a file; rendered once per state, so a second tap shares at
  /// once.
  Future<MemeFile> _render() async {
    final revision = _revision;
    final format = motion;
    if (_rendered case (final known, final made, final file)
        when known == revision && made == format) {
      return file;
    }
    final boxes = [for (final text in texts) text.box];
    final words = [for (final text in texts) text.controller.text];
    final shown = crop;
    final picture = template.asset.hasData
        ? template
        : await MemeServerAccess.instance.loadPicture(
            template.id,
            template: template,
          );
    final file = await renderMemeFile(
      template: picture,
      boxes: boxes,
      texts: words,
      crop: shown,
      motion: format,
    );
    if (file.frozen && picture.stillBytes == null) {
      throw StateError('The video cannot be read and has no poster.');
    }
    _rendered = (revision, format, file);
    return file;
  }

  Future<void> _export(
    Future<bool> Function(String fileName, MemeFile file) deliver,
  ) async {
    if (busy) return;
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => busy = true);
    var done = false;
    try {
      final revision = _revision;
      final file = await _render();
      if (!mounted) return;
      done = await deliver(
        timestampedFileName(
          template.name,
          '.${file.extension}',
          fallback: 'meme',
        ),
        file,
      );
      if (done) _exported = revision;
    } on Object {
      if (mounted) _tell(context.tr('Das Meme konnte nicht erstellt werden.'));
    } finally {
      if (mounted) setState(() => busy = false);
    }
    // Asked once, when the meme is done; the button stays for later.
    if (done && mounted && widget.own && !kept && !asked) await _keep();
  }

  Future<void> _save() => _export((name, file) async {
    final saver = widget.save;
    final saved = saver != null
        ? await saver(name, file.bytes, file.mimeType)
        : await saveMemeFile(
            name,
            file.bytes,
            mimeType: file.mimeType,
            dialogTitle: context.tr('Meme speichern'),
          );
    if (saved && mounted) _tell(context.tr(memeSavedText(file)));
    return saved;
  });

  Future<void> _share(BuildContext button) => _export((name, file) async {
    final box = button.mounted ? button.findRenderObject() as RenderBox? : null;
    final outcome = await shareMemeFile(
      name,
      file.bytes,
      mimeType: file.mimeType,
      origin: box == null ? null : box.localToGlobal(Offset.zero) & box.size,
    );
    if (outcome == MemeShareOutcome.failed && mounted) {
      // A browser wants a fresh tap after a long export; the file is ready.
      _tell(
        kIsWeb
            ? context.tr(
                'Dein Meme ist fertig. Tippe noch einmal auf „Teilen“ oder speichere es.',
              )
            : context.tr('Teilen hat nicht geklappt. Speichere das Meme.'),
      );
    }
    if (memeSharedNote(file) case final note?
        when outcome == MemeShareOutcome.shared && mounted) {
      _tell(context.tr(note));
    }
    return outcome == MemeShareOutcome.shared;
  });

  /// Offers to take the own picture with its boxes into the library.
  Future<void> _keep() async {
    asked = true;
    try {
      final library = await MemeLibraryAccess.instance.load();
      if (!mounted) return;
      final choice = await askToKeepMeme(
        context,
        library: library,
        name: template.name,
      );
      if (choice == null || !mounted) return;
      final boxes = [for (final text in texts) text.box];
      final shown = crop;
      final quizzes = widget.quizLibrary();
      await quizzes.load();
      MemeSet? into;
      await MemeLibraryAccess.instance.update(
        (library) {
          final (next, set) = library.withOwnTemplate(
            template.copyWith(name: choice.name),
            boxes,
            setId: choice.setId,
            newSetName: choice.newSetName,
            crop: shown,
          );
          into = set;
          return next;
        },
        quizzes: quizzes.state.quizzes,
        followQuizzes: quizzes.saveVersions,
      );
      if (!mounted) return;
      setState(() => kept = true);
      _tell(context.tr('Die Vorlage liegt jetzt im Set „{0}“.', [into!.name]));
    } on Object catch (error) {
      if (!mounted) return;
      _tell(
        context.tr('Aufnehmen fehlgeschlagen: {0}', [context.tr('$error')]),
      );
    }
  }

  Future<void> _leave() async {
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.tr('Meme verwerfen?')),
        content: Text(context.tr('Dein Meme ist noch nicht gespeichert.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.tr('Weiter bearbeiten')),
          ),
          FilledButton(
            key: const ValueKey('meme-creator-discard'),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.tr('Verwerfen')),
          ),
        ],
      ),
    );
    if ((discard ?? false) && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final wide = MediaQuery.sizeOf(context).width >= 720;
    return PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) unawaited(_leave());
      },
      child: Scaffold(
        appBar: AppBar(
          title: Text(
            template.name.isEmpty
                ? context.tr('Meme erstellen')
                : template.name,
          ),
        ),
        body: SafeArea(
          child: LayoutBuilder(
            builder: (context, constraints) => wide
                ? Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Expanded(
                        child: Padding(
                          padding: const EdgeInsets.all(QuizmoSpace.lg),
                          child: Center(child: _picture()),
                        ),
                      ),
                      SizedBox(
                        width: math.min(420, constraints.maxWidth / 2),
                        child: _fields(),
                      ),
                    ],
                  )
                // The picture stays in sight above the keyboard.
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ConstrainedBox(
                        constraints: BoxConstraints(
                          maxHeight: constraints.maxHeight * 0.48,
                        ),
                        child: Padding(
                          padding: const EdgeInsets.all(QuizmoSpace.md),
                          child: Center(heightFactor: 1, child: _picture()),
                        ),
                      ),
                      Expanded(child: _fields()),
                    ],
                  ),
          ),
        ),
        // Behind the keyboard while writing, so the fields have the room, and
        // never under a message.
        bottomNavigationBar: SafeArea(
          child: Align(
            alignment: AlignmentDirectional.centerEnd,
            heightFactor: 1,
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: wide ? 420 : double.infinity,
              ),
              child: _actions(),
            ),
          ),
        ),
      ),
    );
  }

  Widget _picture() => MemeServerPictures(
    enabled: true,
    child: MemeFrame(
      child: _cropping != null
          ? MemeCropPicture(
              template: template,
              crop: _cropping!,
              onChanged: _moveCrop,
            )
          : MemeView(
              key: const ValueKey('meme-creator-picture'),
              imageId: template.id,
              template: template,
              crop: crop,
              // An empty box says which field fills it.
              boxes: [
                for (final (index, text) in texts.indexed)
                  text.box.hint.isEmpty && text.box.defaultText.isEmpty
                      ? text.box.copyWith(hint: _label(index))
                      : text.box,
              ],
              texts: [for (final text in texts) text.controller.text],
              showHints: true,
              overlay: (context, size) => MemeBoxesOverlay(
                size: size,
                boxes: [for (final text in texts) text.box],
                selected: selected,
                onSelect: (index) {
                  if (index == selected) return;
                  setState(() => selected = index);
                  _reveal(index);
                },
                onChanged: (index, box) =>
                    _changed(() => texts[index].box = box),
              ),
            ),
    ),
  );

  Widget _fields() {
    if (_cropping case final cropping?) {
      return SingleChildScrollView(
        padding: const EdgeInsets.all(QuizmoSpace.lg),
        child: MemeCropControls(
          crop: cropping,
          onChanged: _moveCrop,
          onDone: _takeCrop,
          onCancel: () => setState(() => _cropping = null),
        ),
      );
    }
    final theme = Theme.of(context);
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: theme.colorScheme.onSurfaceVariant,
    );
    return SingleChildScrollView(
      key: const ValueKey('meme-creator-fields'),
      padding: const EdgeInsets.all(QuizmoSpace.lg),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (_stillOnly) ...[
            Text(
              _unsavable
                  ? context.tr(
                      'Dieses Video hat kein Vorschaubild und lässt sich in der App nicht als Meme speichern.',
                    )
                  : context.tr(
                      'In der App wird aus diesem Video ein Standbild.',
                    ),
              style: quiet,
            ),
            const SizedBox(height: QuizmoSpace.lg),
          ],
          if (memeMoves(template) && !_stillOnly) ...[
            _motionChoice(quiet),
            const SizedBox(height: QuizmoSpace.lg),
          ],
          for (final (index, text) in texts.indexed) _field(index, text),
          Wrap(
            spacing: QuizmoSpace.sm,
            runSpacing: QuizmoSpace.sm,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('meme-creator-add'),
                onPressed: texts.length < memeMaxBoxes ? _add : null,
                icon: const Icon(Icons.add_comment_outlined),
                label: Text(context.tr('Textfeld hinzufügen')),
              ),
              OutlinedButton.icon(
                key: const ValueKey('meme-crop'),
                onPressed: () {
                  FocusManager.instance.primaryFocus?.unfocus();
                  _moveCrop(crop ?? MemeCrop.full);
                },
                icon: const Icon(Icons.crop),
                label: Text(context.tr('Bild zuschneiden')),
              ),
            ],
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Text(
            context.tr(
              'Textfelder kannst du auf dem Bild verschieben und an der Ecke größer ziehen. Leere Felder fehlen im fertigen Meme.',
            ),
            style: quiet,
          ),
          if (widget.own) ...[
            const SizedBox(height: QuizmoSpace.lg),
            if (kept)
              Row(
                children: [
                  Icon(
                    Icons.check_circle_outline,
                    size: 20,
                    color: theme.colorScheme.primary,
                  ),
                  const SizedBox(width: QuizmoSpace.sm),
                  Expanded(
                    child: Text(context.tr('Liegt in deiner Meme-Bibliothek.')),
                  ),
                ],
              )
            else
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton.icon(
                  key: const ValueKey('meme-creator-keep'),
                  onPressed: busy ? null : _keep,
                  icon: const Icon(Icons.library_add_outlined),
                  label: Text(context.tr('In die Meme-Bibliothek aufnehmen')),
                ),
              ),
          ],
        ],
      ),
    );
  }

  Widget _field(int index, _MemeText text) {
    final scheme = Theme.of(context).colorScheme;
    final expanded = open == index;
    void change(MemeTextBox box) => _changed(() => text.box = box);
    return Padding(
      key: text.anchor,
      padding: const EdgeInsets.only(bottom: QuizmoSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TextField(
            key: ValueKey('meme-creator-text-$index'),
            controller: text.controller,
            minLines: 1,
            maxLines: 4,
            maxLength: memeTextMaxLength,
            onTap: () => setState(() => selected = index),
            // The counter only matters near the limit.
            buildCounter:
                (
                  _, {
                  required currentLength,
                  required isFocused,
                  required maxLength,
                }) => currentLength > memeTextMaxLength - 40
                ? Text('$currentLength/$maxLength')
                : null,
            decoration: InputDecoration(
              labelText: _label(index),
              hintText: text.box.defaultText.isEmpty
                  ? null
                  : text.box.defaultText,
              suffixIcon: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  IconButton(
                    key: ValueKey('meme-creator-style-$index'),
                    tooltip: context.tr('Aussehen und Position'),
                    isSelected: expanded,
                    icon: const Icon(Icons.tune),
                    selectedIcon: Icon(
                      Icons.expand_less,
                      color: scheme.primary,
                    ),
                    onPressed: () => setState(() {
                      selected = index;
                      open = expanded ? null : index;
                    }),
                  ),
                  IconButton(
                    key: ValueKey('meme-creator-remove-$index'),
                    tooltip: context.tr('Textfeld entfernen'),
                    icon: const Icon(Icons.delete_outline),
                    onPressed: () => _remove(index),
                  ),
                ],
              ),
            ),
          ),
          if (expanded) ...[
            const SizedBox(height: QuizmoSpace.sm),
            Wrap(
              spacing: QuizmoSpace.xs,
              children: memeBoxMoveButtons(
                context,
                index: index,
                box: text.box,
                onChanged: change,
              ),
            ),
            const SizedBox(height: QuizmoSpace.sm),
            MemeBoxAppearance(box: text.box, onChanged: change),
          ],
        ],
      ),
    );
  }

  /// Video or GIF, or why it can only be a GIF here.
  Widget _motionChoice(TextStyle? quiet) => memeVideoEncoder.available
      ? Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SegmentedButton<MemeMotion>(
              key: const ValueKey('meme-creator-motion'),
              segments: [
                ButtonSegment(
                  value: MemeMotion.mp4,
                  icon: const Icon(Icons.movie_outlined),
                  label: Text(context.tr('Video (MP4)')),
                ),
                ButtonSegment(
                  value: MemeMotion.gif,
                  icon: const Icon(Icons.gif_box_outlined),
                  label: Text(context.tr('GIF')),
                ),
              ],
              selected: {motion},
              onSelectionChanged: busy
                  ? null
                  : (choice) => setState(() => motion = choice.single),
            ),
            const SizedBox(height: QuizmoSpace.xs),
            Text(context.tr(memeMotionHint), style: quiet),
          ],
        )
      : Text(
          context.tr(
            'Hier lässt sich kein Video erstellen. Dein Meme wird als GIF gespeichert.',
          ),
          style: quiet,
        );

  Widget _actions() => Padding(
    padding: const EdgeInsets.fromLTRB(
      QuizmoSpace.lg,
      QuizmoSpace.sm,
      QuizmoSpace.lg,
      QuizmoSpace.md,
    ),
    child: Row(
      children: [
        if (canShareMemes) ...[
          Expanded(
            child: Builder(
              builder: (button) => FilledButton.tonalIcon(
                key: const ValueKey('meme-creator-share'),
                onPressed: _blocked ? null : () => _share(button),
                icon: const Icon(Icons.share_outlined),
                label: Text(context.tr('Teilen')),
              ),
            ),
          ),
          const SizedBox(width: QuizmoSpace.sm),
        ],
        Expanded(
          child: FilledButton.icon(
            key: const ValueKey('meme-creator-save'),
            onPressed: _blocked ? null : _save,
            icon: busy
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.save_alt),
            label: Text(context.tr('Speichern')),
          ),
        ),
      ],
    ),
  );
}
