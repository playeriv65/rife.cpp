import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';

/// What is said of something that the speed test times.
enum Sign { unknown, waiting, running, yes, no }

/// Green for what keeps up, light or dark.
Color goodColor(ThemeData theme) =>
    theme.brightness == Brightness.dark ? const Color(0xFF7FD49A) : const Color(0xFF1B7A3D);

/// A pale dot while it waits, a turning circle while it is timed, then a check or a cross that grows out of it.
/// Nothing moves where the system asks for that.
class TimingSign extends StatelessWidget {
  static const change = Duration(milliseconds: 250);

  final Sign sign;
  final double size;

  /// Known from something else, not from a time of its own.
  final bool pale;

  /// For those who do not see it.
  final String label;
  const TimingSign(this.sign, {super.key, required this.size, this.pale = false, required this.label});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final still = MediaQuery.disableAnimationsOf(context);
    final colors = theme.colorScheme;
    Widget icon(IconData icon, Color color) =>
        Icon(icon, size: size, color: pale ? color.withValues(alpha: 0.45) : color);
    return Semantics(
      label: label,
      excludeSemantics: true,
      child: SizedBox.square(
        dimension: size,
        child: AnimatedSwitcher(
          duration: still ? Duration.zero : change,
          transitionBuilder: (child, animation) => FadeTransition(
            opacity: animation,
            child: ScaleTransition(
              scale: animation.drive(Tween(begin: 0.3, end: 1.0).chain(CurveTween(curve: Curves.easeOutBack))),
              child: child,
            ),
          ),
          child: Center(
            key: ValueKey((sign, pale)),
            child: switch (sign) {
              Sign.unknown => Text('–', style: TextStyle(color: colors.outline, height: 1)),
              Sign.waiting => Container(
                width: size / 3,
                height: size / 3,
                decoration: BoxDecoration(color: colors.outlineVariant, shape: BoxShape.circle),
              ),
              Sign.running when still => icon(Icons.more_horiz, colors.primary),
              Sign.running => SizedBox.square(
                dimension: size * 0.75,
                child: CircularProgressIndicator(strokeWidth: size / 9),
              ),
              Sign.yes => icon(Icons.check_circle, goodColor(theme)),
              Sign.no => icon(Icons.cancel, colors.error),
            },
          ),
        ),
      ),
    );
  }
}

/// Something that takes room only while it is [open]: it closes and opens sideways. The change of the last sign, which
/// leads to that, is seen first.
class Folded extends StatelessWidget {
  final bool open;
  final Widget child;
  const Folded({super.key, required this.open, required this.child});

  @override
  Widget build(BuildContext context) => TweenAnimationBuilder(
    tween: Tween(end: open ? 1.0 : 0.0),
    duration: MediaQuery.disableAnimationsOf(context) ? Duration.zero : TimingSign.change * 2,
    curve: const Interval(0.5, 1, curve: Curves.easeInOut),
    builder: (context, share, child) => share == 0
        ? const SizedBox.shrink()
        : ClipRect(
            child: Align(
              widthFactor: share,
              // The child keeps its width while its place gets narrower
              child: OverflowBox(
                minWidth: 0,
                maxWidth: double.infinity,
                fit: OverflowBoxFit.deferToChild,
                child: Opacity(opacity: share, child: child),
              ),
            ),
          ),
    child: child,
  );
}

/// One sign for all, in place of one for each; nothing as long as they differ.
class CommonSign extends StatelessWidget {
  final bool? keepsUp;
  final String Function(bool keepsUp) label;
  const CommonSign(this.keepsUp, {super.key, required this.label});

  @override
  Widget build(BuildContext context) => Folded(
    open: keepsUp != null,
    child: Padding(
      padding: const EdgeInsets.only(left: 4),
      child: keepsUp == null
          ? const SizedBox.square(dimension: 16)
          : Tooltip(
              message: label(keepsUp!),
              excludeFromSemantics: true,
              child: Semantics(
                container: true,
                child: TimingSign(keepsUp! ? Sign.yes : Sign.no, size: 16, label: label(keepsUp!)),
              ),
            ),
    ),
  );
}
