/// Timeline of an audio or video medium and the jumps of the host.
library;

import 'package:material_ui/material_ui.dart';

import '../../core/models/models.dart';
import '../l10n/app_localizations.dart';

/// `0:42`, or `1:02:03` from one hour on.
String formatMediaTime(Duration time) {
  final seconds = time.inSeconds.abs();
  final text = seconds >= 3600
      ? '${seconds ~/ 3600}:${(seconds ~/ 60 % 60).toString().padLeft(2, '0')}'
            ':${(seconds % 60).toString().padLeft(2, '0')}'
      : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';
  return time.isNegative ? '-$text' : text;
}

/// The seconds of a typed time: `83`, `1:23` or `1:02:03`; `null` when it is
/// none.
int? parseMediaTime(String text) {
  final parts = text.trim().split(':');
  if (parts.length > 3 ||
      parts.any((part) => !RegExp(r'^\d{1,5}$').hasMatch(part))) {
    return null;
  }
  final numbers = parts.map(int.parse).toList();
  if (numbers.skip(1).any((number) => number > 59)) return null;
  return numbers.fold<int>(0, (sum, number) => sum * 60 + number);
}

/// Tells the editor around a medium where its player stands (#172).
class MediaPositionScope extends InheritedWidget {
  const MediaPositionScope({
    required this.position,
    required super.child,
    super.key,
  });

  final ValueNotifier<({Duration position, Duration? duration})> position;

  /// Reports a player's place; does nothing without a listener. Called while
  /// players build, so the news waits for the end of the frame.
  static void report(
    BuildContext context,
    Duration position,
    Duration? duration,
  ) {
    final scope = context.getInheritedWidgetOfExactType<MediaPositionScope>();
    final next = (position: position, duration: duration);
    if (scope == null || scope.position.value == next) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (context.mounted) scope.position.value = next;
    });
  }

  @override
  bool updateShouldNotify(MediaPositionScope oldWidget) => false;
}

/// Key of a medium in [TvMediaSeek]: the asset ID of an upload, or
/// `youtube:<id>`.
String? mediaSeekKey(MediaAttachment attachment) => switch (attachment) {
  VideoAttachment(:final youtubeId?) => 'youtube:$youtubeId',
  _ => attachment.asset?.id,
};

/// Position and length of a medium with a slider to jump. Shows only times,
/// never a title or file name.
class MediaTimeline extends StatefulWidget {
  const MediaTimeline({
    required this.position,
    required this.duration,
    this.start = Duration.zero,
    this.onSeek,
    super.key,
  });

  final Duration position;

  /// Length of the medium; `null` while unknown.
  final Duration? duration;

  /// Where the medium starts (#172): a mark on the track.
  final Duration start;

  /// Jumps to a position; `null` disables the slider (paused by the host,
  /// still pictures).
  final ValueChanged<Duration>? onSeek;

  @override
  State<MediaTimeline> createState() => _MediaTimelineState();
}

class _MediaTimelineState extends State<MediaTimeline> {
  /// Position under the finger while it drags.
  double? _dragged;

  @override
  Widget build(BuildContext context) {
    final total = widget.duration?.inMilliseconds ?? 0;
    final position = widget.position.inMilliseconds.clamp(0, total);
    final value = (_dragged ?? position.toDouble()).clamp(0.0, total * 1.0);
    final shown = Duration(milliseconds: value.round());
    return Row(
      key: const ValueKey('media-timeline'),
      children: [
        Expanded(
          child: _StartMark(
            share: total == 0 ? 0 : widget.start.inMilliseconds / total,
            text: context.tr('Start bei {0}', [formatMediaTime(widget.start)]),
            child: Slider(
              key: const ValueKey('media-timeline-slider'),
              value: total == 0 ? 0 : value,
              max: total == 0 ? 1 : total.toDouble(),
              semanticFormatterCallback: (value) =>
                  formatMediaTime(Duration(milliseconds: value.round())),
              onChanged: widget.onSeek == null || total == 0
                  ? null
                  : (value) => setState(() => _dragged = value),
              onChangeEnd: widget.onSeek == null || total == 0
                  ? null
                  : (value) {
                      setState(() => _dragged = null);
                      widget.onSeek!(Duration(milliseconds: value.round()));
                    },
            ),
          ),
        ),
        Tooltip(
          message: context.tr('Position / Länge'),
          child: Text(
            widget.duration == null
                ? formatMediaTime(shown)
                : '${formatMediaTime(shown)} / ${formatMediaTime(widget.duration!)}',
            style: TextStyle(
              fontSize: 18,
              // Quieter while nothing can be moved (paused by the host).
              color: widget.onSeek == null || total == 0
                  ? Theme.of(context).colorScheme.onSurfaceVariant
                  : null,
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
          ),
        ),
        const SizedBox(width: 8),
      ],
    );
  }
}

/// A small flag above the track at [share] of its length.
class _StartMark extends StatelessWidget {
  const _StartMark({
    required this.share,
    required this.text,
    required this.child,
  });

  final double share;
  final String text;
  final Widget child;

  /// The slider keeps room for its thumb on both ends.
  static const _inset = 24.0;

  @override
  Widget build(BuildContext context) => share <= 0 || share > 1
      ? child
      : LayoutBuilder(
          builder: (context, constraints) => Stack(
            children: [
              child,
              Positioned(
                key: const ValueKey('media-start-mark'),
                left: _inset + share * (constraints.maxWidth - 2 * _inset) - 10,
                top: 0,
                child: Tooltip(
                  message: text,
                  child: Icon(
                    Icons.arrow_drop_down,
                    size: 20,
                    color: Theme.of(context).colorScheme.primary,
                  ),
                ),
              ),
            ],
          ),
        );
}

/// Learns the jumps of the host (dashboard and preview) and passes them on to
/// the TV. Players have none: their jumps only count on their device.
class MediaSeekReporter extends InheritedWidget {
  const MediaSeekReporter({
    required this.onSeek,
    required super.child,
    super.key,
  });

  final void Function(String mediaKey, Duration position) onSeek;

  static MediaSeekReporter? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<MediaSeekReporter>();

  @override
  bool updateShouldNotify(MediaSeekReporter oldWidget) => false;
}

/// The host's last jump for the media below (the TV only).
class MediaSeekCommand extends InheritedWidget {
  const MediaSeekCommand({required this.seek, required super.child, super.key});

  final TvMediaSeek? seek;

  static TvMediaSeek? of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<MediaSeekCommand>()?.seek;

  @override
  bool updateShouldNotify(MediaSeekCommand oldWidget) => oldWidget.seek != seek;
}

/// Follows the [MediaSeekCommand] for one medium: [onSeek] runs once for
/// every new jump of the host to this medium, not for one made before it
/// appeared.
mixin FollowsHostSeek<T extends StatefulWidget> on State<T> {
  int? _seenSeek;

  /// Call from `didChangeDependencies`.
  void followHostSeek(String? mediaKey, void Function(Duration) onSeek) {
    final seek = MediaSeekCommand.of(context);
    final first = _seenSeek == null;
    final revision = seek?.revision ?? 0;
    if (!first && revision != _seenSeek && seek!.mediaKey == mediaKey) {
      onSeek(seek.position);
    }
    _seenSeek = revision;
  }
}
