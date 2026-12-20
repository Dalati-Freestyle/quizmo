/// The design panel of the quiz editor (#97).
library;

import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/data/quiz_import_export.dart';
import 'package:quizmo/core/models/models.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';
import 'package:quizmo/presentation/quizmaster/editor/design_editor_panel.dart';
import 'package:quizmo/presentation/settings/design_templates.dart';

void main() {
  late Quiz quiz;
  late List<QuizDesign> changes;
  late MemoryDesignTemplateStore store;

  setUp(() {
    quiz = parseQuizImport(
      File('test/fixtures/quiz_v25_with_media.quizmo.json').readAsStringSync(),
    );
    changes = [];
    store = MemoryDesignTemplateStore();
  });

  Future<void> show(WidgetTester tester, QuizDesign design) async {
    tester.view.physicalSize = const Size(1200, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MaterialApp(
        localizationsDelegates: const [AppLocalizations.delegate],
        theme: QuizmoApp.buildTheme(Brightness.dark),
        home: Scaffold(
          body: SingleChildScrollView(
            child: DesignEditorPanel(
              quiz: quiz.copyWith(design: design),
              onChanged: changes.add,
              store: store,
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('swatches and hex input set the colours', (tester) async {
    await show(tester, QuizDesign.none);
    await tester.tap(
      find.descendant(
        of: find.byKey(const ValueKey('design-background')),
        matching: find.byTooltip('Navy'),
      ),
    );
    expect(changes.last.backgroundColor, 0x14213D);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('design-accent')),
        matching: find.byType(TextField),
      ),
      '#ffb300',
    );
    expect(changes.last.accentColor, 0xFFB300);
    await tester.enterText(
      find.descendant(
        of: find.byKey(const ValueKey('design-accent')),
        matching: find.byType(TextField),
      ),
      'gelb',
    );
    await tester.pump();
    expect(find.text('Format: #RRGGBB'), findsOneWidget);
  });

  testWidgets('fonts are chips and poor contrast is named', (tester) async {
    await show(
      tester,
      const QuizDesign(backgroundColor: 0x777777, accentColor: 0x787878),
    );
    expect(find.textContaining('Buttons are hard to see'), findsOneWidget);
    expect(
      find.textContaining('is hard to see on this background'),
      findsWidgets,
    );
    await tester.tap(find.byKey(const ValueKey('design-font-serif')));
    expect(changes.last.font, QuizFont.serif);
    await tester.tap(find.byKey(const ValueKey('design-reset')));
    expect(changes.last, QuizDesign.none);
  });

  testWidgets('a design is saved as a template', (tester) async {
    const design = QuizDesign(accentColor: 0xE63946, font: QuizFont.serif);
    await show(tester, design);
    await tester.tap(find.byKey(const ValueKey('design-template-store')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('design-template-name')),
      'Verein',
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('design-template-save')));
    await tester.pumpAndSettle();
    expect((await store.load()).single.design, design);
  });

  testWidgets('a saved template is applied to the quiz', (tester) async {
    const design = QuizDesign(accentColor: 0xE63946, font: QuizFont.serif);
    await store.save(const DesignTemplate(name: 'Verein', design: design));
    await show(tester, QuizDesign.none);
    await tester.tap(find.byKey(const ValueKey('design-template-Verein')));
    expect(changes.last, design);
  });

  test('templates round-trip through JSON', () {
    const template = DesignTemplate(
      name: 'Firma',
      design: QuizDesign(backgroundColor: 0x0B132B),
    );
    final restored = DesignTemplate.fromJson(template.toJson());
    expect(restored.name, 'Firma');
    expect(restored.design, template.design);
  });
}
