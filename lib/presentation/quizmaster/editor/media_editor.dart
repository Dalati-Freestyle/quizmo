import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/app_localizations.dart';

import '../../../core/models/models.dart';
import '../../common/adaptive_layout.dart';
import '../../common/media_timeline.dart';
import '../../common/question_media_view.dart';
import '../../common/quizmo_theme.dart';
import '../../settings/media_upload_settings.dart';
import 'image_optimization_dialog.dart';
import 'media_upload.dart';
import '../../../core/models/media_aspect.dart';

enum _MediaKind { image, audio, video, youtube, code, geo }

class MediaEditor extends StatefulWidget {
  const MediaEditor({
    required this.media,
    required this.onChanged,
    required this.title,
    this.hideDetailsByDefault = false,
    super.key,
  });
  final List<MediaAttachment> media;
  final ValueChanged<List<MediaAttachment>> onChanged;
  final String title;

  /// Whether a newly added attachment starts with "Details ausblenden" on.
  /// Question media do (#59): a file name or a YouTube title would often give
  /// the solution away. Existing attachments keep their stored value.
  final bool hideDetailsByDefault;
  @override
  State<MediaEditor> createState() => _MediaEditorState();
}

class _MediaEditorState extends State<MediaEditor> {
  late List<MediaAttachment> media;
  bool loading = false;
  bool unlimitedUploads = false;
  @override
  void initState() {
    super.initState();
    media = [...widget.media];
    MediaUploadSettingsStore.instance.loadUnlimited().then((value) {
      if (mounted) setState(() => unlimitedUploads = value);
    });
  }

  void publish() => widget.onChanged([...media]);

