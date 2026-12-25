import 'dart:async';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Plays the DeepCraft animation over [child] when the app starts. The app
/// already works underneath, so nothing has to wait for it.
class DeepCraftSplash extends StatefulWidget {
  const DeepCraftSplash({required this.child, super.key});

  final Widget child;

  @override
  State<DeepCraftSplash> createState() => _DeepCraftSplashState();
}

class _DeepCraftSplashState extends State<DeepCraftSplash> {
  /// The background of the animation, which fills the rest of the screen. The
  /// Android launch screen has the same color.
  static const _background = Color(0xFF0D091D);

  /// The number of the last picture in the animation, which lasts two seconds.
  static const _lastFrame = 59;
  static const _lastFrameLength = Duration(milliseconds: 100);
  static const _stillLength = Duration(milliseconds: 1000);
  static const _fade = Duration(milliseconds: 250);

  /// Shows the app even if the animation never starts or is very slow.
  static const _patience = Duration(seconds: 4);

  Timer? _timer;
  bool _isEnding = false;
  bool _isGone = false;

  @override
  void initState() {
    super.initState();
    _timer = Timer(_patience, _end);
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  void _endAfter(Duration time) {
    _timer?.cancel();
    _timer = Timer(time, _end);
  }

  void _end() {
    _timer?.cancel();
    if (mounted) setState(() => _isEnding = true);
  }

  @override
  Widget build(BuildContext context) => Directionality(
    textDirection: TextDirection.ltr,
    child: Stack(
      fit: StackFit.expand,
      children: [
        ExcludeSemantics(excluding: !_isEnding, child: widget.child),
        if (!_isGone) _buildSplash(context),
      ],
    ),
  );

  Widget _buildSplash(BuildContext context) {
    final isStill = MediaQuery.disableAnimationsOf(context);
    // As large as in the original videos, which are 1080 pixels wide or high.
    final width = (MediaQuery.sizeOf(context).shortestSide * 760 / 1080).clamp(
      0.0,
      480.0,
    );
    return IgnorePointer(
      ignoring: _isEnding,
      child: AnimatedOpacity(
        opacity: _isEnding ? 0 : 1,
        duration: _fade,
        onEnd: () => setState(() => _isGone = true),
        child: AnnotatedRegion(
          value: SystemUiOverlayStyle.light,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: _end,
            child: ColoredBox(
              color: _background,
              child: Center(
                child: Image.asset(
                  isStill
                      ? 'assets/deepcraft/splash_still.webp'
                      : 'assets/deepcraft/splash.webp',
                  width: width,
                  semanticLabel: 'DeepCraft',
                  gaplessPlayback: true,
                  frameBuilder: (_, image, frame, _) {
                    if (!_isEnding) {
                      if (isStill && frame == 0) _endAfter(_stillLength);
                      if (frame == _lastFrame) _endAfter(_lastFrameLength);
                    }
                    return image;
                  },
                  errorBuilder: (_, _, _) => const SizedBox.shrink(),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// The small DeepCraft logo in the corner of the main screens.
class DeepCraftBadge extends StatelessWidget {
  const DeepCraftBadge({super.key});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16),
    child: Tooltip(
      message: 'Made by DeepCraft',
      child: ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Image.asset(
          'assets/deepcraft/logo.png',
          width: 32,
          height: 32,
          filterQuality: FilterQuality.medium,
          excludeFromSemantics: true,
        ),
      ),
    ),
  );
}
