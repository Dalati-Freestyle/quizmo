/// Download links of the meme sets of a party (#161): the host's fields and
/// what a player without the sets sees, a button and a QR code per link.
library;

import 'package:material_ui/material_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/engine/quiz_engine_bloc.dart';
import '../../core/models/models.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../player/social_bar.dart' show confirmChatLink;

/// The host's fields: one link for all sets and one per set the devices must
/// hold themselves.
class MemeDownloadLinkFields extends StatelessWidget {
  /// Creates the fields.
  const MemeDownloadLinkFields({
    required this.meme,
    required this.engine,
    super.key,
  });

  final MemeState meme;
  final QuizEngineBloc engine;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _LinkField(
        key: const ValueKey('meme-link-all'),
        label: context.tr('Download-Link für alle Sets'),
        value: meme.downloadLinks[MemeState.allSetsLink] ?? '',
        onChanged: (link) => engine.add(SetMemeDownloadLinkEvent(link)),
      ),
      for (final ref in meme.localSets) ...[
        const SizedBox(height: QuizmoSpace.sm),
        _LinkField(
          key: ValueKey('meme-link-${ref.id}'),
          label: context.tr('Download-Link für „{0}“', [ref.name]),
          value: meme.downloadLinks[ref.id] ?? '',
          onChanged: (link) =>
              engine.add(SetMemeDownloadLinkEvent(link, setId: ref.id)),
        ),
      ],
    ],
  );
}

/// Saves when the field is left or submitted; says what is wrong with an
/// address right below it.
class _LinkField extends StatefulWidget {
  const _LinkField({
    required this.label,
    required this.value,
    required this.onChanged,
    super.key,
  });

  final String label;
  final String value;
  final ValueChanged<String> onChanged;

  @override
  State<_LinkField> createState() => _LinkFieldState();
}

class _LinkFieldState extends State<_LinkField> {
  late final _text = TextEditingController(text: widget.value);
  final _focus = FocusNode();
  bool _invalid = false;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      if (!_focus.hasFocus) _save();
    });
  }

  @override
  void didUpdateWidget(_LinkField old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value && !_focus.hasFocus) {
      _text.text = widget.value;
    }
  }

  @override
  void dispose() {
    _text.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _save() {
    if (!mounted) return;
    final text = _text.text.trim();
    final link = text.isEmpty ? '' : downloadLinkOf(text)?.toString();
    setState(() => _invalid = link == null);
    if (link != null && link != widget.value) widget.onChanged(link);
  }

  @override
  Widget build(BuildContext context) => TextField(
    controller: _text,
    focusNode: _focus,
    keyboardType: TextInputType.url,
    autocorrect: false,
    decoration: InputDecoration(
      labelText: widget.label,
      hintText: 'https://…',
      errorText: _invalid
          ? context.tr('Bitte eine Adresse mit http:// oder https:// eingeben.')
          : null,
      suffixIcon: widget.value.isEmpty
          ? null
          : IconButton(
              tooltip: context.tr('Link entfernen'),
              onPressed: () {
                _text.clear();
                _save();
              },
              icon: const Icon(Icons.clear),
            ),
    ),
    onSubmitted: (_) => _save(),
  );
}

/// The links that help a player who lacks [missing]: the one for all sets
/// first, then the own link of every missing set.
List<({String? setName, Uri uri})> memeLinksFor(
  MemeState meme,
  List<MemeSetRef> missing,
) => [
  if (downloadLinkOf(meme.downloadLinks[MemeState.allSetsLink] ?? '')
      case final uri?)
    (setName: null, uri: uri),
  for (final ref in missing)
    if (downloadLinkOf(meme.downloadLinks[ref.id] ?? '') case final uri?)
      (setName: ref.name, uri: uri),
];

/// One link for the player: what it holds, the button and the QR code.
class MemeDownloadLinkRow extends StatelessWidget {
  /// Creates the row; without [setName] the link is for all sets.
  const MemeDownloadLinkRow({required this.uri, this.setName, super.key});

  final Uri uri;
  final String? setName;

  Future<void> _open(BuildContext context) async {
    final go = await confirmChatLink(
      context,
      uri,
      explanation: 'Der Link kommt von der Spielleitung. Öffne ihn nur, wenn du der Adresse vertraust. Importiere danach die heruntergeladene ZIP-Datei.',
    );
    if (go ?? false) {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    }
  }

  Future<void> _enlarge(BuildContext context) => showDialog<void>(
    context: context,
    builder: (context) => AlertDialog(
      title: Text(context.tr('Auf einem anderen Gerät laden')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _Code(uri: uri, size: 240),
          const SizedBox(height: QuizmoSpace.md),
          SelectableText('$uri', textAlign: TextAlign.center),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.tr('Schließen')),
        ),
      ],
    ),
  );

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                setName ?? context.tr('Alle Sets der Party'),
                style: theme.textTheme.titleSmall,
              ),
              Text(
                '$uri',
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: QuizmoSpace.xs),
              OutlinedButton.icon(
                key: ValueKey('meme-download-${setName ?? ''}'),
                onPressed: () => _open(context),
                icon: const Icon(Icons.download),
                label: Text(context.tr('ZIP herunterladen')),
              ),
            ],
          ),
        ),
        const SizedBox(width: QuizmoSpace.md),
        Tooltip(
          message: context.tr('QR-Code vergrößern'),
          child: InkWell(
            key: ValueKey('meme-download-qr-${setName ?? ''}'),
            onTap: () => _enlarge(context),
            child: _Code(uri: uri, size: 88),
          ),
        ),
      ],
    );
  }
}

class _Code extends StatelessWidget {
  const _Code({required this.uri, required this.size});

  final Uri uri;
  final double size;

  // A QR code stays black on white, whatever the theme.
  @override
  Widget build(BuildContext context) => Container(
    decoration: BoxDecoration(
      color: Colors.white,
      borderRadius: BorderRadius.circular(QuizmoRadius.sm),
    ),
    padding: const EdgeInsets.all(QuizmoSpace.xs),
    child: SizedBox.square(
      dimension: size,
      child: QrImageView(
        data: '$uri',
        padding: EdgeInsets.zero,
        semanticsLabel: context.tr('QR-Code für {0}', [uri]),
      ),
    ),
  );
}
