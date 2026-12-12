/// Renders widgets to PNG files with the real interface fonts, for looking at
/// a design change (not for regression tests).
///
/// Usage in a throwaway test file:
///
/// ```dart
/// testWidgets('home', (tester) async {
///   await shot(tester, 'home_phone', const RoleSelectionPage(),
///       size: const Size(390, 844));
/// });
/// ```
///
/// Run with `flutter test --update-goldens <file>`; the pictures land in a
/// `shots/` folder next to the test file.
library;

import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/presentation/app.dart';
import 'package:quizmo/presentation/l10n/app_localizations.dart';

bool _fontsLoaded = false;

/// Loads the bundled fonts and the Material icons into the test binding.
Future<void> loadDesignFonts() async {
  if (_fontsLoaded) return;
  _fontsLoaded = true;
  Future<void> load(String family, List<String> files) async {
    final loader = FontLoader(family);
    for (final file in files) {
      final bytes = File(file).readAsBytesSync();
      loader.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await loader.load();
  }

  await load('Bowlby One', ['assets/fonts/ui/BowlbyOne-Regular.ttf']);
  await load('Bricolage Grotesque', [
    'assets/fonts/ui/BricolageGrotesque-ExtraBold.ttf',
  ]);
  await load('Figtree', [
    'assets/fonts/ui/Figtree-Regular.ttf',
    'assets/fonts/ui/Figtree-SemiBold.ttf',
    'assets/fonts/ui/Figtree-Bold.ttf',
  ]);
  final flutterRoot = Platform.environment['FLUTTER_ROOT'];
  if (flutterRoot != null) {
    final icons = File(
      '$flutterRoot/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    );
    if (icons.existsSync()) {
      final loader = FontLoader('MaterialIcons')
        ..addFont(
          Future.value(ByteData.sublistView(icons.readAsBytesSync())),
        );
      await loader.load();
    }
  }
}

/// Pumps [child] inside the app theme at [size] and writes `shots/<name>.png`.
///
/// [wrap] false pumps [child] as it is (it brings its own `MaterialApp`).
Future<void> shot(
  WidgetTester tester,
  String name,
  Widget child, {
  Size size = const Size(390, 844),
  Brightness brightness = Brightness.dark,
  Locale locale = const Locale('en'),
  bool wrap = true,
  Duration settle = const Duration(milliseconds: 600),
}) async {
  await loadDesignFonts();
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  await tester.pumpWidget(
    wrap
        ? MaterialApp(
            debugShowCheckedModeBanner: false,
            locale: locale,
            supportedLocales: AppLocalizations.supportedLocales,
            localizationsDelegates: const [
              AppLocalizations.delegate,
              GlobalMaterialLocalizations.delegate,
              GlobalWidgetsLocalizations.delegate,
              GlobalCupertinoLocalizations.delegate,
            ],
            theme: QuizmoApp.buildTheme(brightness),
            home: child,
          )
        : child,
  );
  await tester.pump(settle);
  await expectLater(
    find.byType(MaterialApp).first,
    matchesGoldenFile('shots/$name.png'),
  );
}
