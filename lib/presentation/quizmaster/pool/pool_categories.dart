/// Categories of the question pool, offered by every category field of the
/// editor next to the quiz's own (#4).
library;

import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/data/question_pool_repository.dart';
import 'question_pool_store.dart';

/// The categories of the stored pool, loaded once and refreshed whenever the
/// pool page changes the pool.
abstract final class PoolCategories {
  static final ValueNotifier<List<String>> known = ValueNotifier(const []);

  static bool _loading = false;

  /// Replaces the known categories (the pool page after every change).
  static void update(List<String> categories) {
    if (!listEquals(known.value, categories)) known.value = categories;
  }

  /// Loads the categories of the stored pool once per app run.
  static Future<void> load([QuestionPoolRepository? repository]) async {
    if (_loading) return;
    _loading = true;
    try {
      final pool = await (repository ?? createQuestionPoolRepository()).load();
      update(pool.categories);
    } on Object {
      // Without a readable pool the fields offer the quiz's categories only.
    }
  }

  /// Forgets everything (tests).
  @visibleForTesting
  static void reset() {
    _loading = false;
    known.value = const [];
  }
}
