import 'package:flutter/rendering.dart';
import 'package:flutter/widgets.dart';

/// Builds [builder] only while this place is on the screen or close to it;
/// further away it stays empty and keeps its size, so [builder] has to fill
/// what its parent gives it.
///
/// A page with many pictures in one column builds all of them at once. Phones
/// then hold every decoded picture, and every GIF keeps running although
/// nobody sees it (#216).
class NearScreen extends StatefulWidget {
  /// Shows [builder] near the visible part of the surrounding scroll views.
  const NearScreen({required this.builder, super.key});

  final WidgetBuilder builder;

  @override
  State<NearScreen> createState() => _NearScreenState();
}

class _NearScreenState extends State<NearScreen> {
  /// Outside of a scroll view everything counts as visible, at once.
  late bool _near = Scrollable.maybeOf(context) == null;

  @override
  void initState() {
    super.initState();
    _checkAfterFrame();
  }

  /// After every frame, not only on scrolling: what stands above may grow or
  /// shrink and move this place. Asks for no frame of its own.
  void _checkAfterFrame() => WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!mounted) return;
    final near = _isNear();
    if (near != _near) setState(() => _near = near);
    _checkAfterFrame();
  });

  bool _isNear() {
    final box = context.findRenderObject();
    if (box is! RenderBox || !box.attached || !box.hasSize) return _near;
    RenderObject? inside = box;
    while (true) {
      final viewport = RenderAbstractViewport.maybeOf(inside);
      if (viewport is! RenderBox) return true;
      final view = viewport as RenderBox;
      if (!view.hasSize) return _near;
      final place = box.localToGlobal(Offset.zero, ancestor: view) & box.size;
      // Half a screen ahead, so a picture is there when it scrolls in.
      final margin = view.size.longestSide / 2;
      if (!(Offset.zero & view.size).inflate(margin).overlaps(place)) {
        return false;
      }
      inside = view.parent;
      if (inside == null) return true;
    }
  }

  @override
  Widget build(BuildContext context) =>
      _near ? widget.builder(context) : const SizedBox.expand();
}
