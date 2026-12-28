/// The own pictures of the players (#167) next to their names.
library;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import 'question_media_view.dart';
import 'quizmo_theme.dart';

/// Tells the views below which player has which picture. The host and its
/// previews read the bytes from the engine ([bytesOf]), every other device
/// downloads them through the session's media access.
class AvatarScope extends InheritedWidget {
  /// Announces the pictures of [players].
  AvatarScope({
    required Map<String, Player> players,
    required super.child,
    this.bytesOf,
    super.key,
  }) : _avatars = {
         for (final player in players.values) player.id: player.avatarId,
       },
       _names = {for (final player in players.values) player.id: player.name};

  final Map<String, String?> _avatars;
  final Map<String, String> _names;

  /// Bytes of a picture on this device, `null` on guests.
  final Uint8List? Function(String id)? bytesOf;

  static AvatarScope? _of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AvatarScope>();

  /// The bytes the device around [context] holds itself, to hand them to a
  /// scope further inside.
  static Uint8List? Function(String id)? bytesOfContext(BuildContext context) =>
      _of(context)?.bytesOf;

  @override
  bool updateShouldNotify(AvatarScope old) =>
      old.bytesOf != bytesOf ||
      !mapEquals(old._avatars, _avatars) ||
      !mapEquals(old._names, _names);
}

/// The picture of the player [playerId], or the initials on a quiet ground.
/// Takes no space while nobody in the game has a picture. Decoration: the
/// name always stands next to it, so screen readers skip it.
class PlayerAvatar extends StatelessWidget {
  /// Creates the picture with [size] and a [gap] behind it.
  const PlayerAvatar(
    this.playerId, {
    this.size = 24,
    this.gap = QuizmoSpace.sm,
    super.key,
  });

  final String? playerId;
  final double size;

  /// Space to the name that follows; only there together with the picture.
  final double gap;

  @override
  Widget build(BuildContext context) {
    final scope = AvatarScope._of(context);
    final name = scope?._names[playerId];
    if (scope == null ||
        name == null ||
        scope._avatars.values.every((id) => id == null)) {
      return const SizedBox.shrink();
    }
    final id = scope._avatars[playerId];
    final bytes = id == null ? null : scope.bytesOf?.call(id);
    return ExcludeSemantics(
      child: Padding(
        padding: EdgeInsetsDirectional.only(end: gap),
        child: AvatarCircle(
          size: size,
          name: name,
          picture: bytes != null
              ? Image.memory(bytes, fit: BoxFit.cover, gaplessPlayback: true)
              : id == null || scope.bytesOf != null
              ? null
              : LoadedImage(
                  key: ValueKey(id),
                  quiet: true,
                  image: ImageAttachment(
                    asset: MediaAsset(id: id, mimeType: 'image/jpeg'),
                    zoom: false,
                  ),
                  builder: (context, picture, _) =>
                      SizedBox.square(dimension: size, child: picture),
                ),
        ),
      ),
    );
  }
}

/// A round picture with the initials of [name] below it, which show while
/// [picture] is missing or loading.
class AvatarCircle extends StatelessWidget {
  /// Creates the circle.
  const AvatarCircle({
    required this.size,
    required this.name,
    this.picture,
    super.key,
  });

  final double size;
  final String name;
  final Widget? picture;

  /// The first letters of the first and the last word of [name].
  static String initialsOf(String name) {
    final words = name
        .trim()
        .split(RegExp(r'\s+'))
        .where((word) => word.isNotEmpty)
        .toList();
    if (words.isEmpty) return '?';
    return [
      words.first.characters.first,
      if (words.length > 1) words.last.characters.first,
    ].join().toUpperCase();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox.square(
      dimension: size,
      child: ClipOval(
        child: ColoredBox(
          color: scheme.surfaceContainerHighest,
          child: Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    initialsOf(name),
                    textScaler: TextScaler.noScaling,
                    style: TextStyle(
                      fontFamily: QuizmoFonts.body,
                      fontSize: size * 0.4,
                      height: 1,
                      fontWeight: FontWeight.w700,
                      color: scheme.onSurfaceVariant,
                    ),
                  ),
                ),
              ),
              ?picture,
            ],
          ),
        ),
      ),
    );
  }
}
