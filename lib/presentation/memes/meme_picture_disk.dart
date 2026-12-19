/// The disk cache for meme pictures from the LAN host (experimental, #211):
/// IndexedDB in browsers (the only storage that works on a plain
/// `http://192.168…` address), a folder in the apps. One party at a time,
/// at most [memePictureDiskBytes], emptied when the party ends.
library;

export 'meme_picture_disk_stub.dart'
    if (dart.library.js_interop) 'meme_picture_disk_web.dart'
    if (dart.library.io) 'meme_picture_disk_io.dart';
