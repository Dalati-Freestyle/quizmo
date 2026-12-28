import 'package:material_ui/material_ui.dart';

/// Date and time of the save the way the language writes them.
String savedAtText(BuildContext context, int micros) {
  final at = DateTime.fromMicrosecondsSinceEpoch(micros);
  final words = MaterialLocalizations.of(context);
  final time = words.formatTimeOfDay(
    TimeOfDay.fromDateTime(at),
    alwaysUse24HourFormat: MediaQuery.alwaysUse24HourFormatOf(context),
  );
  return '${words.formatFullDate(at)}, $time';
}
