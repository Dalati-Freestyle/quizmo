import '../../core/data/media_store.dart';
import 'indexed_db_media_store.dart';

/// The browser keeps the media in IndexedDB.
MediaStore createMediaStore() => IndexedDbMediaStore();
