/// Heavy work (decoding and encoding the libraries, hashing pictures) away
/// from the UI isolate, so loading indicators keep turning and the app stays
/// responsive with libraries of several hundred megabytes.
///
/// On `dart:io` platforms the work runs in a short-lived isolate of the same
/// group: strings (the Base64 media inside the documents) are shared, not
/// copied, and the result comes back without a copy. Browsers have no such
/// isolates; there the work runs on the next event-loop turn.
///
/// A closure sent to an isolate takes every variable of its surroundings
/// along: inside a `State` that is the whole widget tree, which the VM
/// refuses (#159). Views therefore use [computeInBackground] with a top level
/// or static function.
library;

import 'background_web.dart' if (dart.library.io) 'background_io.dart';

export 'background_inline.dart';
export 'background_web.dart' if (dart.library.io) 'background_io.dart';

/// Runs the top level or static function [work] with [message] in the
/// background. Nothing but the two is sent, wherever the call stands.
Future<R> computeInBackground<M, R>(R Function(M message) work, M message) =>
    runInBackground(() => work(message));
