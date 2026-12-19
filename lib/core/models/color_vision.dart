/// Colour vision modes (#163): which colours a screen paints for people who
/// cannot tell the usual ones apart. Files, snapshots and the protocol keep
/// the palette names; only the painted colour changes.
library;

import 'dart:math' as math;

import 'team_color.dart';

/// The status colours of one brightness, as 32 bit ARGB values.
typedef StatusColors = ({
  int success,
  int onSuccess,
  int successContainer,
  int onSuccessContainer,
  int warning,
  int onWarning,
  int warningContainer,
  int onWarningContainer,
  int error,
  int onError,
  int errorContainer,
  int onErrorContainer,
});

/// How the people in front of a screen see colours.
enum ColorVision {
  /// The normal palettes.
  off('Aus', null),

  /// No red cones.
  protanopia('Protanopie (Rot)', [
    [0.152286, 1.052583, -0.204868],
    [0.114503, 0.786281, 0.099216],
    [-0.003882, -0.048116, 1.051998],
  ]),

  /// No green cones.
  deuteranopia('Deuteranopie (Grün)', [
    [0.367322, 0.860646, -0.227968],
    [0.280085, 0.672501, 0.047413],
    [-0.011820, 0.042940, 0.968881],
  ]),

  /// No blue cones.
  tritanopia('Tritanopie (Blau)', [
    [1.255528, -0.076749, -0.178779],
    [-0.078411, 0.930809, 0.147602],
    [0.004733, 0.691367, 0.303900],
  ]);

  const ColorVision(this.labelKey, this._matrix);

  /// Message key of the name.
  final String labelKey;

  /// Simulation on linear RGB (Machado, Oliveira and Fernandes 2009).
  final List<List<double>>? _matrix;

  /// The mode named [name]; unknown names are [off].
  static ColorVision byName(String? name) =>
      values.where((vision) => vision.name == name).firstOrNull ?? off;

  /// The colour painted for [color]. The palettes were searched by computer:
  /// any two colours stay apart for the people of the mode, the first eight
  /// (the usual teams) far apart, every hue as near to its name as possible,
  /// and all of them in the brightness range of [TeamColor].
  int paint(TeamColor color) => switch (this) {
    off => color.argb,
    protanopia => _protanopia[color.index],
    deuteranopia => _deuteranopia[color.index],
    tritanopia => _tritanopia[color.index],
  };

  /// The painted colour of a stored team colour value.
  int paintValue(int argb) =>
      this == off ? argb : paint(TeamColor.nearest(argb));

  /// Right, attention and wrong for dark or light grounds; `null` keeps the
  /// normal ones.
  StatusColors? status({required bool dark}) => switch (this) {
    off => null,
    protanopia || deuteranopia => dark ? _blueOrangeDark : _blueOrangeLight,
    tritanopia => dark ? _greenRedDark : _greenRedLight,
  };

  /// How far apart [a] and [b] (RGB) look in this mode: the distance in
  /// CIELAB after the simulation. From about 10 two marks are told apart at a
  /// glance.
  double distance(int a, int b) {
    final (x, y) = (_lab(a), _lab(b));
    return math.sqrt(
      math.pow(x.$1 - y.$1, 2) +
          math.pow(x.$2 - y.$2, 2) +
          math.pow(x.$3 - y.$3, 2),
    );
  }

  (double, double, double) _lab(int rgb) {
    double linear(int shift) {
      final value = ((rgb >> shift) & 0xFF) / 255;
      return value <= 0.04045
          ? value / 12.92
          : math.pow((value + 0.055) / 1.055, 2.4).toDouble();
    }

    var color = [linear(16), linear(8), linear(0)];
    if (_matrix case final matrix?) {
      color = [
        for (final row in matrix)
          (row[0] * color[0] + row[1] * color[1] + row[2] * color[2])
              .clamp(0.0, 1.0)
              .toDouble(),
      ];
    }
    final r = color[0], g = color[1], b = color[2];
    double curve(double t) =>
        t > 0.008856 ? math.pow(t, 1 / 3).toDouble() : 7.787 * t + 16 / 116;
    final x = curve((0.4124 * r + 0.3576 * g + 0.1805 * b) / 0.95047);
    final y = curve(0.2126 * r + 0.7152 * g + 0.0722 * b);
    final z = curve((0.0193 * r + 0.1192 * g + 0.9505 * b) / 1.08883);
    return (116 * y - 16, 500 * (x - y), 200 * (y - z));
  }
}

