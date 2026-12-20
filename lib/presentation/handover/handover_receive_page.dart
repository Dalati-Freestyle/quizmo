/// The receiving side of a handover (#176): the link, what it offers, the
/// wait for the sender, the transfer, and then the normal import.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../backend/handover/handover_platform.dart';
import '../../core/data/quiz_import_export.dart';
import '../../core/handover/handover_client.dart';
import '../../core/handover/handover_session.dart';
import '../../core/library/library_document.dart';
import '../../core/library/library_media.dart';
import '../common/progress_dialog.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../library_sync/library_sync_page.dart';
import '../library_sync/library_sync_service.dart';
import '../memes/meme_library_ui.dart';
import '../quizmaster/editor/quiz_history_access.dart';
import '../quizmaster/editor/quiz_library_cubit.dart';
import '../quizmaster/editor/quiz_library_repository.dart';
import 'handover_send_dialog.dart' show handoverSummary;

/// Opens a handover link and takes what it offers into the library.
class HandoverReceivePage extends StatefulWidget {
  /// Creates the page; without a [link] it asks for one. [library] is the
  /// library that is open already.
  const HandoverReceivePage({
    this.link,
    this.library,
    this.createClient,
    this.librarySync,
    super.key,
  });

  final Uri? link;
  final QuizLibraryCubit? library;

  /// Replaces the network client (tests).
  @visibleForTesting
  final HandoverClient Function(Uri link)? createClient;

  /// Replaces the libraries of this device (tests).
  @visibleForTesting
  final LibrarySyncService? librarySync;

  @override
  State<HandoverReceivePage> createState() => _HandoverReceivePageState();
}

enum _Step { link, loading, offer, waiting, receiving, importing, retry, done }

class _HandoverReceivePageState extends State<HandoverReceivePage> {
  final _linkText = TextEditingController();
  final _device = TextEditingController(text: handoverDeviceName());
  late final QuizLibraryCubit _library =
      widget.library ??
      QuizLibraryCubit(
        repository: createQuizRepository(),
        history: historyFor(null),
      );

  var _step = _Step.link;
  String? _error;
  HandoverClient? _client;
  HandoverOffer? _offer;
  int _received = 0;

  /// The received file until it is in the library: a failed or cancelled
  /// import may be repeated without sending gigabytes again.
  ({String? path, Uint8List? bytes})? _file;

  @override
  void initState() {
    super.initState();
    if (widget.link case final link?) unawaited(_open(link));
  }

  @override
  void dispose() {
    unawaited(_client?.cancel());
    // A running import still reads it and deletes it afterwards.
    if (_step != _Step.importing) unawaited(_dropFile());
    if (widget.library == null) unawaited(_library.close());
    _linkText.dispose();
    _device.dispose();
    super.dispose();
  }

  void _openTyped() {
    final link = parseHandoverLink(_linkText.text);
    if (link == null) {
      setState(
        () => _error = 'Das ist kein Übergabe-Link. Er beginnt mit http:// und der Adresse des anderen Geräts.',
      );
      return;
    }
    unawaited(_open(link));
  }

  Future<void> _open(Uri link) async {
    setState(() {
      _error = null;
      _step = _Step.loading;
    });
    final client = (widget.createClient ?? HandoverClient.new)(link);
    _client = client;
    await _guard(() async {
      final offer = await client.offer();
      if (!mounted) return;
      setState(() {
        _offer = offer;
        _step = _Step.offer;
      });
    });
  }

  /// Runs [work]; what goes wrong is shown and a new link can be opened.
  Future<void> _guard(Future<void> Function() work) async {
    try {
      await work();
    } on Object catch (error) {
      unawaited(_client?.close());
      _client = null;
      if (!mounted) return;
      setState(() {
        _error = error is HandoverException ? error.message : '$error';
        _step = _Step.link;
      });
    }
  }

  Future<void> _take() => _guard(() async {
    final client = _client!;
    final offer = _offer!;
    setState(() => _step = _Step.waiting);
    await client.ask(_device.text);
    if (!mounted) return;
    setState(() {
      _received = 0;
      _step = _Step.receiving;
    });
    final library = offer.kind == HandoverKind.library;
    final file = await client.fetch(
      offer,
      await createHandoverSink(),
      // The media of a library follow.
      last: !library,
      onProgress: (received) {
        if (mounted) setState(() => _received = received);
      },
    );
    _file = file;
    if (library) {
      if (!mounted) return _dropFile();
      return _takeLibrary(client, file);
    }
    await client.close();
    _client = null;
    if (!mounted) return _dropFile();
    await _importFile();
  });

