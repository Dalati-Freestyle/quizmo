/// "An Gerät im WLAN senden" (#176): link and QR code, the question whether
/// the device that came may have it, and the progress. Closing the dialog
/// ends the handover.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../backend/handover/handover_handler.dart' show HandoverMedia;
import '../../backend/handover/handover_platform.dart';
import '../../core/data/background.dart';
import '../../core/data/meme_archive_file.dart';
import '../../core/data/quiz_import_export.dart';
import '../../core/handover/handover_session.dart';
import '../../core/models/models.dart';
import '../common/bundled_web_client.dart';
import '../common/progress_dialog.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../memes/meme_library_access.dart';

export '../../backend/handover/handover_platform.dart' show handoverSupported;

/// Offers [quiz] to a device in the LAN; a Meme-Party takes its sets along.
Future<void> sendQuizToDevice(BuildContext context, Quiz quiz) async {
  if (quiz.format case MemeFormat(:final sets)) {
    final library = await MemeLibraryAccess.instance.load();
    if (!context.mounted) return;
    await sendMemeSetsToDevice(context, [
      for (final ref in sets)
        library.sets[ref.id] ??
            MemeSet(id: ref.id, versionId: ref.versionId, name: ref.name),
    ], quiz: quiz);
    return;
  }
  await offerToDevice(
    context,
    title: () => quiz.name,
    kind: HandoverKind.quiz,
    items: () => quiz.questions.length,
    file: (_) async => utf8.encode(exportQuizJson(quiz)),
  );
}

/// Offers [sets] (and [quiz], a Meme-Party) to a device in the LAN.
Future<void> sendMemeSetsToDevice(
  BuildContext context,
  List<MemeSet> sets, {
  Quiz? quiz,
}) async {
  final library = await MemeLibraryAccess.instance.load();
  if (!context.mounted) return;
  final missing = [
    for (final set in sets)
      if (!library.sets.containsKey(set.id)) set.name,
  ];
  if (missing.isNotEmpty) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          context.tr('Diese Meme-Sets fehlen auf diesem Gerät: {0}', [
            missing.join(', '),
          ]),
        ),
      ),
    );
    return;
  }
  final current = [for (final set in sets) library.sets[set.id]!];
  await offerToDevice(
    context,
    title: () => quiz?.name ?? current.map((set) => set.name).join(', '),
    kind: HandoverKind.memes,
    items: () => {for (final set in current) ...set.imageIds}.length,
    file: (path) async {
      // Only what is sent goes to the background.
      await computeInBackground(_writeArchive, (
        path: path,
        library: MemeLibrary(
          images: {
            for (final set in current)
              for (final image in library.imagesOf(set)) image.id: image,
          },
        ),
        sets: current,
        quiz: quiz,
      ));
      return null;
    },
  );
}

// Top level: takes nothing along but its arguments (#159).
void _writeArchive(
  ({String path, MemeLibrary library, List<MemeSet> sets, Quiz? quiz}) job,
) => encodeMemeArchiveFile(job.path, job.library, job.sets, quiz: job.quiz);

/// Offers what [file] makes to a device in the LAN (see
/// `HandoverServer.start`); the other callbacks are asked after it. [media]
/// and [mediaBytes] are the media of a library beside the file (#222).
Future<void> offerToDevice(
  BuildContext context, {
  required String Function() title,
  required HandoverKind kind,
  required int Function() items,
  required Future<Uint8List?> Function(String path) file,
  HandoverMedia? media,
  int Function()? mediaBytes,
}) async {
  final HandoverServer server;
  try {
    server = await runWithProgress(
      context,
      title: context.tr('Übergabe wird vorbereitet'),
      work: (step) async {
        step('Datei wird geschrieben');
        // One frame, so the dialog shows before the work starts.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        return HandoverServer.start(
          file: file,
          media: media,
          webClient: bundledWebClient(),
          log: debugPrint,
          offer: (hash, bytes) => HandoverOffer(
            title: title(),
            kind: kind,
            items: items(),
            bytes: bytes,
            sha256: hash,
            mediaBytes: mediaBytes?.call() ?? 0,
          ),
        );
      },
    );
  } on Object catch (error) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.tr('Die Übergabe konnte nicht starten: {0}', ['$error']),
          ),
        ),
      );
    }
    return;
  }
  try {
    if (!context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          HandoverSendDialog(session: server.session, links: server.links),
    );
  } finally {
    await server.stop();
  }
}

/// `12 Fragen · 3,4 MB`.
String handoverSummary(BuildContext context, HandoverOffer offer) {
  final bytes = offer.bytes + offer.mediaBytes;
  final size = bytes < 1024 * 1024
      ? '${(bytes / 1024).ceil()} KB'
      : '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
  return '${switch (offer.kind) {
    HandoverKind.quiz => context.tr('{0} Fragen', [offer.items]),
    HandoverKind.memes => context.tr('{0} Meme-Vorlagen', [offer.items]),
    HandoverKind.library => context.tr('{0} Quizze und Meme-Sets', [offer.items]),
  }} · $size';
}

/// What the sender sees while [session] runs.
class HandoverSendDialog extends StatelessWidget {
  /// Creates the dialog for [session], reachable at [links] (best first).
  const HandoverSendDialog({
    required this.session,
    required this.links,
    super.key,
  });

