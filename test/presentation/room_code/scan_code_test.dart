/// Scanning a room code with the live camera (#228).
library;

import 'dart:async';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:material_ui/material_ui.dart';
import 'package:quizmo/core/crypto/session_code.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/presentation/common/qr_frame.dart';
import 'package:quizmo/presentation/common/qr_picture.dart';
import 'package:quizmo/presentation/room_code/camera/live_camera_app.dart';
import 'package:quizmo/presentation/room_code/camera/live_camera_types.dart';
import 'package:quizmo/presentation/room_code/read_code_dialog.dart';
import 'package:quizmo/presentation/room_code/room_code_actions.dart';
import 'package:quizmo/presentation/room_code/scan_code_page.dart';

final _server = Uri.parse('https://quiz.example.com');
const _roomId = 'AbCdEfGhIjKlMnOpQrStUvWxYz012345';
final _address = Uri.parse('$_server/rooms/$_roomId?sealed=1');

/// What a camera sees of a dark screen with [codes] side by side.
Future<QrFrame> _frameOf(List<String> codes, {num angle = 0}) async {
  var screen = img.Image(width: 1280, height: 720, numChannels: 4)
    ..clear(img.ColorRgba8(40, 44, 60, 255));
  for (final (i, text) in codes.indexed) {
    final qr = img.decodePng(await drawQrPicture(text, side: 400))!;
    img.compositeImage(screen, qr, dstX: 120 + i * 620, dstY: 160);
  }
  if (angle != 0) {
    screen = img.copyRotate(
      screen,
      angle: angle,
      interpolation: img.Interpolation.linear,
    );
  }
  return (
    width: screen.width,
    height: screen.height,
    brightness: Uint8List.fromList([
      for (final pixel in screen) pixel.luminance.round(),
    ]),
  );
}

class _FakeCamera implements LiveCamera {
  QrFrame? frame;
  int grabbed = 0;
  bool closed = false;

  @override
  Widget buildPreview(BuildContext context) => const Text('preview');

  @override
  Future<QrFrame?> grab() async {
    grabbed++;
    final frame = this.frame;
    return frame == null
        ? null
        : (
            width: frame.width,
            height: frame.height,
            brightness: Uint8List.fromList(frame.brightness),
          );
  }

  @override
  Future<void> close() async => closed = true;
}

