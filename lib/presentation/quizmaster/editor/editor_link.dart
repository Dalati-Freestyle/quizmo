/// Connects a quiz editor to a shared editing session (#93): the owner's
/// editor to its `CollabSession`, a collaborator's editor to the owner.
library;

import '../../../core/models/models.dart';

abstract interface class EditorLink {
  /// Whether this editor works on somebody else's quiz (a collaborator):
  /// saving happens at the owner, not here.
  bool get isRemote;

  /// Asks to edit question [id]: `null` when granted, else the name of
  /// whoever edits it now.
  Future<String?> lockQuestion(String id);

  void unlockQuestion(String id);

  /// The draft changed in this editor.
  void draftChanged(Quiz before, Quiz after);

  /// The quiz as changed by the others.
  Stream<Quiz> get remoteDrafts;

  /// Question id → name of somebody else editing it.
  Stream<Map<String, String>> get lockHolders;
}