  final HandoverSession session;
  final List<Uri> links;

  @override
  Widget build(BuildContext context) => StreamBuilder<HandoverPhase>(
    stream: session.changes,
    builder: (context, _) {
      final phase = session.phase;
      return AlertDialog(
        title: Text(context.tr('An Gerät im WLAN senden')),
        content: SizedBox(
          width: 440,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  session.offer.title,
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(handoverSummary(context, session.offer)),
                const SizedBox(height: QuizmoSpace.lg),
                ..._body(context, phase),
              ],
            ),
          ),
        ),
        actions: [
          if (phase == HandoverPhase.asked) ...[
            TextButton(
              key: const ValueKey('handover-deny'),
              onPressed: () => session.decide(allow: false),
              child: Text(context.tr('Ablehnen')),
            ),
            FilledButton(
              key: const ValueKey('handover-allow'),
              style: FilledButton.styleFrom(minimumSize: const Size(0, 44)),
              onPressed: () => session.decide(allow: true),
              child: Text(context.tr('Senden')),
            ),
          ] else
            TextButton(
              key: const ValueKey('handover-close'),
              onPressed: () => Navigator.of(context).pop(),
              child: Text(
                phase.isOver
                    ? context.tr('Schließen')
                    : context.tr('Übergabe beenden'),
              ),
            ),
        ],
      );
    },
  );

  List<Widget> _body(BuildContext context, HandoverPhase phase) {
    Widget note(IconData icon, String text) => Semantics(
      liveRegion: true,
      child: Row(
        children: [
          Icon(icon),
          const SizedBox(width: QuizmoSpace.md),
          Expanded(child: Text(text)),
        ],
      ),
    );
    return switch (phase) {
      HandoverPhase.open => _link(context),
      HandoverPhase.asked => [
        note(
          Icons.devices,
          context.tr('„{0}“ möchte das übernehmen. Ist das dein Gerät?', [
            session.device,
          ]),
        ),
      ],
      HandoverPhase.sending => [
        note(
          Icons.upload,
          context.tr('Wird an „{0}“ gesendet …', [session.device]),
        ),
        const SizedBox(height: QuizmoSpace.md),
        if (session.offer.kind == HandoverKind.library) ...[
          // How much the other device lacks is only known there.
          Text(
            context.tr('{0} MB übertragen', [
              session.mediaSent ~/ (1024 * 1024),
            ]),
            key: const ValueKey('handover-media-sent'),
          ),
          const SizedBox(height: QuizmoSpace.sm),
          Text(
            context.tr(
              'Auf dem anderen Gerät geht es weiter. Lass Quizmo hier offen, bis alles übertragen ist.',
            ),
          ),
        ] else
          LinearProgressIndicator(
            value: session.offer.bytes == 0
                ? null
                : session.sent / session.offer.bytes,
          ),
      ],
      HandoverPhase.done => [
        note(
          Icons.check_circle_outline,
          context.tr(
            session.offer.kind == HandoverKind.library
                ? '„{0}“ hat deine Bibliothek übernommen.'
                : '„{0}“ hat alles erhalten. Dort geht es jetzt mit dem Import weiter.',
            [session.device],
          ),
        ),
      ],
      HandoverPhase.denied => [
        note(Icons.block, context.tr('Abgelehnt. Es wurde nichts gesendet.')),
      ],
      HandoverPhase.cancelled => [
        note(
          Icons.cancel_outlined,
          context.tr('Das andere Gerät hat abgebrochen.'),
        ),
      ],
      HandoverPhase.expired => [
        note(
          Icons.timer_off_outlined,
          context.tr('Der Link ist abgelaufen. Starte die Übergabe neu.'),
        ),
      ],
    };
  }

  List<Widget> _link(BuildContext context) {
    final link = links.first.toString();
    return [
      Text(
        context.tr(
          'Scanne den Code mit der Kamera des anderen Geräts oder füge den Link dort in der Bibliothek unter „Von einem Gerät empfangen“ ein. Beide Geräte müssen im selben WLAN sein. Der Link gilt einmal und 10 Minuten lang.',
        ),
      ),
      const SizedBox(height: QuizmoSpace.md),
      Center(
        child: Semantics(
          label: link,
          image: true,
          child: Container(
            // Scanners need contrast, whatever the theme.
            color: Colors.white,
            padding: const EdgeInsets.all(QuizmoSpace.sm),
            child: SizedBox.square(
              dimension: 200,
              child: QrImageView(data: link, size: 200),
            ),
          ),
        ),
      ),
      const SizedBox(height: QuizmoSpace.sm),
      SelectableText(link),
      Align(
        alignment: AlignmentDirectional.centerStart,
        child: TextButton.icon(
          onPressed: () => Clipboard.setData(ClipboardData(text: link)),
          icon: const Icon(Icons.copy),
          label: Text(context.tr('Kopieren')),
        ),
      ),
      if (links.length > 1)
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: Text(context.tr('Andere Adressen')),
          children: [
            for (final other in links.skip(1)) SelectableText('$other'),
          ],
        ),
    ];
  }
}
