/// Reads a Wi-Fi QR code from a picture, e.g. a screenshot of Android's
/// "Share Wi-Fi" screen.
library;

import 'dart:typed_data';

import '../../../core/models/guest_wifi.dart';
import '../../common/qr_picture.dart';

/// Returns the Wi-Fi credentials in [bytes] (PNG, JPEG, …) or `null`.
Future<GuestWifi?> decodeWifiQrImage(Uint8List bytes) async {
  final text = await readQrPicture(bytes);
  return text == null ? null : GuestWifi.tryParseQr(text);
}
