/// Saved quiz designs (#97): reusable looks such as "Verein" or "Firma" that
/// the editor applies to a quiz. Stored per device.
library;

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/models/models.dart';

/// A named, saved [QuizDesign].
@immutable
final class DesignTemplate {
  /// Creates a template.
  const DesignTemplate({required this.name, required this.design});

  /// Restores a template from [json].
  factory DesignTemplate.fromJson(JsonMap json) => DesignTemplate(
    name: json.readString('name'),
    design: QuizDesign.fromJson(json.readObject('design')),
  );

  /// Name shown in the editor.
  final String name;

  /// The saved look, the logo with its bytes.
  final QuizDesign design;

  /// Serializes the template.
  JsonMap toJson() => {'name': name, 'design': design.toJson()};
}

/// Keeps the saved designs of this device.
class DesignTemplateStore {
  /// Creates the store.
  DesignTemplateStore();

  /// The store of this app.
  static DesignTemplateStore instance = DesignTemplateStore();

  /// Replaces [instance] (tests).
  @visibleForTesting
  static void useStore(DesignTemplateStore store) => instance = store;

  static const _key = 'quizmo.design.templates';

  late final _preferences = SharedPreferencesAsync();

  /// The saved designs, sorted by name; damaged entries are skipped.
  Future<List<DesignTemplate>> load() async {
    try {
      final raw = await _preferences.getString(_key);
      if (raw == null) return const [];
      final decoded = jsonDecode(raw);
      if (decoded is! List) return const [];
      return [
        for (final entry in decoded)
          if (entry is Map<String, Object?>) ?_tryRead(entry),
      ]..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    } on Object {
      return const [];
    }
  }

  DesignTemplate? _tryRead(JsonMap json) {
    try {
      return DesignTemplate.fromJson(json);
    } on Object {
      return null;
    }
  }

  /// Saves [template], replacing one with the same name.
  Future<void> save(DesignTemplate template) async {
    final templates = [
      for (final saved in await load())
        if (saved.name.toLowerCase() != template.name.toLowerCase()) saved,
      template,
    ];
    await _write(templates);
  }

  /// Deletes the template called [name].
  Future<void> delete(String name) async => _write([
    for (final saved in await load())
      if (saved.name != name) saved,
  ]);

  Future<void> _write(List<DesignTemplate> templates) => _preferences.setString(
    _key,
    jsonEncode([for (final t in templates) t.toJson()]),
  );
}

/// A store in memory (tests and platforms without preferences).
class MemoryDesignTemplateStore extends DesignTemplateStore {
  final _templates = <String, DesignTemplate>{};

  @override
  Future<List<DesignTemplate>> load() async =>
      _templates.values.toList()
        ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

  @override
  Future<void> save(DesignTemplate template) async {
    _templates.removeWhere(
      (name, _) => name.toLowerCase() == template.name.toLowerCase(),
    );
    _templates[template.name] = template;
  }

  @override
  Future<void> delete(String name) async => _templates.remove(name);
}
