/// Browsers never host in the LAN: nothing to keep alive.
library;

/// Called when the room opened.
Future<void> hostingStarted({
  required String title,
  required String text,
}) async {}

/// Called when the room closed.
Future<void> hostingStopped() async {}