  Future<void> add(_MediaKind kind) async {
    if (media.length >= 10) {
      _error(context.tr("Maximal zehn Anhänge."));
      return;
    }
    setState(() => loading = true);
    try {
      MediaAttachment? attachment;
      if (kind == _MediaKind.image ||
          kind == _MediaKind.audio ||
          kind == _MediaKind.video) {
        final extensions = switch (kind) {
          _MediaKind.image => ['png', 'jpg', 'jpeg', 'webp', 'svg'],
          _MediaKind.audio => ['mp3', 'wav', 'ogg'],
          _MediaKind.video => ['mp4'],
          _MediaKind.youtube || _MediaKind.code || _MediaKind.geo => <String>[],
        };
        final result = await FilePicker.pickFile(
          type: FileType.custom,
          allowedExtensions: extensions,
        );
        if (result == null || !mounted) return;
        final file = result;
        var asset = await readMediaUpload(
          file,
          maxBytes: await MediaUploadSettingsStore.instance.uploadLimit(),
        );
        if (!mounted) return;
        if (kind == _MediaKind.image && asset.mimeType != 'image/svg+xml') {
          final selected = await showDialog<MediaAsset>(
            context: context,
            builder: (_) => ImageOptimizationDialog(original: asset),
          );
          if (selected == null || !mounted) return;
          asset = selected;
        }
        attachment = switch (kind) {
          _MediaKind.image => ImageAttachment(asset: asset, caption: file.name),
          _MediaKind.audio => AudioAttachment(asset: asset, caption: file.name),
          _MediaKind.video => VideoAttachment(asset: asset, caption: file.name),
          _MediaKind.youtube || _MediaKind.code || _MediaKind.geo => null,
        };
      } else {
        if (!mounted) return;
        attachment = await showDialog<MediaAttachment>(
          context: context,
          builder: (_) => _AttachmentDialog(kind: kind),
        );
      }
      if (attachment != null && mounted) {
        if (attachment.validationErrors.isNotEmpty) {
          throw JsonContractException(
            attachment.validationErrors.map(context.tr).join(' '),
          );
        }
        if (widget.hideDetailsByDefault && !attachment.hideDetails) {
          attachment = attachment.withHiddenDetails(true);
        }
        setState(() => media.add(attachment!));
        publish();
      }
    } on Object catch (error) {
      if (mounted) _error(context.tr('$error'));
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  void _error(String message) =>
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final quiet = theme.textTheme.bodySmall?.copyWith(
      color: scheme.onSurfaceVariant,
      height: 1.45,
    );
    PopupMenuItem<_MediaKind> entry(
      _MediaKind kind,
      IconData icon,
      String label,
    ) => PopupMenuItem(
      value: kind,
      child: Row(
        children: [
          Icon(icon, size: 20, color: scheme.onSurfaceVariant),
          const SizedBox(width: QuizmoSpace.md),
          Text(context.tr(label)),
        ],
      ),
    );
    return PanelCard(
      title: widget.title,
      icon: Icons.perm_media_outlined,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerStart,
            child: PopupMenuButton<_MediaKind>(
              enabled: !loading,
              onSelected: add,
              itemBuilder: (_) => [
                entry(_MediaKind.image, Icons.image_outlined, "Bild hochladen"),
                entry(
                  _MediaKind.audio,
                  Icons.audiotrack_outlined,
                  "Audio hochladen",
                ),
                entry(_MediaKind.video, Icons.movie_outlined, "MP4 hochladen"),
                entry(
                  _MediaKind.youtube,
                  Icons.smart_display_outlined,
                  "YouTube-Link",
                ),
                entry(_MediaKind.code, Icons.code, "Code-Snippet"),
                entry(_MediaKind.geo, Icons.map_outlined, "Kartenausschnitt"),
              ],
              // Looks like the outlined buttons of the editor; the menu
              // button itself handles focus, hover and the tap.
              child: DecoratedBox(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  border: Border.all(
                    color: loading ? scheme.outlineVariant : scheme.outline,
                  ),
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: QuizmoSpace.lg,
                    vertical: QuizmoSpace.md,
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        Icons.add,
                        size: 18,
                        color: loading ? scheme.outline : scheme.primary,
                      ),
                      const SizedBox(width: QuizmoSpace.sm),
                      Flexible(
                        child: Text(
                          context.tr("Anhang hinzufügen"),
                          style: theme.textTheme.labelLarge?.copyWith(
                            fontWeight: FontWeight.w700,
                            color: loading ? scheme.outline : scheme.primary,
                          ),
                        ),
                      ),
                      const SizedBox(width: QuizmoSpace.xs),
                      Icon(
                        Icons.arrow_drop_down,
                        size: 18,
                        color: loading ? scheme.outline : scheme.primary,
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          if (loading) const LinearProgressIndicator(),
          for (final (i, attachment) in media.indexed)
            Padding(
              padding: const EdgeInsets.only(bottom: QuizmoSpace.sm),
              // A Material of its own: the switches paint their ink on it.
              child: Material(
                color: scheme.surfaceContainer,
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(QuizmoRadius.md),
                  side: BorderSide(color: scheme.outlineVariant),
                ),
                clipBehavior: Clip.antiAlias,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(
                    QuizmoSpace.md,
                    QuizmoSpace.xs,
                    QuizmoSpace.md,
                    QuizmoSpace.md,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                              attachment.caption,
                              style: theme.textTheme.titleSmall,
                            ),
                          ),
                          IconButton(
                            tooltip: context.tr("Anhang entfernen"),
                            onPressed: () {
                              setState(() => media.removeAt(i));
                              publish();
                            },
                            icon: const Icon(Icons.delete_outline),
                          ),
                        ],
                      ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(context.tr("Details ausblenden")),
                        subtitle: Text(
                          context.tr(
                            "Keine Beschriftung oder Dateinamen auf Spieler- und TV-Ansichten. YouTube kann eigene Titel einblenden; für Videos ohne Titel MP4 hochladen.",
                          ),
                        ),
                        value: attachment.hideDetails,
                        onChanged: (value) {
                          setState(
                            () =>
                                media[i] = attachment.withHiddenDetails(value),
                          );
                          publish();
                        },
                      ),
                      if (attachment case VideoAttachment(youtubeId: _?))
                        const YoutubeEmbedWarning(),
                      if (attachment is AudioAttachment ||
                          attachment is VideoAttachment)
                        _StartEditor(
                          key: ValueKey(
                            'media-start-${mediaSeekKey(attachment)}',
                          ),
                          attachment: attachment,
                          onChanged: (seconds) {
                            setState(
                              () => media[i] = media[i].withStart(seconds),
                            );
                            publish();
                          },
                        )
                      else
                        QuestionMediaView(
                          media: [attachment],
                          maxMediaHeight: 360,
                        ),
                      if (attachment case ImageAttachment(:final asset)
                          when asset.bytes != null &&
                              hasGpsMetadata(asset.bytes!))
                        Padding(
                          key: const ValueKey('gps-warning'),
                          padding: const EdgeInsets.symmetric(
                            vertical: QuizmoSpace.sm,
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                size: 18,
                                color: scheme.error,
                              ),
                              const SizedBox(width: QuizmoSpace.sm),
                              Expanded(
                                child: Text(
                                  context.tr(
                                    'Achtung: Dieses Foto enthält GPS-Koordinaten des Aufnahmeorts. Wer die Datei herunterlädt, kann den Ort auslesen. Entferne sie vor dem Hochladen, wenn der Ort geheim bleiben soll.',
                                  ),
                                  style: TextStyle(color: scheme.error),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (attachment is AudioAttachment ||
                          attachment is VideoAttachment &&
                              attachment.asset != null)
                        Text(
                          context.tr(
                            'Playback depends on the device, browser and installed codecs. MP4 is a container, not a codec guarantee. H.264 video with AAC audio and MP3 audio are usually the most compatible choices. Test on every player and TV device before the quiz.',
                          ),
                          style: quiet,
                        ),
                      if (attachment is ImageAttachment)
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(context.tr("Zoom erlauben")),
                          value: attachment.zoom,
                          onChanged: (v) {
                            setState(
                              () => media[i] = ImageAttachment(
                                asset: attachment.asset,
                                caption: attachment.caption,
                                hideDetails: attachment.hideDetails,
                                zoom: v,
                              ),
                            );
                            publish();
                          },
                        ),
                      if (attachment is AudioAttachment) ...[
                        const SizedBox(height: QuizmoSpace.md),
                        TextFormField(
                          key: ValueKey(attachment.asset.id),
                          initialValue:
                              attachment.playbackLimitSeconds?.toString() ?? '',
                          decoration: InputDecoration(
                            labelText: context.tr(
                              "Abspiellimit in Sekunden (optional)",
                            ),
                          ),
                          keyboardType: TextInputType.number,
                          validator: (v) =>
                              v == null ||
                                  v.isEmpty ||
                                  (int.tryParse(v) ?? 0) > 0
                              ? null
                              : context.tr("Positive Sekunden angeben."),
                          onChanged: (v) {
                            media[i] = AudioAttachment(
                              asset: attachment.asset,
                              caption: attachment.caption,
                              hideDetails: attachment.hideDetails,
                              startSeconds: media[i].startSeconds,
                              softPlaybackLimit: attachment.softPlaybackLimit,
                              playbackLimitSeconds: v.isEmpty
                                  ? null
                                  : int.tryParse(v) ?? 0,
                            );
                            publish();
                          },
                        ),
                        SwitchListTile(
                          contentPadding: EdgeInsets.zero,
                          title: Text(context.tr("Weiches Abspiellimit")),
                          subtitle: Text(
                            context.tr(
                              "Hart: Audio stoppt am Limit. Weich: Die Zeit ist ein Richtwert; der Spielleiter stoppt die Wiedergabe.",
                            ),
                          ),
                          value: attachment.softPlaybackLimit,
                          onChanged: (value) {
                            setState(
                              () => media[i] = MediaAttachment.fromJson({
                                ...media[i].toJson(),
                                'softPlaybackLimit': value,
                              }),
                            );
                            publish();
                          },
                        ),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          Text(
            context.tr(
              unlimitedUploads
                  ? "Dateien: keine Größengrenze (erweiterte Einstellungen). Karten und YouTube benötigen Internet."
                  : "Dateien: maximal 20 MiB. Karten und YouTube benötigen Internet.",
            ),
            style: quiet,
          ),
        ],
      ),
    );
  }
}

/// An audio or video to listen to, and the field for where it starts (#172).
class _StartEditor extends StatefulWidget {
  const _StartEditor({
    required this.attachment,
    required this.onChanged,
    super.key,
  });

  final MediaAttachment attachment;
  final ValueChanged<int> onChanged;

  @override
  State<_StartEditor> createState() => _StartEditorState();
}

class _StartEditorState extends State<_StartEditor> {
  final _position = ValueNotifier<({Duration position, Duration? duration})>((
    position: Duration.zero,
    duration: null,
  ));
  late final _text = TextEditingController(text: _format(_start));
  final _focus = FocusNode();
  bool _invalid = false;

  int get _start => widget.attachment.startSeconds;

  static String _format(int seconds) =>
      seconds == 0 ? '' : formatMediaTime(Duration(seconds: seconds));

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _submit();
    });
  }

  @override
  void dispose() {
    _position.dispose();
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _submit() {
    if (!mounted) return;
    final text = _text.text.trim();
    final seconds = text.isEmpty ? 0 : parseMediaTime(text);
    final duration = _position.value.duration;
    final valid =
        seconds != null &&
        seconds <= MediaAttachment.maxStartSeconds &&
        (duration == null || Duration(seconds: seconds) < duration);
    setState(() => _invalid = !valid);
    if (valid && seconds != _start) widget.onChanged(seconds);
  }

  void _take() {
    final seconds = _position.value.position.inSeconds;
    _text.text = _format(seconds);
    setState(() => _invalid = false);
    if (seconds != _start) widget.onChanged(seconds);
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      MediaPositionScope(
        position: _position,
        child: QuestionMediaView(
          // A new start loads the player again, so it can be heard at once.
          key: ValueKey(_start),
          media: [widget.attachment],
          maxMediaHeight: 360,
        ),
      ),
      const SizedBox(height: QuizmoSpace.md),
      Wrap(
        spacing: QuizmoSpace.md,
        runSpacing: QuizmoSpace.sm,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(
            width: 220,
            child: TextField(
              key: const ValueKey('media-start'),
              controller: _text,
              focusNode: _focus,
              keyboardType: TextInputType.datetime,
              decoration: InputDecoration(
                labelText: context.tr('Startzeit (Min:Sek, optional)'),
                hintText: '0:00',
                errorMaxLines: 3,
                errorText: _invalid
                    ? context.tr(
                        'Eine Zeit wie 1:23 angeben, kürzer als das Medium.',
                      )
                    : null,
              ),
              onSubmitted: (_) => _submit(),
            ),
          ),
          TextButton.icon(
            key: const ValueKey('media-start-take'),
            onPressed: _take,
            icon: const Icon(Icons.flag_outlined),
            label: Text(context.tr('Aktuelle Stelle übernehmen')),
          ),
        ],
      ),
    ],
  );
}

