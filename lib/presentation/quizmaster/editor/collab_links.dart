/// The two ends of shared editing in the editor (#93).
library;

import 'dart:async';

import '../../../core/collab/collab_client.dart';
import '../../../core/collab/collab_ops.dart';
import '../../../core/collab/collab_session.dart';
import '../../../core/models/models.dart';
import 'editor_link.dart';

/// The owner's editor: changes go straight into the session; whatever the
/// others change comes back as a new draft.
final class OwnerEditorLink implements EditorLink {
  OwnerEditorLink(this.session);

  final CollabSession session;

  @override
  bool get isRemote => false;

  @override
  Future<String?> lockQuestion(String id) async =>
      session.lock(collabOwnerId, id);

  @override
  void unlockQuestion(String id) => session.unlock(collabOwnerId, id);

  @override
  void draftChanged(Quiz before, Quiz after) => session.ownerChanged(after);

  @override
  Stream<Quiz> get remoteDrafts => session.changes
      .where((change) => change.byClient != collabOwnerId)
      .map((change) => change.quiz);

  @override
  Stream<Map<String, String>> get lockHolders => session.states.map(
    (_) => {
      for (final entry in session.locks.entries)
        if (entry.value != collabOwnerId)
          entry.key: session.nameOf(entry.value),
    },
  );
}

/// A collaborator's editor: changes become operations for the owner; states
/// of the owner replace the draft unless own changes are still under way.
final class RemoteEditorLink implements EditorLink {
  RemoteEditorLink(this.client);

  final CollabClient client;

  @override
  bool get isRemote => true;

  @override
  Future<String?> lockQuestion(String id) => client.lock(id);

  @override
  void unlockQuestion(String id) => client.unlock(id);

  @override
  void draftChanged(Quiz before, Quiz after) {
    for (final op in diffQuiz(before, after)) {
      unawaited(client.send(op));
    }
  }

  @override
  Stream<Quiz> get remoteDrafts => client.states
      .where((_) => !client.hasPendingChanges)
      .map((state) => state.quiz);

  @override
  Stream<Map<String, String>> get lockHolders => client.states.map(
    (state) => {
      for (final entry in state.locks.entries)
        if (entry.value.id != client.serverClientId)
          entry.key: entry.value.name,
    },
  );
}