void main() {
  final code = RoomCode(server: _server, room: _roomId, key: randomBytes(32));

  test('a frame gives both codes, upright, on its side and tilted', () async {
    for (final angle in [0, 90, 20]) {
      final frame = await _frameOf(['$_address', code.text], angle: angle);
      expect(
        decodeQrFrame(frame),
        unorderedEquals(['$_address', code.text]),
        reason: '$angle°',
      );
    }
  });

  test('an empty or broken frame gives nothing', () async {
    expect(decodeQrFrame(await _frameOf([])), isEmpty);
    expect(
      decodeQrFrame((width: 100, height: 100, brightness: Uint8List(5))),
      isEmpty,
    );
  });

  test('the filling bytes of a camera row are left out', () {
    final plane = Uint8List.fromList([1, 2, 0, 0, 3, 4, 0, 0, 5, 6]);
    final frame = packedRows(plane, width: 2, height: 3, bytesPerRow: 4)!;
    expect(frame.brightness, [1, 2, 3, 4, 5, 6]);
    expect(packedRows(plane, width: 2, height: 4, bytesPerRow: 4), isNull);
  });

  group('the dialog', () {
    final offered = offersCodeScan;
    final opener = openScanCamera;
    setUp(() => offersCodeScan = () => true);
    tearDown(() {
      offersCodeScan = offered;
      openScanCamera = opener;
      RoomKeys.reset();
    });

    Future<Uri? Function()> open(WidgetTester tester) async {
      Uri? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => TextButton(
              onPressed: () async => result = await enterRoomCode(context),
              child: const Text('open'),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();
      return () => result;
    }

    /// Lets the frames be read, which happens off the UI.
    Future<void> until(WidgetTester tester, bool Function() done) async {
      for (var i = 0; i < 200 && !done(); i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)),
        );
        await tester.pump(const Duration(milliseconds: 130));
      }
      expect(done(), isTrue);
    }

    String message(WidgetTester tester) =>
        tester.widget<Text>(find.byKey(const ValueKey('scan-message'))).data!;

    Future<void> scan(WidgetTester tester) async {
      await tester.tap(find.byKey(const ValueKey('read-code-scan')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      await tester.pump();
    }

    testWidgets('scanning comes first and only where there is a camera', (
      tester,
    ) async {
      await open(tester);
      expect(
        tester.getTopLeft(find.byKey(const ValueKey('read-code-scan'))).dy,
        lessThan(
          tester.getTopLeft(find.byKey(const ValueKey('read-code-choose'))).dy,
        ),
      );
      expect(find.byKey(const ValueKey('read-code-paste')), findsOneWidget);
      await tester.tap(find.text('Cancel'));
      await tester.pumpAndSettle();
      offersCodeScan = () => false;
      await open(tester);
      expect(find.byKey(const ValueKey('read-code-scan')), findsNothing);
      expect(find.byKey(const ValueKey('read-code-choose')), findsOneWidget);
    });

    testWidgets('the invitation does not end the scan, the room code does', (
      tester,
    ) async {
      final invitation = (await tester.runAsync(
        () => _frameOf(['$_address']),
      ))!;
      final both = (await tester.runAsync(
        () => _frameOf(['$_address', code.text]),
      ))!;
      final camera = _FakeCamera()..frame = invitation;
      openScanCamera = () async => camera;
      final result = await open(tester);
      await scan(tester);
      expect(find.text('preview'), findsOneWidget);
      await until(tester, () => message(tester).contains('Einladungslink'));
      expect(result(), isNull);
      expect(camera.closed, isFalse);

      camera.frame = both;
      await until(tester, () => result() != null);
      await tester.pumpAndSettle();
      expect(result(), _address);
      expect(RoomKeys.of(_address), code.key);
      expect(camera.closed, isTrue);
      expect(find.byType(AlertDialog), findsNothing);
    });

    testWidgets('a refused or missing camera is explained, other ways stay', (
      tester,
    ) async {
      var problem = CameraProblem.refused;
      _FakeCamera? camera;
      openScanCamera = () async =>
          camera ?? (throw CameraProblemException(problem));
      await open(tester);
      await scan(tester);
      expect(message(tester), contains('nicht benutzen'));
      problem = CameraProblem.missing;
      await tester.tap(find.byKey(const ValueKey('scan-retry')));
      await tester.pumpAndSettle();
      expect(message(tester), contains('keine Kamera'));
      // Allowed meanwhile.
      camera = _FakeCamera();
      await tester.tap(find.byKey(const ValueKey('scan-retry')));
      await tester.pump();
      await tester.pump();
      expect(find.text('preview'), findsOneWidget);
      await tester.tap(find.byKey(const ValueKey('scan-back')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(camera.closed, isTrue);
      expect(find.byKey(const ValueKey('read-code-choose')), findsOneWidget);
      // The last pause between two looks.
      await tester.pump(const Duration(seconds: 1));
    });

    testWidgets('closed before the camera is there, it is switched off', (
      tester,
    ) async {
      final opening = Completer<LiveCamera>();
      openScanCamera = () => opening.future;
      await open(tester);
      await scan(tester);
      await tester.tap(find.byKey(const ValueKey('scan-back')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      final camera = _FakeCamera();
      opening.complete(camera);
      await tester.pump();
      expect(camera.closed, isTrue);
      expect(camera.grabbed, 0);
    });

    testWidgets('a hidden app gives the camera back and opens it again', (
      tester,
    ) async {
      final cameras = <_FakeCamera>[];
      openScanCamera = () async {
        cameras.add(_FakeCamera());
        return cameras.last;
      };
      await open(tester);
      await scan(tester);
      expect(cameras, hasLength(1));
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      expect(cameras.single.closed, isTrue);
      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await tester.pump();
      await tester.pump();
      expect(cameras, hasLength(2));
      expect(cameras.last.closed, isFalse);
      await tester.tap(find.byKey(const ValueKey('scan-back')));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(cameras.last.closed, isTrue);
    });
  });
}
