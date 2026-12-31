/// The place for the key of the fixed meme sets on this device: the secure
/// storage of installed apps, the key store of browsers (conditional export).
library;

export 'library_key_vault_app.dart'
    if (dart.library.js_interop) 'library_key_vault_web.dart';
export 'library_key_vault_contract.dart';
