/// Keeps the page still while something on it is dragged.
library;

import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';

/// Wins every touch that starts on [child], so no scrolling page around it
/// moves along. For areas that follow the raw pointer (`Listener`): those take
/// no part in the gesture arena, and the page would scroll at the same time.
class ClaimDrag extends StatelessWidget {
  const ClaimDrag({required this.child, super.key});

  final Widget child;

  @override
  Widget build(BuildContext context) => RawGestureDetector(
    // The child says itself what it is.
    excludeFromSemantics: true,
    gestures: {
      EagerGestureRecognizer:
          GestureRecognizerFactoryWithHandlers<EagerGestureRecognizer>(
            EagerGestureRecognizer.new,
            (_) {},
          ),
    },
    child: child,
  );
}
