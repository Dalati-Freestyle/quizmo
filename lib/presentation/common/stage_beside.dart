/// Tells the views of a player page that the TV view stands next to them.
library;

import 'package:flutter/widgets.dart';

/// Marks a page that shows the TV view and the player's own controls side by
/// side. What the stage shows already (question, media, hints' media,
/// solution, everybody's answers) is left out beside it, and the stage leaves
/// out what the player answers right next to it (options, join codes).
class StageBeside extends InheritedWidget {
  /// Marks [child], which holds both sides.
  const StageBeside({required super.child, super.key});

  /// Whether [context] stands on such a page.
  static bool of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<StageBeside>() != null;

  @override
  bool updateShouldNotify(StageBeside oldWidget) => false;
}
