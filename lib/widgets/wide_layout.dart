import 'dart:math' as math;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../theme/app_theme.dart';

/// From this width up, the web app uses its desktop layout.
const double kDesktopBreakpoint = 900;

bool isDesktopWeb(BuildContext context) =>
    kIsWeb && MediaQuery.sizeOf(context).width >= kDesktopBreakpoint;

/// Grid columns for the available width: never fewer than the phone's count.
int gridColumnsFor(double width, {required int phone, double tile = 220}) =>
    math.max(phone, math.min(6, (width / tile).floor()));

/// Centres [child] in a column no wider than [maxWidth]. MediaQuery reports the
/// column's width, so screens that size things from it keep working.
class WideFrame extends StatelessWidget {
  final double maxWidth;
  final Widget child;
  final Color color;

  const WideFrame({super.key, required this.maxWidth, this.color = AppColors.background, required this.child});

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      final mq = MediaQuery.of(context);
      final width = math.min(box.maxWidth, maxWidth);
      // Same tree at every width, so resizing the window keeps screen state.
      return ColoredBox(
        color: color,
        child: Center(
          child: SizedBox(
            width: width,
            height: box.maxHeight,
            child: MediaQuery(
              data: mq.copyWith(size: Size(width, mq.size.height)),
              child: child,
            ),
          ),
        ),
      );
    });
  }
}

/// Keeps every pushed screen on the web from stretching across a wide monitor.
class WebPageTransitions extends PageTransitionsBuilder {
  const WebPageTransitions();

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context,
      Animation<double> animation, Animation<double> secondaryAnimation, Widget child) {
    return FadeTransition(
      opacity: animation,
      // The first route is the shell, which lays itself out.
      child: route.isFirst ? child : WideFrame(maxWidth: 1180, child: child),
    );
  }
}
