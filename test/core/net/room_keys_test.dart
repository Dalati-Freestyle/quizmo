import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/crypto/streaming_aead.dart';
import 'package:quizmo/core/net/room_keys.dart';
import 'package:quizmo/core/net/session_uri.dart';

final class _Memory implements RoomKeyStorage {
  String? text;
  @override
  Future<String?> read() async => text;
  @override
  Future<void> write(String? text) async => this.text = text;
}

void main() {
  final room = Uri.parse(
    'https://quiz.example.com/rooms/AbCdEfGhIjKlMnOpQrStUvWx?sealed=1',
  );
  tearDown(RoomKeys.reset);

  test(
    'a guest finds the key again after a reload, for the room only',
    () async {
      final storage = _Memory();
      RoomKeys.reset(storage: storage);
      final key = randomBytes(32);
      await RoomKeys.keep(room, key);
      RoomKeys.reset(storage: storage);
      expect(RoomKeys.of(room), isNull);
      await RoomKeys.load();
      expect(RoomKeys.of(room.replace(path: '${room.path}/tv')), key);
      expect(RoomKeys.of(room.replace(host: 'other.example.com')), isNull);
      await RoomKeys.forget(room);
      expect(storage.text, isNull);
      expect(RoomKeys.of(room), isNull);
    },
  );

  test('a key that is too old is not used', () async {
    final storage = _Memory();
    RoomKeys.reset(storage: storage);
    await RoomKeys.keep(room, randomBytes(32));
    storage.text = storage.text!.replaceAll(
      RegExp(r'"until":\d+'),
      '"until":1',
    );
    RoomKeys.reset(storage: storage);
    await RoomKeys.load();
    expect(RoomKeys.of(room), isNull);
  });

  test(
    'the own key of a host is never stored nor forgotten by a player view',
    () async {
      final storage = _Memory();
      RoomKeys.reset(storage: storage);
      final key = randomBytes(32);
      RoomKeys.use(room, key);
      await RoomKeys.keep(room, randomBytes(32));
      await RoomKeys.forget(room);
      expect(RoomKeys.of(room), key);
      expect(storage.text, isNull);
    },
  );

  test('the invitation keeps its mark and never a key', () {
    expect(saysSealed(room), isTrue);
    expect(sessionUri(room).queryParameters, {'sealed': '1'});
    expect(saysSealed(Uri.parse('http://192.168.1.4:8080/?sealed=1')), isFalse);
  });
}
