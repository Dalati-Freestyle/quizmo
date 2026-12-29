/// The fixed meme sets of the own server (#228): their key, their settings
/// and the access to them exist in installed apps only. Browsers get the
/// empty variant, so the web app the server delivers contains nothing that
/// asks for the key (`test/core/web_app_contents_test.dart`).
library;

export 'server_library_app.dart'
    if (dart.library.js_interop) 'server_library_none.dart';