  /// A whole library (#222): its document is here, the page shows what would
  /// change and fetches the media this device lacks over the open link.
  Future<void> _takeLibrary(
    HandoverClient client,
    ({String? path, Uint8List? bytes}) file,
  ) async {
    final LibraryDocument document;
    final LibrarySyncService service;
    // The name shows among the differences.
    if (widget.librarySync == null) await SyncDevice.rename(_device.text);
    try {
      final bytes = file.bytes ?? await readHandoverFile(file.path!);
      document = LibraryDocument.decode(bytes);
      service =
          widget.librarySync ??
          await LibrarySyncService.device(
            quizzes: _library.repository,
            history: _library.history,
          );
    } on Object {
      // The sender need not wait for anything more.
      await client.cancel();
      rethrow;
    } finally {
      await _dropFile();
    }
    if (!mounted) return;
    final taken = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => LibrarySyncPage(
          document: document,
          service: service,
          read: (batch) => fetchLibraryMedia(batch, client.medium),
        ),
      ),
    );
    if (taken ?? false) {
      await client.finish();
    } else {
      await client.cancel();
    }
    _client = null;
    if (taken ?? false) await _library.load();
    if (!mounted) return;
    setState(() {
      _error = taken ?? false
          ? null
          : 'Abgebrochen. Es wurde nichts übernommen.';
      _step = taken ?? false ? _Step.done : _Step.link;
    });
  }

  Future<void> _dropFile() async {
    final path = _file?.path;
    _file = null;
    if (path != null) await deleteHandoverFile(path);
  }

  /// Imports the received file; without success it stays for another try.
  Future<void> _importFile() async {
    setState(() {
      _error = null;
      _step = _Step.importing;
    });
    var taken = false;
    String? error;
    try {
      taken = await _import(_offer!, _file!);
    } on Object catch (problem) {
      error = problem is HandoverException ? problem.message : '$problem';
    }
    if (taken || !mounted) await _dropFile();
    if (!mounted) return;
    setState(() {
      _error = error;
      _step = taken ? _Step.done : _Step.retry;
    });
  }

  /// The same checks and questions as importing the file.
  Future<bool> _import(
    HandoverOffer offer,
    ({String? path, Uint8List? bytes}) file,
  ) async {
    switch (offer.kind) {
      case HandoverKind.quiz:
        final imported = await runWithProgress(
          context,
          title: context.tr('Quiz wird importiert'),
          work: (step) async {
            step('Datei wird gelesen');
            return _library.importContents(
              decodeQuizFile(file.bytes ?? await readHandoverFile(file.path!)),
            );
          },
        );
        if (imported != null) return true;
        final state = _library.state;
        throw HandoverException(
          state.requiredSchemaVersion != null
              ? 'Diese Datei braucht eine neuere Quizmo-Version. Bitte Quizmo aktualisieren und erneut importieren.'
              : state.error ?? 'Die Übertragung war unvollständig. Es wurde nichts übernommen.',
        );
      case HandoverKind.library:
        // Taken in [_takeLibrary], never from a file.
        return false;
      case HandoverKind.memes:
        await _library.load();
        if (!mounted) return false;
        return importMemeZip(
          context,
          (name: offer.title, path: file.path, bytes: file.bytes),
          quizzes: _library.state.quizzes,
          saveQuizzes: _library.saveVersions,
        );
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(context.tr('Von einem Gerät empfangen'))),
    body: Center(
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(QuizmoSpace.xl),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 480),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (_error case final error?)
                Padding(
                  padding: const EdgeInsets.only(bottom: QuizmoSpace.lg),
                  child: Semantics(
                    liveRegion: true,
                    child: Row(
                      key: const ValueKey('handover-error'),
                      children: [
                        Icon(
                          Icons.error_outline,
                          color: Theme.of(context).colorScheme.error,
                        ),
                        const SizedBox(width: QuizmoSpace.md),
                        Expanded(child: Text(context.tr(error))),
                      ],
                    ),
                  ),
                ),
              ...switch (_step) {
                _Step.link => _askLink(context),
                _Step.loading => const [
                  Center(child: CircularProgressIndicator()),
                ],
                _Step.offer => _showOffer(context),
                _Step.waiting => [
                  const Center(child: CircularProgressIndicator()),
                  const SizedBox(height: QuizmoSpace.lg),
                  Text(
                    context.tr(
                      'Bestätige die Übergabe jetzt auf dem anderen Gerät.',
                    ),
                    textAlign: TextAlign.center,
                  ),
                ],
                _Step.receiving => [
                  Text(context.tr('Wird empfangen …')),
                  const SizedBox(height: QuizmoSpace.md),
                  LinearProgressIndicator(
                    value: _offer!.bytes == 0
                        ? null
                        : _received / _offer!.bytes,
                  ),
                ],
                _Step.importing => [
                  const Center(child: CircularProgressIndicator()),
                  const SizedBox(height: QuizmoSpace.lg),
                  Text(
                    context.tr('Wird in die Bibliothek übernommen …'),
                    textAlign: TextAlign.center,
                  ),
                ],
                _Step.retry => [
                  Text(
                    context.tr(
                      '„{0}“ ist angekommen, aber noch nicht in deiner Bibliothek. Die Datei bleibt, bis du diese Seite verlässt.',
                      [_offer!.title],
                    ),
                    key: const ValueKey('handover-retry-note'),
                  ),
                  const SizedBox(height: QuizmoSpace.lg),
                  FilledButton(
                    key: const ValueKey('handover-retry'),
                    onPressed: _importFile,
                    child: Text(context.tr('Import wiederholen')),
                  ),
                ],
                _Step.done => [
                  const Icon(Icons.check_circle_outline, size: 56),
                  const SizedBox(height: QuizmoSpace.md),
                  Text(
                    context.tr('„{0}“ ist jetzt in deiner Bibliothek.', [
                      _offer!.title,
                    ]),
                    key: const ValueKey('handover-done'),
                    textAlign: TextAlign.center,
                  ),
                  if (Navigator.of(context).canPop()) ...[
                    const SizedBox(height: QuizmoSpace.lg),
                    FilledButton(
                      onPressed: () => Navigator.of(context).pop(),
                      child: Text(context.tr('Fertig')),
                    ),
                  ],
                ],
              },
            ],
          ),
        ),
      ),
    ),
  );

  List<Widget> _askLink(BuildContext context) => [
    Text(
      context.tr(
        'Wähle auf dem anderen Gerät „An Gerät im WLAN senden“. Scanne dann den Code mit der Kamera oder füge den Link hier ein.',
      ),
    ),
    const SizedBox(height: QuizmoSpace.lg),
    TextField(
      key: const ValueKey('handover-link'),
      controller: _linkText,
      keyboardType: TextInputType.url,
      autocorrect: false,
      decoration: InputDecoration(labelText: context.tr('Übergabe-Link')),
      onSubmitted: (_) => _openTyped(),
    ),
    const SizedBox(height: QuizmoSpace.md),
    FilledButton(
      key: const ValueKey('handover-open'),
      onPressed: _openTyped,
      child: Text(context.tr('Weiter')),
    ),
  ];

  List<Widget> _showOffer(BuildContext context) {
    final offer = _offer!;
    return [
      Text(offer.title, style: Theme.of(context).textTheme.headlineSmall),
      const SizedBox(height: QuizmoSpace.xs),
      Text(handoverSummary(context, offer)),
      const SizedBox(height: QuizmoSpace.lg),
      // A phone camera opens the browser; the app keeps its own library.
      if (kIsWeb && defaultTargetPlatform == TargetPlatform.android) ...[
        FilledButton.icon(
          key: const ValueKey('handover-app'),
          onPressed: () => launchUrl(
            handoverAppLink(widget.link!),
            webOnlyWindowName: '_self',
          ),
          icon: const Icon(Icons.open_in_new),
          label: Text(context.tr('In der Quizmo-App öffnen')),
        ),
        const SizedBox(height: QuizmoSpace.sm),
        if (offer.kind != HandoverKind.library)
          Text(
            context.tr(
              'Oder hier im Browser übernehmen. Das Quiz liegt dann nur in diesem Browser.',
            ),
          ),
        const SizedBox(height: QuizmoSpace.lg),
      ],
      // A browser has no room for a whole library (#222).
      if (kIsWeb && offer.kind == HandoverKind.library)
        Text(
          context.tr(
            'Eine ganze Bibliothek geht nur von App zu App. Für einen Browser exportierst du sie auf dem anderen Gerät als Datei.',
          ),
          key: const ValueKey('handover-library-web'),
        )
      else ...[
        TextField(
          controller: _device,
          decoration: InputDecoration(
            labelText: context.tr('Name dieses Geräts'),
            helperText: context.tr('Erscheint auf dem anderen Gerät.'),
          ),
        ),
        const SizedBox(height: QuizmoSpace.md),
        FilledButton.tonal(
          key: const ValueKey('handover-take'),
          onPressed: _take,
          child: Text(
            offer.kind == HandoverKind.library
                ? context.tr('Ansehen, was sich ändert')
                : context.tr('In die Bibliothek übernehmen'),
          ),
        ),
      ],
    ];
  }
}
