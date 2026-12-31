/// Pictures in the clipboard of the apps: Windows only.
library;

import 'dart:ffi';
import 'dart:io';
import 'dart:typed_data';

import 'package:ffi/ffi.dart';
import 'package:image/image.dart' as img;
import 'package:win32/win32.dart';

/// Whether [readClipboardPicture] can find a picture on this device.
bool get readsClipboardPictures => Platform.isWindows;

/// Whether [copyPicture] works on this device.
bool get copiesPictures => Platform.isWindows;

/// Largest picture taken from the clipboard.
const _maxBytes = 256 * 1024 * 1024;
const _bitmapFormat = 8; // CF_DIB

int _pngFormat() {
  final name = 'PNG'.toPcwstr(allocator: malloc);
  try {
    return RegisterClipboardFormat(name).value;
  } finally {
    malloc.free(name);
  }
}

Uint8List? _read(int format) {
  if (format == 0 || !IsClipboardFormatAvailable(format).value) return null;
  final handle = GetClipboardData(format).value;
  if (handle == nullptr) return null;
  final memory = HGLOBAL(handle);
  final size = GlobalSize(memory).value;
  if (size <= 0 || size > _maxBytes) return null;
  final data = GlobalLock(memory).value;
  if (data == nullptr) return null;
  try {
    return Uint8List.fromList(data.cast<Uint8>().asTypedList(size));
  } finally {
    GlobalUnlock(memory);
  }
}

/// A bitmap of the clipboard as a BMP file: only the file header is missing.
Uint8List? bitmapFile(Uint8List dib) {
  if (dib.length < 40) return null;
  final head = ByteData.sublistView(dib);
  final headerSize = head.getUint32(0, Endian.little);
  final bits = head.getUint16(14, Endian.little);
  final compression = head.getUint32(16, Endian.little);
  final colours = head.getUint32(32, Endian.little);
  if (headerSize < 40 || headerSize > dib.length) return null;
  // The old header keeps its three (or four) colour masks behind it.
  final masks = headerSize == 40
      ? switch (compression) {
          3 => 12,
          6 => 16,
          _ => 0,
        }
      : 0;
  final palette = colours > 0
      ? colours
      : bits <= 8
      ? 1 << bits
      : 0;
  final offset = 14 + headerSize + masks + palette * 4;
  if (offset > 14 + dib.length) return null;
  final file = Uint8List(14 + dib.length)..setAll(14, dib);
  ByteData.sublistView(file)
    ..setUint8(0, 0x42)
    ..setUint8(1, 0x4d)
    ..setUint32(2, file.length, Endian.little)
    ..setUint32(10, offset, Endian.little);
  return file;
}

/// The picture in the clipboard (PNG or BMP), or `null` when there is none.
Future<Uint8List?> readClipboardPicture() async {
  if (!Platform.isWindows) return null;
  // Another program may hold the clipboard for a moment.
  for (var attempt = 0; attempt < 5; attempt++) {
    if (OpenClipboard(null).value) {
      try {
        if (_read(_pngFormat()) case final png?) return png;
        final dib = _read(_bitmapFormat);
        return dib == null ? null : bitmapFile(dib);
      } finally {
        CloseClipboard();
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  return null;
}

bool _write(int format, Uint8List bytes) {
  final memory = GlobalAlloc(GMEM_MOVEABLE, bytes.length).value;
  if (memory == nullptr) return false;
  final data = GlobalLock(memory).value;
  if (data == nullptr) {
    GlobalFree(memory);
    return false;
  }
  data.cast<Uint8>().asTypedList(bytes.length).setAll(0, bytes);
  GlobalUnlock(memory);
  // From here on the memory belongs to the clipboard.
  if (SetClipboardData(format, HANDLE(memory)).value == nullptr) {
    GlobalFree(memory);
    return false;
  }
  return true;
}

/// Puts the [png] picture into the clipboard, for messengers as well as for
/// programs that only take bitmaps.
Future<bool> copyPicture(Uint8List png) async {
  if (!Platform.isWindows) return false;
  final picture = img.decodePng(png);
  final dib = picture == null
      ? null
      : Uint8List.sublistView(
          img.encodeBmp(picture.convert(numChannels: 3)),
          14,
        );
  for (var attempt = 0; attempt < 5; attempt++) {
    if (OpenClipboard(null).value) {
      try {
        EmptyClipboard();
        final wrote = _write(_pngFormat(), png);
        final bitmap = dib != null && _write(_bitmapFormat, dib);
        return wrote || bitmap;
      } finally {
        CloseClipboard();
      }
    }
    await Future<void>.delayed(const Duration(milliseconds: 40));
  }
  return false;
}

/// Pictures and texts pasted with the keys of the browser or dropped on the
/// page; the apps read the clipboard themselves. Returns how to stop.
void Function() listenForPastes({
  required void Function(Uint8List picture) onPicture,
  required void Function(String text) onText,
}) => () {};
