import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/engine/session_access.dart';
import 'package:quizmo/presentation/quizmaster/admission_request_host.dart';

void main() {
  Future<SessionAccess> pump(WidgetTester tester) async {
    final access = SessionAccess(
      const SessionAccessState(requireApproval: true),
    );
    addTearDown(access.close);
    await tester.pumpWidget(
      MaterialApp(
        home: AdmissionRequestHost(
          access: access,
          child: const Scaffold(body: Text('Dashboard')),
        ),
      ),
    );
    return access;
  }

  testWidgets('a new join request opens the dialog with its team', (
    tester,
  ) async {
    final access = await pump(tester);
    expect(find.byKey(const ValueKey('admission-dialog')), findsNothing);
    access.request('c1', 'Ada', teamName: 'Füchse', newTeam: true);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-dialog')), findsOneWidget);
    expect(find.text('Neue Beitrittsanfrage'), findsOneWidget);
    expect(find.text('Neues Team: Füchse'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admission-approve-c1')));
    await tester.pumpAndSettle();
    expect(access.state.requests['c1']?.decision, AdmissionDecision.approved);
    // Nothing waits any more: the dialog closes by itself.
    expect(find.byKey(const ValueKey('admission-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('admission-badge')), findsNothing);
  });

  testWidgets('several requests show in one list with "Alle zulassen"', (
    tester,
  ) async {
    final access = await pump(tester);
    access.request('c1', 'Ada', teamName: 'Füchse');
    access.request('c2', 'Linus');
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-dialog')), findsOneWidget);
    expect(find.text('2 Beitrittsanfragen'), findsOneWidget);
    expect(find.text('Team: Füchse'), findsOneWidget);
    expect(find.text('Solo'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admission-approve-all')));
    await tester.pumpAndSettle();
    expect(access.waitingIds, isEmpty);
    expect(find.byKey(const ValueKey('admission-dialog')), findsNothing);
  });

  testWidgets('a closed dialog leaves a counter that reopens it', (
    tester,
  ) async {
    final access = await pump(tester);
    access.request('c1', 'Ada');
    await tester.pumpAndSettle();
    await tester.tap(find.text('Später'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('admission-dialog')), findsNothing);
    expect(find.byKey(const ValueKey('admission-badge')), findsOneWidget);
    expect(find.text('Dashboard'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('admission-badge')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('admission-reject-c1')));
    await tester.pumpAndSettle();
    expect(access.state.requests['c1']?.decision, AdmissionDecision.rejected);
    expect(find.byKey(const ValueKey('admission-badge')), findsNothing);
  });

  test('dashboard and preview both get the pop-up (shared host wrapper)', () {
    final sections = File('lib/presentation/quizmaster/game_sections.dart')
        .readAsStringSync();
    expect(sections, contains('AdmissionRequestHost('));
  });
}