// In the order of [TeamColor].
const _protanopia = [
  0xFF4B71D5, 0xFF1D9D90, 0xFFA8531B, 0xFF7F53F2, //
  0xFF28A25C, 0xFFC23B66, 0xFFA58E11, 0xFF2C94C2,
  0xFFC03A2C, 0xFF809841, 0xFF605CAA, 0xFF87675E,
  0xFF30916F, 0xFFBD71CD, 0xFF627F8E, 0xFFD75D14,
];
const _deuteranopia = [
  0xFF3B60C0, 0xFF249F8D, 0xFF9A5321, 0xFF035CE1, //
  0xFF2AA25C, 0xFFB870E4, 0xFFB38900, 0xFF07719A,
  0xFFC93717, 0xFF7C9343, 0xFF6081E6, 0xFF8A6C61,
  0xFF06796A, 0xFFAF62B4, 0xFF5F7E90, 0xFFE46A40,
];
const _tritanopia = [
  0xFF787FED, 0xFF1B9E8F, 0xFFDC7224, 0xFF9352CC, //
  0xFF3D7223, 0xFFA94573, 0xFFA48B15, 0xFF918BAD,
  0xFFBD3629, 0xFF6F7F1B, 0xFF5264B9, 0xFF856B60,
  0xFF0F7D6E, 0xFFAC61B5, 0xFF67808B, 0xFFE76227,
];

const StatusColors _blueOrangeDark = (
  success: 0xFF7CC0FF,
  onSuccess: 0xFF00264A,
  successContainer: 0xFF0E3A5E,
  onSuccessContainer: 0xFFCFE6FF,
  warning: 0xFFFFE27A,
  onWarning: 0xFF2E2400,
  warningContainer: 0xFF4A3D00,
  onWarningContainer: 0xFFFFECA8,
  error: 0xFFFF8A4C,
  onError: 0xFF331200,
  errorContainer: 0xFF6B2A00,
  onErrorContainer: 0xFFFFDCC8,
);
const StatusColors _blueOrangeLight = (
  success: 0xFF0A4C86,
  onSuccess: 0xFFFFFFFF,
  successContainer: 0xFFD3E6FA,
  onSuccessContainer: 0xFF00274A,
  warning: 0xFF6B5000,
  onWarning: 0xFFFFFFFF,
  warningContainer: 0xFFFFE9A8,
  onWarningContainer: 0xFF2B2000,
  error: 0xFF6E1800,
  onError: 0xFFFFFFFF,
  errorContainer: 0xFFFFDACB,
  onErrorContainer: 0xFF3A0E00,
);
const StatusColors _greenRedDark = (
  success: 0xFF5FDDB0,
  onSuccess: 0xFF003826,
  successContainer: 0xFF0B4A38,
  onSuccessContainer: 0xFFA5F2D6,
  warning: 0xFFFFD9A0,
  onWarning: 0xFF2E1C00,
  warningContainer: 0xFF553600,
  onWarningContainer: 0xFFFFDDA8,
  error: 0xFFFF7468,
  onError: 0xFF3D0005,
  errorContainer: 0xFF6E1010,
  onErrorContainer: 0xFFFFDAD6,
);
const StatusColors _greenRedLight = (
  success: 0xFF00594A,
  onSuccess: 0xFFFFFFFF,
  successContainer: 0xFFC2F0E2,
  onSuccessContainer: 0xFF00302A,
  warning: 0xFF5A4636,
  onWarning: 0xFFFFFFFF,
  warningContainer: 0xFFFFDEA3,
  onWarningContainer: 0xFF2B1B00,
  error: 0xFF9E1012,
  onError: 0xFFFFFFFF,
  errorContainer: 0xFFFFD9D5,
  onErrorContainer: 0xFF40000A,
);
