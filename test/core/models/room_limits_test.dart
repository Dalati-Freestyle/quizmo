import 'package:flutter_test/flutter_test.dart';
import 'package:quizmo/core/models/room_limits.dart';

void main() {
  test('the default is the room measured before #152', () {
    const limits = RoomLimits();
    expect(limits.devices, 128);
    expect(limits.reservedScreens, 8);
    expect(limits.players, 120);
    expect(limits.roster, 256);
  });

  test('the usual reserve is one in sixteen, at most eight', () {
    expect(RoomLimits.reserveFor(2), 0);
    expect(RoomLimits.reserveFor(15), 0);
    expect(RoomLimits.reserveFor(16), 1);
    expect(RoomLimits.reserveFor(64), 4);
    expect(RoomLimits.reserveFor(128), 8);
    expect(RoomLimits.reserveFor(500), 8);
    expect(RoomLimits.forDevices(128), const RoomLimits());
    expect(RoomLimits.forDevices(10).players, 10);
  });

  test('untrusted numbers are brought into the valid range', () {
    expect(RoomLimits.clamped(devices: -5).devices, RoomLimits.minDevices);
    expect(RoomLimits.clamped(devices: 1 << 40).devices, RoomLimits.maxDevices);
    // The reserve always leaves a place for a player.
    final tiny = RoomLimits.clamped(devices: 2, reservedScreens: 99);
    expect(tiny.reservedScreens, 1);
    expect(tiny.players, 1);
    expect(
      RoomLimits.clamped(devices: 200, reservedScreens: 99).reservedScreens,
      RoomLimits.maxReservedScreens,
    );
    expect(RoomLimits.clamped(reservedScreens: -1).reservedScreens, 0);
  });

  test('only whole numbers within the range are a device limit', () {
    expect(RoomLimits.parseDevices('200'), 200);
    expect(RoomLimits.parseDevices(' 64 '), 64);
    expect(RoomLimits.parseDevices('${RoomLimits.maxDevices}'), isNotNull);
    for (final bad in [
      '',
      'abc',
      '12.5',
      '1e3',
      '-4',
      '0',
      '1',
      '${RoomLimits.maxDevices + 1}',
      '99999999999999999999999',
    ]) {
      expect(RoomLimits.parseDevices(bad), isNull, reason: bad);
    }
  });

  test('a relay with a smaller limit shrinks the room', () {
    const wanted = RoomLimits(devices: 300, reservedScreens: 8);
    expect(wanted.within(500), wanted);
    expect(wanted.within(300), wanted);
    final small = wanted.within(128);
    expect(small.devices, 128);
    expect(small.reservedScreens, 8);
    // Never a reserve that eats a small room.
    expect(
      wanted.within(10),
      const RoomLimits(devices: 10, reservedScreens: 0),
    );
  });

  test('the roster holds more than the connected players', () {
    expect(const RoomLimits(devices: 500, reservedScreens: 8).roster, 984);
    expect(const RoomLimits(devices: 20, reservedScreens: 1).roster, 256);
  });
}
