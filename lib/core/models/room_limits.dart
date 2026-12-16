/// How many devices one room serves (#152).
///
/// Pure Dart without dependencies: the hub, the internet relay and the host
/// settings share it.
library;

/// The size of a room: [devices] sockets in total, of which
/// [reservedScreens] are kept free for TVs and co-hosts, so players can
/// never crowd them out.
final class RoomLimits {
  /// Creates limits; values outside the valid range are a programming error,
  /// user input goes through [RoomLimits.parseDevices] and [clamped]. Only
  /// the load test builds rooms beyond [maxDevices], to find the limit.
  const RoomLimits({
    this.devices = defaultDevices,
    this.reservedScreens = defaultReservedScreens,
  }) : assert(devices >= minDevices),
       assert(reservedScreens >= 0 && reservedScreens < devices);

  /// A room of [devices] sockets with the usual reserve ([reserveFor]);
  /// [devices] is brought into the valid range.
  factory RoomLimits.forDevices(int devices) => RoomLimits.clamped(
    devices: devices,
    reservedScreens: reserveFor(devices),
  );

  /// Limits from untrusted numbers: [devices] is brought into
  /// [minDevices]..[maxDevices], the reserve is at most [maxReservedScreens]
  /// and always leaves one place for a player.
  factory RoomLimits.clamped({
    int devices = defaultDevices,
    int reservedScreens = defaultReservedScreens,
  }) {
    final total = devices < minDevices
        ? minDevices
        : devices > maxDevices
        ? maxDevices
        : devices;
    var reserve = reservedScreens < 0 ? 0 : reservedScreens;
    if (reserve > maxReservedScreens) reserve = maxReservedScreens;
    if (reserve > total - 1) reserve = total - 1;
    return RoomLimits(devices: total, reservedScreens: reserve);
  }

  /// The default on every platform: the size the host was measured with
  /// before #152 (`docs/performance.md`, section 2). Android hosts and the
  /// relay in its container are not measured beyond it.
  static const defaultDevices = 128;

  /// A room needs the host's TV and at least one player.
  static const minDevices = 2;

  /// The largest room the setting and the relay accept: the largest step of
  /// the load test (`tool/bench/load_test.dart`) that ran through both when
  /// the room filled up and when everybody joined at once. At 500 the room
  /// that filled up did not get through (`docs/performance.md`, section 2).
  static const maxDevices = 300;

  /// Places of a default room only TVs and co-hosts may take.
  static const defaultReservedScreens = 8;

  /// The usual reserve of a room of [devices] sockets: one in sixteen, at
  /// most [defaultReservedScreens], so a small room keeps its player places.
  static int reserveFor(int devices) {
    final reserve = devices ~/ 16;
    return reserve < 0
        ? 0
        : reserve > defaultReservedScreens
        ? defaultReservedScreens
        : reserve;
  }

  /// Upper bound of the reserve.
  static const maxReservedScreens = 32;

  /// Sockets of the room: players, TVs and co-hosts together.
  final int devices;

  /// Places among [devices] that players never get.
  final int reservedScreens;

  /// Most player devices (joined, joining or browsing the lobby).
  int get players => devices - reservedScreens;

  /// Most roster entries: players who left keep their entry (they may come
  /// back), so the roster holds more than the connected ones.
  int get roster => players * 2 < 256 ? 256 : players * 2;

  /// The same reserve in a room of at most [devices] sockets (the limit of
  /// a relay); never larger than this room.
  RoomLimits within(int devices) {
    if (devices >= this.devices) return this;
    final reserve = reserveFor(devices);
    return RoomLimits.clamped(
      devices: devices,
      reservedScreens: reserve < reservedScreens ? reserve : reservedScreens,
    );
  }

  /// Reads a device limit typed by a person or set in the environment;
  /// `null` when [text] is no whole number within the valid range.
  static int? parseDevices(String text) {
    final value = int.tryParse(text.trim());
    if (value == null || value < minDevices || value > maxDevices) return null;
    return value;
  }

  @override
  bool operator ==(Object other) =>
      other is RoomLimits &&
      other.devices == devices &&
      other.reservedScreens == reservedScreens;

  @override
  int get hashCode => Object.hash(devices, reservedScreens);

  @override
  String toString() => 'RoomLimits($devices, reserved: $reservedScreens)';
}
