/// Sharing in the apps.
library;

import 'package:flutter/foundation.dart';
import 'package:flutter/painting.dart';
import 'package:share_plus/share_plus.dart';

import 'meme_share_outcome.dart';

/// Whether this device has a share sheet that takes files.
bool get canShareMemes => defaultTargetPlatform != TargetPlatform.linux;

/// Opens the share sheet with the picture [bytes]; [origin] is where it
/// points to on a tablet.
Future<MemeShareOutcome> shareMemeFile(
  String fileName,
  Uint8List bytes, {
  required String mimeType,
  Rect? origin,
}) async {
  try {
    final result = await SharePlus.instance.share(
      ShareParams(
        files: [XFile.fromData(bytes, mimeType: mimeType, name: fileName)],
        fileNameOverrides: [fileName],
        sharePositionOrigin: origin,
      ),
    );
    return result.status == ShareResultStatus.dismissed
        ? MemeShareOutcome.dismissed
        : MemeShareOutcome.shared;
  } on Object {
    return MemeShareOutcome.failed;
  }
}