/// YouTube often refuses embedding; players then have to open the video on
/// youtube.com, where title, comments and suggestions may give the answer away.
class YoutubeEmbedWarning extends StatelessWidget {
  const YoutubeEmbedWarning({super.key});

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Container(
      margin: const EdgeInsets.symmetric(vertical: QuizmoSpace.sm),
      padding: const EdgeInsets.all(QuizmoSpace.md),
      decoration: BoxDecoration(
        color: colors.errorContainer,
        borderRadius: BorderRadius.circular(QuizmoRadius.sm),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: colors.onErrorContainer),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              context.tr(
                "YouTube ist unzuverlässig: Viele Videos dürfen nicht eingebettet werden oder werden blockiert. Spieler müssen sie dann direkt auf YouTube ansehen und sehen dort Titel, Kommentare und Vorschläge – das verrät oft die Antwort. Für Quizfragen besser ein MP4 hochladen. Test: youtube.com/embed/<ID> im Browser öffnen.",
              ),
              style: TextStyle(color: colors.onErrorContainer),
            ),
          ),
        ],
      ),
    );
  }
}

class _AttachmentDialog extends StatefulWidget {
  const _AttachmentDialog({required this.kind});
  final _MediaKind kind;
  @override
  State<_AttachmentDialog> createState() => _AttachmentDialogState();
}

