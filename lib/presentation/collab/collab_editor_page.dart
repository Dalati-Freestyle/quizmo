/// Editing somebody else's quiz together (#93): the web editor a
/// collaborator opens from the invitation link. It is the normal quiz editor
/// connected to the owner's session; saving happens in the owner's app.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../backend/collab/collab_server_contract.dart';
import '../../core/collab/collab_client.dart';
import '../../core/data/quiz_repository.dart';
import '../../core/net/session_uri.dart';
import '../../core/sync/clock.dart';
import '../common/quizmo_theme.dart';
import '../l10n/app_localizations.dart';
import '../quizmaster/editor/collab_links.dart';
import '../quizmaster/editor/quiz_editor_page.dart';

class CollabEditorPage extends StatefulWidget {
  const CollabEditorPage({required this.launchUri, super.key});

  final Uri launchUri;

  @override
  State<CollabEditorPage> createState() => _CollabEditorPageState();
}

class _CollabEditorPageState extends State<CollabEditorPage> {
  final _name = TextEditingController();
  CollabClient? _client;
  RemoteEditorLink? _link;
  CollabConnection _status = CollabConnection.connecting;
  final List<StreamSubscription<Object?>> _subscriptions = [];
  final _repository = InMemoryQuizRepository();

  @override
  void dispose() {
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    unawaited(_client?.dispose());
    _name.dispose();
    super.dispose();
  }

  Future<void> _join() async {
    final token = collabTokenOf(widget.launchUri);
    if (token == null || _name.text.trim().isEmpty) return;
    final client = CollabClient(
      baseUri: sessionUri(widget.launchUri),
      token: token,
      name: _name.text.trim(),
    );
    _client = client;
    _subscriptions
      ..add(
        client.statuses.listen((status) {
          if (mounted) setState(() => _status = status);
        }),
      )
      ..add(
        client.states.listen((_) {
          if (mounted && _link == null) {
            setState(() => _link = RemoteEditorLink(client));
          }
        }),
      )
      ..add(
        client.refusals.listen((refusal) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              duration: const Duration(seconds: 8),
              content: Text(
                context.tr('Nicht übernommen: {0}', [context.tr(refusal)]),
              ),
            ),
          );
        }),
      );
    setState(() {});
    await client.connect();
  }

  @override
  Widget build(BuildContext context) {
    final client = _client;
    final link = _link;
    if (client == null) {
      return Scaffold(
        appBar: AppBar(title: Text(context.tr('Gemeinsam bearbeiten'))),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Padding(
              padding: const EdgeInsets.all(QuizmoSpace.xl),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Icon(
                    Icons.groups_outlined,
                    size: 40,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                  const SizedBox(height: QuizmoSpace.lg),
                  Text(
                    context.tr(
                      'Du wurdest eingeladen, ein Quiz mitzubearbeiten. Du siehst dabei alle Lösungen.',
                    ),
                    textAlign: TextAlign.center,
                    style: Theme.of(context).textTheme.bodyLarge,
                  ),
                  const SizedBox(height: QuizmoSpace.xl),
                  TextField(
                    key: const ValueKey('collab-name'),
                    controller: _name,
                    maxLength: 40,
                    decoration: InputDecoration(
                      labelText: context.tr('Dein Name'),
                    ),
                    onSubmitted: (_) => _join(),
                  ),
                  const SizedBox(height: QuizmoSpace.sm),
                  FilledButton(
                    key: const ValueKey('collab-join'),
                    onPressed: _join,
                    child: Text(context.tr('Mitbearbeiten')),
                  ),
                ],
              ),
            ),
          ),
        ),
      );
    }
    final banner = switch (_status) {
      CollabConnection.connecting || CollabConnection.connected => null,
      CollabConnection.reconnecting => context.tr(
        'Verbindung unterbrochen – deine Änderungen werden gesendet, sobald sie wieder steht.',
      ),
      CollabConnection.ended => context.tr(
        'Die Bearbeitung wurde beendet. Der Link gilt nicht mehr.',
      ),
      CollabConnection.denied => context.tr(
        'Dieser Link gilt nicht (mehr). Bitte um einen neuen.',
      ),
    };
    return Column(
      children: [
        if (banner != null)
          Material(
            color: Theme.of(context).colorScheme.errorContainer,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: QuizmoSpace.lg,
                vertical: QuizmoSpace.md,
              ),
              child: Semantics(
                liveRegion: true,
                child: Row(
                  children: [
                    Icon(
                      _status == CollabConnection.reconnecting
                          ? Icons.wifi_off
                          : Icons.link_off,
                      color: Theme.of(context).colorScheme.onErrorContainer,
                    ),
                    const SizedBox(width: QuizmoSpace.md),
                    Expanded(
                      child: Text(
                        banner,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.onErrorContainer,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: link == null || client.last == null
              ? const Scaffold(body: Center(child: CircularProgressIndicator()))
              : QuizEditorPage(
                  key: ValueKey(client.clientId),
                  repository: _repository,
                  quiz: client.last!.quiz,
                  createId: () => newId('q'),
                  link: link,
                ),
        ),
      ],
    );
  }
}
