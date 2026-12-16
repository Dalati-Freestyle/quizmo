/// Links that open the installed app (`quizmo://handover?link=…`, #176);
/// only Android hands them over, every other platform has none.
library;

export 'app_links_stub.dart' if (dart.library.io) 'app_links_io.dart';