class _AttachmentDialogState extends State<_AttachmentDialog> {
  final first = TextEditingController();
  final second = TextEditingController(text: 'dart');
  final third = TextEditingController(text: '8');
  final caption = TextEditingController();
  String? error;
  @override
  void dispose() {
    first.dispose();
    second.dispose();
    third.dispose();
    caption.dispose();
    super.dispose();
  }

  void save() {
    try {
      final attachment = switch (widget.kind) {
        _MediaKind.youtube => VideoAttachment(
          youtubeId: youtubeId(first.text.trim()),
          caption: caption.text.trim(),
        ),
        _MediaKind.code => CodeAttachment(
          code: first.text,
          language: second.text.trim(),
          caption: caption.text.trim(),
        ),
        _MediaKind.geo => GeoAttachment(
          latitude: double.parse(first.text.replaceAll(',', '.')),
          longitude: double.parse(second.text.replaceAll(',', '.')),
          zoom: double.parse(third.text),
          caption: caption.text.trim(),
        ),
        _MediaKind.image ||
        _MediaKind.audio ||
        _MediaKind.video => throw StateError('Upload expected'),
      };
      if (attachment.validationErrors.isNotEmpty) {
        throw FormatException(
          attachment.validationErrors.map(context.tr).join(' '),
        );
      }
      Navigator.pop(context, attachment);
    } on Object catch (e) {
      setState(
        () => error = context.tr("Eingaben prüfen: {0}", [context.tr('$e')]),
      );
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.tr("Medienanhang")),
    content: SizedBox(
      width: 600,
      child: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            // Room for the floating label of the first field.
            const SizedBox(height: QuizmoSpace.sm),
            TextField(
              controller: caption,
              decoration: InputDecoration(
                labelText: context.tr("Beschriftung (optional)"),
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            TextField(
              controller: first,
              minLines: widget.kind == _MediaKind.code ? 5 : 1,
              maxLines: widget.kind == _MediaKind.code ? 12 : 1,
              decoration: InputDecoration(
                labelText: switch (widget.kind) {
                  _MediaKind.youtube => context.tr("YouTube-Link"),
                  _MediaKind.code => context.tr("Quellcode"),
                  _ => context.tr("Breitengrad"),
                },
              ),
            ),
            const SizedBox(height: QuizmoSpace.lg),
            if (widget.kind == _MediaKind.youtube) const YoutubeEmbedWarning(),
            if (widget.kind != _MediaKind.youtube)
              TextField(
                controller: second,
                decoration: InputDecoration(
                  labelText: widget.kind == _MediaKind.code
                      ? context.tr("Sprache (z. B. dart, python, javascript)")
                      : context.tr("Längengrad"),
                ),
              ),
            const SizedBox(height: QuizmoSpace.lg),
            if (widget.kind == _MediaKind.geo)
              TextField(
                controller: third,
                decoration: InputDecoration(
                  labelText: context.tr("Zoom (1–18)"),
                ),
              ),
            if (error != null)
              Padding(
                padding: const EdgeInsets.only(top: QuizmoSpace.sm),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      Icons.error_outline,
                      size: 18,
                      color: Theme.of(context).colorScheme.error,
                    ),
                    const SizedBox(width: QuizmoSpace.sm),
                    Expanded(
                      child: Text(
                        context.tr(error!),
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ),
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: Text(context.tr("Abbrechen")),
      ),
      FilledButton(onPressed: save, child: Text(context.tr('Hinzufügen'))),
    ],
  );
}

String? youtubeId(String input) {
  final uri = Uri.tryParse(input);
  if (uri == null || uri.scheme != 'https') return null;
  if (uri.host == 'youtu.be') return uri.pathSegments.firstOrNull;
  if (!{'youtube.com', 'www.youtube.com', 'm.youtube.com'}.contains(uri.host)) {
    return null;
  }
  if (uri.path == '/watch') return uri.queryParameters['v'];
  if (uri.pathSegments.length == 2 &&
      {'embed', 'shorts'}.contains(uri.pathSegments.first)) {
    return uri.pathSegments.last;
  }
  return null;
}
