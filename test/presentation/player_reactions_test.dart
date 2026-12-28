/// Reactions on the player device (#131): small, at the edge, never in the
/// way, off per device, a counter with reduced motion.
library;

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/player/player_reactions.dart';
import 'package:quizmo/presentation/settings/reaction_settings.dart';

void main() {
  late StreamController<List<Reaction>> reactions;
  var taps = 0;

  setUp(() {
    reactions = StreamController<List<Reaction>>.broadcast();
    taps = 0;
  });
  tearDown(() => reactions.close());

  Future<void> pump(
    WidgetTester tester, {
    bool visible = true,
    bool reduceMotion = false,
  }) async {
    await tester.pumpWidget(
      MaterialApp(
        home: MediaQuery(
          data: MediaQueryData(disableAnimations: reduceMotion),
          child: Scaffold(
            body: PlayerReactionLayer(
              reactions: reactions.stream,
              settings: ReactionSettings(initial: visible),
              // A button right where the reactions rise.
              child: Align(
                alignment: Alignment.centerRight,
                child: ElevatedButton(
                  key: const ValueKey('under'),
                  onPressed: () => taps++,
                  child: const Text('Senden'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  testWidgets('reactions rise at the edge, never catch a tap, then go', (
    tester,
  ) async {
    await pump(tester);
    reactions.add([Reaction.clap, Reaction.fire]);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
    expect(find.text(Reaction.clap.emoji), findsOneWidget);
    expect(find.text(Reaction.fire.emoji), findsOneWidget);
    final screen = tester.getSize(find.byType(Scaffold));
    expect(
      tester.getRect(find.text(Reaction.clap.emoji)).left,
      greaterThan(screen.width - PlayerReactionLayer.stripWidth - 1),
    );
    await tester.tap(find.byKey(const ValueKey('under')));
    expect(taps, 1);
    await tester.pumpAndSettle();
    expect(find.text(Reaction.clap.emoji), findsNothing);
  });

  testWidgets('at most a few at once', (tester) async {
    await pump(tester);
    reactions.add(List.filled(30, Reaction.laugh));
    await tester.pump();
    expect(
      find.text(Reaction.laugh.emoji),
      findsNWidgets(PlayerReactionLayer.maxVisible),
    );
    await tester.pumpAndSettle();
  });

  testWidgets('switched off, nothing shows', (tester) async {
    await pump(tester, visible: false);
    reactions.add([Reaction.clap]);
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text(Reaction.clap.emoji), findsNothing);
  });

  testWidgets('with reduced motion a counter replaces the motion', (
    tester,
  ) async {
    await pump(tester, reduceMotion: true);
    reactions.add([Reaction.clap, Reaction.clap, Reaction.fire]);
    await tester.pump();
    expect(
      find.byKey(const ValueKey('player-reaction-counter')),
      findsOneWidget,
    );
    expect(
      find.text('${Reaction.clap.emoji} 2 · ${Reaction.fire.emoji} 1'),
      findsOneWidget,
    );
    await tester.pump(const Duration(seconds: 5));
    expect(find.byKey(const ValueKey('player-reaction-counter')), findsNothing);
  });
}
