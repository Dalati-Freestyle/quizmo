import '../engine/answer_evaluation.dart';
import 'json.dart';

/// How the numbers of an estimation question are written (quiz schema 18).
///
/// The value itself is always a plain number; the time formats store
/// seconds, so scoring, tolerance and relative deviation stay the same.
enum EstimationValueFormat {
  /// A decimal number, e.g. `655` or `1,5`.
  number,

  /// Minutes and seconds, e.g. `33:58` (2038 seconds).
  minutesSeconds,

  /// Hours, minutes and seconds, e.g. `1:02:03` (3723 seconds).
  hoursMinutesSeconds;

  /// Restores a format from its stored [name]; the deserialization boundary.
  static EstimationValueFormat fromJson(Object? name) {
    for (final format in values) {
      if (format.name == name) return format;
    }
    throw JsonContractException('Unknown estimation value format "$name".');
  }

  /// Whether values are times (stored as seconds).
  bool get isTime => this != number;

  /// The pattern shown to whoever enters a value, empty for numbers.
  String get pattern => switch (this) {
    number => '',
    minutesSeconds => 'mm:ss',
    hoursMinutesSeconds => 'h:mm:ss',
  };

  /// An example in this format, for hints and error messages.
  String get example => switch (this) {
    number => '655',
    minutesSeconds => '33:58',
    hoursMinutesSeconds => '1:02:03',
  };

  /// Reads [text] in this format; `null` when it is not a valid value.
  ///
  /// Numbers may have thousands separators. `40.000` alone can be read both
  /// ways: with [german] conventions it is 40000, otherwise 40 (and `40,000`
  /// the other way round); [readBack] shows how it was read.
  double? parse(String text, {bool german = false}) {
    if (this == number) return _parseNumber(text, german: german);
    final trimmed = text.trim().replaceAll(',', '.');
    if (trimmed.isEmpty) return null;
    // A plain number in a time format counts as seconds (#64): `90` is
    // 1:30, `2323` is 38:43. Typing a colon is awkward on phones.
    if (_seconds.hasMatch(trimmed)) return double.parse(trimmed);
    final match = (this == minutesSeconds ? _minutesSeconds : _hoursMinutes)
        .firstMatch(trimmed);
    if (match == null) return null;
    final negative = match.namedGroup('sign') == '-';
    final hours = this == hoursMinutesSeconds
        ? int.parse(match.namedGroup('hours')!)
        : 0;
    final minutes = int.parse(match.namedGroup('minutes')!);
    final seconds = double.parse(match.namedGroup('seconds')!);
    if (seconds >= 60) return null;
    if (this == hoursMinutesSeconds && minutes >= 60) return null;
    final total = hours * 3600 + minutes * 60 + seconds;
    return negative ? -total : total;
  }

  /// How [text] is read when that is not obvious: a plain number in a time
  /// format shows its time (`2323` → `38:43`), a number that has (or may
  /// have) thousands separators its value (`40.000` → `40000`); otherwise
  /// `null`.
  String? readBack(String text, {bool german = false}) {
    if (isTime ? text.contains(':') : !_maybeGrouped.hasMatch(text.trim())) {
      return null;
    }
    final value = parse(text, german: german);
    return value == null ? null : format(value);
  }

  static double? _parseNumber(String text, {required bool german}) {
    // Spaces and apostrophes only ever group thousands.
    var digits = text.trim();
    if (_spaced.hasMatch(digits)) digits = digits.replaceAll(_space, '');
    final dots = '.'.allMatches(digits).length;
    final commas = ','.allMatches(digits).length;
    // The separator of the thousands, when there is one.
    final String? group;
    if (dots > 0 && commas > 0) {
      // The later one separates the decimals.
      group = digits.lastIndexOf(',') > digits.lastIndexOf('.') ? '.' : ',';
    } else if (dots > 1 || commas > 1) {
      group = dots > 1 ? '.' : ',';
    } else {
      final usual = german ? '.' : ',';
      group = digits.contains(usual) && _maybeGrouped.hasMatch(digits)
          ? usual
          : null;
    }
    if (group != null) {
      final decimal = group == '.' ? ',' : '.';
      final whole = digits.split(decimal).first;
      if (!RegExp('^[-+]?\\d{1,3}(?:${RegExp.escape(group)}\\d{3})+\$')
          .hasMatch(whole)) {
        return null;
      }
      digits = digits.replaceAll(group, '');
    }
    final value = double.tryParse(digits.replaceAll(',', '.'));
    return value != null && value.isFinite ? value : null;
  }

  /// [value] written in this format: `33:58` for 2038 seconds.
  String format(double value) {
    if (this == number || !value.isFinite) return formatNumber(value);
    // Rounded to milliseconds, so 59.9999 never shows as "0:60".
    final millis = (value.abs() * 1000).round();
    final sign = value < 0 && millis > 0 ? '-' : '';
    final wholeSeconds = millis ~/ 1000;
    final fraction = millis % 1000;
    final seconds = (wholeSeconds % 60).toString().padLeft(2, '0');
    final fractionText = fraction == 0
        ? ''
        : '.${fraction.toString().padLeft(3, '0').replaceFirst(RegExp(r'0+$'), '')}';
    if (this == minutesSeconds) {
      return '$sign${wholeSeconds ~/ 60}:$seconds$fractionText';
    }
    final minutes = (wholeSeconds ~/ 60 % 60).toString().padLeft(2, '0');
    return '$sign${wholeSeconds ~/ 3600}:$minutes:$seconds$fractionText';
  }

  /// A signed difference such as `+0:12`, `-1:05` or `+12`; `±0` for none.
  String formatDeviation(double delta) {
    final text = format(delta.abs());
    if (text == format(0)) return '±$text';
    return '${delta < 0 ? '-' : '+'}$text';
  }

  /// `40.000`, `1,500`, `1.234.567`, `1 234,5`: thousands or decimals.
  static final _maybeGrouped = RegExp(
    r"^[-+]?[1-9]\d{0,2}(?:[.,\s'’]\d{3})+(?:[.,]\d+)?$",
  );
  static final _spaced = RegExp(r"^[-+]?\d{1,3}(?:[\s'’]\d{3})+(?:[.,]\d+)?$");
  static final _space = RegExp(r"[\s'’]");

  static final _seconds = RegExp(r'^[-+]?\d{1,9}(?:\.\d{1,3})?$');
  static final _minutesSeconds = RegExp(
    r'^(?<sign>[-+])?(?<minutes>\d{1,6}):(?<seconds>\d{2}(?:\.\d{1,3})?)$',
  );
  static final _hoursMinutes = RegExp(
    r'^(?<sign>[-+])?(?<hours>\d{1,4}):(?<minutes>\d{2}):(?<seconds>\d{2}(?:\.\d{1,3})?)$',
  );
}
