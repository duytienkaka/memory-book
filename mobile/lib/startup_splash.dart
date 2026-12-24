import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'journal_style.dart';

class StartupSplash extends StatefulWidget {
  const StartupSplash({super.key, required this.child});

  final Widget child;

  @override
  State<StartupSplash> createState() => _StartupSplashState();
}

class _StartupSplashState extends State<StartupSplash>
    with SingleTickerProviderStateMixin {
  late final _animation = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 660),
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _animation.value = 1;
    } else if (_animation.isDismissed) {
      unawaited(_animation.forward());
    }
  }

  @override
  void dispose() {
    _animation.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
    animation: _animation,
    child: widget.child,
    builder: (context, child) {
      final time = _animation.value;
      final fadeIn = const Interval(
        0,
        .47,
        curve: Curves.easeOut,
      ).transform(time);
      final fadeOut = const Interval(
        .71,
        1,
        curve: Curves.easeInOut,
      ).transform(time);
      final flash =
          const Interval(.50, .58).transform(time) *
          (1 - const Interval(.58, .76).transform(time));
      return Stack(
        fit: StackFit.expand,
        children: [
          child!,
          if (time < 1)
            IgnorePointer(
              child: ExcludeSemantics(
                child: Opacity(
                  opacity: 1 - fadeOut,
                  child: AnnotatedRegion<SystemUiOverlayStyle>(
                    value: journalSystemUi,
                    child: ColoredBox(
                      color: const Color(0xFFF5EDF8),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          Center(
                            child: Opacity(
                              opacity: fadeIn,
                              child: Transform.scale(
                                scale: .94 + .06 * fadeIn,
                                child: const _SplashCamera(),
                              ),
                            ),
                          ),
                          if (flash > 0)
                            Opacity(
                              opacity: flash * .45,
                              child: const DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: RadialGradient(
                                    radius: .9,
                                    colors: [
                                      Color(0xFFFFF9F3),
                                      Color(0xFFFFE6D4),
                                      Color(0xFFFFF9F3),
                                    ],
                                    stops: [0, .28, .74],
                                  ),
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    },
  );
}

class _SplashCamera extends StatelessWidget {
  const _SplashCamera();

  @override
  Widget build(BuildContext context) => const SizedBox.square(
    dimension: 110,
    child: DecoratedBox(
      decoration: BoxDecoration(
        color: lavender,
        borderRadius: BorderRadius.all(Radius.circular(33)),
      ),
      child: Center(
        child: Icon(Icons.camera_alt_outlined, color: ink, size: 64),
      ),
    ),
  );
}
